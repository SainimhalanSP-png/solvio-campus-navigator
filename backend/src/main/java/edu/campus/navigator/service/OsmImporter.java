package edu.campus.navigator.service;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import edu.campus.navigator.domain.BuildingShape;
import edu.campus.navigator.domain.Enums.PoiCategory;
import edu.campus.navigator.domain.Institution;
import edu.campus.navigator.domain.PoiEntity;
import edu.campus.navigator.repo.Repositories.BuildingShapeRepo;
import edu.campus.navigator.repo.Repositories.InstitutionRepo;
import edu.campus.navigator.repo.Repositories.PoiRepo;
import edu.campus.navigator.util.Http;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.Instant;
import java.util.*;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

/**
 * Builds a campus's map from OpenStreetMap, once, into our own database:
 * <ul>
 *   <li>footpaths, steps and campus roads become the walking graph;</li>
 *   <li>every building's exact outline, height and floors is kept, for the 2D and 3D maps;</li>
 *   <li>named buildings become destinations, reached through their real mapped entrances;</li>
 *   <li>amenities and mapped rooms inside a building are reached through that building's entrance (never
 *       through a wall); free-standing ones get their own point joined to the nearest path.</li>
 * </ul>
 * Nothing is fetched from OSM while students use the map, apart from the background map pictures (tiles),
 * whose source is configurable.
 *
 * Coordinates are metres from the institution's location: x to the east, y to the south. The app converts
 * back to latitude/longitude with the same formula ({@link #toMeters}).
 */
@Service
public class OsmImporter {
    private static final Logger log = LoggerFactory.getLogger(OsmImporter.class);
    /** Mean Earth radius; the app uses the same constant. */
    public static final double EARTH_RADIUS = 6371008.8;
    private static final String PATHS = "footway|path|pedestrian|steps|service|living_street|residential|cycleway|track|unclassified|tertiary|corridor|bridleway";
    private static final double FLOOR_HEIGHT = 3.2;

    private final JdbcTemplate jdbc;
    private final ObjectMapper mapper;
    private final InstitutionRepo institutions;
    private final PoiRepo pois;
    private final BuildingShapeRepo shapes;
    private final String overpassUrl;
    private final TransactionTemplate tx;
    private final HttpClient http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(20)).followRedirects(HttpClient.Redirect.NORMAL).build();

    public OsmImporter(JdbcTemplate jdbc, ObjectMapper mapper, InstitutionRepo institutions, PoiRepo pois, BuildingShapeRepo shapes,
                       PlatformTransactionManager txm,
                       @Value("${campus.map.overpass-url:https://overpass-api.de/api/interpreter,https://overpass.private.coffee/api/interpreter,https://overpass.kumi.systems/api/interpreter,https://maps.mail.ru/osm/tools/overpass/api/interpreter}") String overpassUrl) {
        this.jdbc = jdbc; this.mapper = mapper; this.institutions = institutions; this.pois = pois; this.shapes = shapes;
        this.overpassUrl = overpassUrl;
        this.tx = new TransactionTemplate(txm);
    }

    public record Result(int nodes, int edges, int places, int buildings, int entrances, int rooms, double radius) {}

    public static double[] toMeters(double lat0, double lng0, double lat, double lng) {
        double x = Math.toRadians(lng - lng0) * Math.cos(Math.toRadians(lat0)) * EARTH_RADIUS;
        double y = -Math.toRadians(lat - lat0) * EARTH_RADIUS;
        return new double[]{x, y};
    }

    /** Downloads from Overpass, then replaces this institution's earlier OSM import (hand-made nodes and places stay). */
    public Result importCampus(Institution inst, int radius) {
        if (inst.latitude == null || inst.longitude == null) throw Http.bad("Set the campus location first.");
        String q = """
                [out:json][timeout:120];
                way["highway"~"^(%1$s)$"]["access"!~"^(private|no)$"]["foot"!~"^no$"](around:%2$d,%3$s,%4$s)->.paths;
                .paths out body geom;
                way["building"](around:%2$d,%3$s,%4$s)->.bw;
                .bw out body geom;
                relation["building"]["type"="multipolygon"](around:%2$d,%3$s,%4$s)->.br;
                .br out body geom;
                node["entrance"](around:%2$d,%3$s,%4$s)->.ent;
                .ent out body;
                nwr["indoor"~"^(room|area)$"](around:%2$d,%3$s,%4$s)->.rooms;
                .rooms out tags center;
                (
                  nwr["amenity"](around:%2$d,%3$s,%4$s);
                  nwr["shop"]["name"](around:%2$d,%3$s,%4$s);
                  nwr["leisure"~"^(sports_centre|pitch|stadium|swimming_pool|fitness_centre|track)$"]["name"](around:%2$d,%3$s,%4$s);
                  node["highway"="bus_stop"](around:%2$d,%3$s,%4$s);
                  nwr["office"]["name"](around:%2$d,%3$s,%4$s);
                )->.places;
                .places out tags center;
                """.formatted(PATHS, radius, inst.latitude, inst.longitude);
        // Several public Overpass servers carry the same OpenStreetMap data; use the first that answers properly.
        JsonNode data = null;
        String problem = "OpenStreetMap's map servers didn't answer.";
        for (String url : overpassUrl.split(",")) {
            if (url.isBlank()) continue;
            try {
                data = fetch(url.trim(), q);
                if (data != null) break;
                problem = "OpenStreetMap's map servers are busy right now. Try again in a few minutes.";
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                throw Http.conflict("The map download was interrupted.");
            } catch (Exception e) {
                log.warn("Overpass server {} failed: {}", url, e.toString());
                problem = "Couldn't reach OpenStreetMap's map servers. Try again in a few minutes.";
            }
        }
        if (data == null) throw Http.conflict(problem);
        final JsonNode result = data;
        return tx.execute(status -> store(inst, radius, result));
    }

    /** One Overpass server: JSON on success, null when it's overloaded or broken (so the next one is tried). */
    private JsonNode fetch(String url, String query) throws Exception {
        HttpRequest req = HttpRequest.newBuilder(URI.create(url))
                .timeout(Duration.ofSeconds(150))
                .header("User-Agent", "Solvio/1.0 (self-hosted campus navigation server)")
                .header("Content-Type", "application/x-www-form-urlencoded")
                .POST(HttpRequest.BodyPublishers.ofString("data=" + URLEncoder.encode(query, StandardCharsets.UTF_8)))
                .build();
        for (int attempt = 0; attempt < 2; attempt++) {
            if (attempt > 0) Thread.sleep(6000);
            HttpResponse<String> res = http.send(req, HttpResponse.BodyHandlers.ofString());
            String body = res.body();
            if (res.statusCode() == 200 && body.stripLeading().startsWith("{")) {
                JsonNode json = mapper.readTree(body);
                // Overpass reports timeouts and server faults inside a 200 response.
                if (json.has("remark") && json.get("remark").asText().contains("error")) {
                    log.warn("Overpass server {}: {}", url, json.get("remark").asText());
                    return null;
                }
                return json;
            }
            log.warn("Overpass server {} answered {}", url, res.statusCode());
            if (!List.of(429, 502, 503, 504).contains(res.statusCode())) return null;
        }
        return null;
    }

    // ---------------------------------------------------------------------------------------------

    private record Pt(long id, double x, double y) {}

    private record Way(long id, List<Pt> pts, String name, boolean steps, boolean steep) {}

    private record Place(String key, String name, PoiCategory category, double x, double y, List<String> keywords, String hours,
                         boolean accessible, boolean isBuilding) {}

    /** A building outline as parsed from OSM. */
    private static final class Bld {
        String key, name, kind;
        PoiCategory category = PoiCategory.block;
        List<String> keywords = new ArrayList<>();
        String hours;
        boolean accessible = true;
        List<List<double[]>> rings = new ArrayList<>();
        List<Long> nodeIds = new ArrayList<>();
        Integer levels;
        double height, minHeight;
        String heightSource;
        double minX = Double.MAX_VALUE, minY = Double.MAX_VALUE, maxX = -Double.MAX_VALUE, maxY = -Double.MAX_VALUE;
        // Filled while storing
        String primaryNode;
        String poiId;

        void bounds() {
            for (List<double[]> r : rings) {
                for (double[] p : r) {
                    minX = Math.min(minX, p[0]); minY = Math.min(minY, p[1]);
                    maxX = Math.max(maxX, p[0]); maxY = Math.max(maxY, p[1]);
                }
            }
        }

        boolean contains(double x, double y) {
            if (x < minX || x > maxX || y < minY || y > maxY) return false;
            boolean in = false;
            for (List<double[]> r : rings) if (inside(r, x, y)) in = !in;
            return in;
        }

        double area() {
            double a = 0;
            for (List<double[]> r : rings) {
                for (int i = 0, j = r.size() - 1; i < r.size(); j = i++) a += (r.get(j)[0] + r.get(i)[0]) * (r.get(j)[1] - r.get(i)[1]);
            }
            return Math.abs(a / 2);
        }

        double[] centroid() {
            double sx = 0, sy = 0;
            int n = 0;
            for (double[] p : rings.get(0)) {
                sx += p[0];
                sy += p[1];
                n++;
            }
            return new double[]{sx / n, sy / n};
        }
    }

    private static boolean inside(List<double[]> ring, double x, double y) {
        boolean c = false;
        for (int i = 0, j = ring.size() - 1; i < ring.size(); j = i++) {
            double[] a = ring.get(i), b = ring.get(j);
            if ((a[1] > y) != (b[1] > y) && x < (b[0] - a[0]) * (y - a[1]) / (b[1] - a[1]) + a[0]) c = !c;
        }
        return c;
    }

    /** Runs in one transaction: either the whole new map replaces the old one, or nothing changes. */
    private Result store(Institution inst, int radius, JsonNode data) {
        double lat0 = inst.latitude, lng0 = inst.longitude;
        List<Way> ways = new ArrayList<>();
        Map<String, Bld> buildings = new LinkedHashMap<>();
        Map<Long, JsonNode> entranceTags = new HashMap<>();
        Map<Long, double[]> entrancePos = new HashMap<>();
        Map<String, Place> places = new LinkedHashMap<>();
        List<JsonNode> rooms = new ArrayList<>();

        for (JsonNode el : data.path("elements")) {
            JsonNode tags = el.path("tags");
            String type = el.path("type").asText();
            String key = type.charAt(0) + el.path("id").asText();
            if ("way".equals(type) && tags.has("highway") && el.has("nodes") && el.has("geometry")) {
                List<Pt> pts = new ArrayList<>();
                JsonNode ids = el.get("nodes"), geom = el.get("geometry");
                for (int k = 0; k < ids.size() && k < geom.size(); k++) {
                    double[] m = toMeters(lat0, lng0, geom.get(k).path("lat").asDouble(), geom.get(k).path("lon").asDouble());
                    pts.add(new Pt(ids.get(k).asLong(), m[0], m[1]));
                }
                String incline = tags.path("incline").asText("");
                boolean steep = !incline.isEmpty() && !incline.equals("0") && !incline.equals("0%") && !incline.equals("no");
                if (pts.size() >= 2) ways.add(new Way(el.get("id").asLong(), pts, tags.path("name").asText(""), "steps".equals(tags.path("highway").asText()), steep));
                continue;
            }
            if ("node".equals(type) && tags.has("entrance")) {
                entranceTags.put(el.get("id").asLong(), tags);
                entrancePos.put(el.get("id").asLong(), toMeters(lat0, lng0, el.path("lat").asDouble(), el.path("lon").asDouble()));
                if (!tags.has("amenity") && !tags.has("shop")) continue;
            }
            if (tags.has("indoor") && !tags.has("building")) {
                rooms.add(el);
                continue;
            }
            if (tags.has("building") && (el.has("geometry") || el.has("members")) && !buildings.containsKey(key)) {
                Bld b = building(lat0, lng0, el, tags, key);
                if (b != null) buildings.put(key, b);
                continue;
            }
            Place p = place(lat0, lng0, el, tags, key);
            if (p != null && !places.containsKey(key)) places.put(key, p);
        }
        // A building that is also an amenity (a library building, say) is one place: the building, with that category.
        for (Iterator<Place> it = places.values().iterator(); it.hasNext(); ) {
            Place p = it.next();
            Bld b = buildings.get(p.key);
            if (b == null) continue;
            if (b.name == null || b.name.isBlank()) b.name = p.name;
            if (p.category != PoiCategory.block) b.category = p.category;
            b.keywords.addAll(p.keywords);
            b.hours = p.hours;
            b.accessible = p.accessible;
            it.remove();
        }

        // ---- Walking graph: keep endpoints, junctions and corners; drop straight-line filler points ----
        Map<Long, Integer> uses = new HashMap<>();
        for (Way w : ways) for (Pt p : w.pts) uses.merge(p.id, 1, Integer::sum);
        Map<Long, Pt> kept = new HashMap<>();
        record E(long a, long b, double d, boolean steps, boolean steep, String name) {}
        List<E> raw = new ArrayList<>();
        for (Way w : ways) {
            List<Pt> pts = w.pts;
            List<Integer> anchors = new ArrayList<>();
            for (int i = 0; i < pts.size(); i++) {
                if (i == 0 || i == pts.size() - 1 || uses.getOrDefault(pts.get(i).id, 0) > 1) anchors.add(i);
            }
            List<Integer> keep = new ArrayList<>();
            for (int k = 0; k + 1 < anchors.size(); k++) {
                keep.add(anchors.get(k));
                simplify(pts, anchors.get(k), anchors.get(k + 1), 1.5, keep);
            }
            keep.add(anchors.get(anchors.size() - 1));
            Collections.sort(keep);
            for (int k = 0; k + 1 < keep.size(); k++) {
                int i = keep.get(k), j = keep.get(k + 1);
                double d = 0;
                for (int t = i; t < j; t++) d += Math.hypot(pts.get(t + 1).x - pts.get(t).x, pts.get(t + 1).y - pts.get(t).y);
                if (d < 0.05) continue;
                kept.put(pts.get(i).id, pts.get(i));
                kept.put(pts.get(j).id, pts.get(j));
                raw.add(new E(pts.get(i).id, pts.get(j).id, d, w.steps, w.steep, w.name));
            }
        }
        Map<Long, List<Long>> adj = new HashMap<>();
        for (E e : raw) {
            adj.computeIfAbsent(e.a, k -> new ArrayList<>()).add(e.b);
            adj.computeIfAbsent(e.b, k -> new ArrayList<>()).add(e.a);
        }
        // Drop tiny disconnected fragments (a lone driveway across the road, say).
        Set<Long> alive = new HashSet<>();
        Set<Long> seen = new HashSet<>();
        for (Long start : adj.keySet()) {
            if (!seen.add(start)) continue;
            List<Long> comp = new ArrayList<>(List.of(start));
            Deque<Long> stack = new ArrayDeque<>(List.of(start));
            while (!stack.isEmpty()) {
                for (Long nb : adj.getOrDefault(stack.pop(), List.of())) {
                    if (seen.add(nb)) {
                        comp.add(nb);
                        stack.push(nb);
                    }
                }
            }
            if (comp.size() >= 6) alive.addAll(comp);
        }
        Map<Long, String> label = new HashMap<>();
        for (E e : raw) {
            if (!e.name.isEmpty()) {
                label.putIfAbsent(e.a, e.name);
                label.putIfAbsent(e.b, e.name);
            }
        }

        String prefix = "osm-" + inst.id.substring(0, Math.min(8, inst.id.length())) + "-";
        clear(inst.id, prefix);

        List<Object[]> nodeRows = new ArrayList<>();
        Grid grid = new Grid(25);
        for (Long id : alive) {
            Pt p = kept.get(id);
            nodeRows.add(new Object[]{prefix + "n" + id, inst.id, label.getOrDefault(id, "Path"), "Outdoor", 0, round(p.x), round(p.y), "place"});
            grid.add(prefix + "n" + id, p.x, p.y);
        }
        List<Object[]> edgeRows = new ArrayList<>();
        for (E e : raw) {
            if (!alive.contains(e.a) || !alive.contains(e.b)) continue;
            String type = e.steps ? "stairs" : "outdoor";
            // Long straight stretches get a point every ~25 m, so a GPS fix always has a path point close by.
            int pieces = e.steps ? 1 : (int) Math.ceil(e.d / 25.0);
            Pt pa = kept.get(e.a), pb = kept.get(e.b);
            String prev = prefix + "n" + e.a;
            for (int k = 1; k < pieces; k++) {
                double t = (double) k / pieces;
                String mid = prefix + "n" + e.a + "_" + e.b + "_" + k;
                double mx = pa.x + (pb.x - pa.x) * t, my = pa.y + (pb.y - pa.y) * t;
                nodeRows.add(new Object[]{mid, inst.id, e.name.isEmpty() ? "Path" : e.name, "Outdoor", 0, round(mx), round(my), "place"});
                grid.add(mid, mx, my);
                edgeRows.add(new Object[]{inst.id, prev, mid, round(e.d / pieces), type, !e.steps, e.steep, false});
                prev = mid;
            }
            edgeRows.add(new Object[]{inst.id, prev, prefix + "n" + e.b, round(e.d / pieces), type, !e.steps, e.steep, false});
        }

        // ---- Buildings: exact outlines, and the real doors of named ones ----
        List<PoiEntity> poiRows = new ArrayList<>();
        List<BuildingShape> shapeRows = new ArrayList<>();
        List<Bld> named = new ArrayList<>();
        Set<String> doorsMade = new HashSet<>();
        int entranceCount = 0;
        for (Bld b : buildings.values()) {
            BuildingShape s = new BuildingShape();
            s.id = prefix + "b" + b.key;
            s.institutionId = inst.id;
            s.name = b.name == null ? "" : clip(b.name, 255);
            s.levels = b.levels;
            s.height = b.height;
            s.minHeight = b.minHeight;
            s.heightSource = b.heightSource;
            s.kind = clip(b.kind, 40);
            s.outline = json(b.rings);
            if (b.name != null && !b.name.isBlank()) {
                List<String> doors = new ArrayList<>();
                String main = null;
                for (Long nid : b.nodeIds) {
                    JsonNode et = entranceTags.get(nid);
                    if (et == null) continue;
                    String access = et.path("access").asText("");
                    if (access.equals("private") || access.equals("no")) continue;
                    double[] p = entrancePos.get(nid);
                    String id = prefix + "e" + nid;
                    if (doors.contains(id)) continue;
                    String kind = et.path("entrance").asText("yes");
                    String lbl = et.has("name") ? et.get("name").asText() : kind.equals("main") ? "Main entrance"
                            : kind.equals("service") ? "Service entrance" : kind.equals("emergency") ? "Emergency exit" : "Entrance";
                    if (et.has("ref")) lbl += " " + et.get("ref").asText();
                    if (kind.equals("emergency") || kind.equals("exit")) continue; // not a way in
                    boolean stepFree = !"no".equals(et.path("wheelchair").asText());
                    doors.add(id);
                    if (main == null || kind.equals("main")) main = id;
                    if (!doorsMade.add(id)) continue; // a door in a wall shared with another building
                    nodeRows.add(new Object[]{id, inst.id, clip(lbl, 255), clip(b.name, 255), 0, round(p[0]), round(p[1]), "entrance"});
                    Grid.Hit h = grid.nearest(p[0], p[1], 150);
                    if (h != null) edgeRows.add(new Object[]{inst.id, id, h.id(), round(Math.max(1, h.distance())), "outdoor", stepFree, false, false});
                    entranceCount++;
                }
                // Doors connected to each other through the building, so routes can cut through it if that's shorter.
                for (int i = 0; i < doors.size(); i++) {
                    for (int j = i + 1; j < doors.size(); j++) {
                        Object[] a = find(nodeRows, doors.get(i)), c = find(nodeRows, doors.get(j));
                        double d = Math.hypot((double) a[5] - (double) c[5], (double) a[6] - (double) c[6]);
                        edgeRows.add(new Object[]{inst.id, doors.get(i), doors.get(j), round(Math.max(1, d * 1.3)), "corridor", true, false, false});
                    }
                }
                s.entrancesMapped = main != null;
                if (main == null) {
                    // No door mapped: route to the side of the building that faces the nearest path, and say so.
                    Grid.Hit best = null;
                    double[] bestV = null;
                    for (double[] v : b.rings.get(0)) {
                        Grid.Hit h = grid.nearest(v[0], v[1], 150);
                        if (h != null && (best == null || h.distance() < best.distance())) {
                            best = h;
                            bestV = v;
                        }
                    }
                    double[] c = bestV != null ? bestV : b.centroid();
                    main = prefix + "s" + b.key;
                    nodeRows.add(new Object[]{main, inst.id, "Side nearest the path", clip(b.name, 255), 0, round(c[0]), round(c[1]), "entrance"});
                    if (best != null) edgeRows.add(new Object[]{inst.id, main, best.id(), round(Math.max(1, best.distance())), "outdoor", b.accessible, false, false});
                }
                b.primaryNode = main;
                b.poiId = prefix + b.key;
                s.poiId = b.poiId;
                PoiEntity poi = new PoiEntity(inst.id, b.poiId, clip(b.name, 255), b.category, clip(b.name, 255), null, 0, null, main, b.keywords);
                poi.openingHours = clip(b.hours, 255);
                poi.wheelchairAccessible = b.accessible;
                if (!s.entrancesMapped) poi.description = "The entrance isn't on the map yet, so directions end at the side of the building nearest a path.";
                poiRows.add(poi);
                named.add(b);
            }
            shapeRows.add(s);
        }

        // ---- Places: inside a building → through its door; otherwise their own point on the nearest path ----
        for (Place p : places.values()) {
            Bld in = containing(named, p.x, p.y);
            String nodeId;
            if (in != null) {
                nodeId = in.primaryNode;
            } else {
                nodeId = prefix + "p" + p.key;
                nodeRows.add(new Object[]{nodeId, inst.id, p.name, "Outdoor", 0, round(p.x), round(p.y), "place"});
                Grid.Hit hit = grid.nearest(p.x, p.y, 150);
                if (hit != null) edgeRows.add(new Object[]{inst.id, nodeId, hit.id(), round(Math.max(1, hit.distance())), "outdoor", p.accessible, false, false});
            }
            PoiEntity poi = new PoiEntity(inst.id, prefix + p.key, clip(p.name, 255), p.category, clip(in == null ? "Outdoor" : in.name, 255),
                    null, 0, null, nodeId, p.keywords);
            poi.openingHours = clip(p.hours, 255);
            poi.wheelchairAccessible = p.accessible;
            poiRows.add(poi);
        }

        // ---- Rooms mapped indoors (where the campus has them): found by floor, reached through the building ----
        int roomCount = 0;
        for (JsonNode el : rooms) {
            JsonNode tags = el.path("tags");
            String ref = tags.path("ref").asText(""), name = tags.path("name:en").asText(tags.path("name").asText(""));
            if (name.isBlank() && ref.isBlank()) continue;
            JsonNode c = el.has("center") ? el.get("center") : el;
            if (!c.has("lat")) continue;
            double[] m = toMeters(lat0, lng0, c.get("lat").asDouble(), c.get("lon").asDouble());
            Bld in = containing(named, m[0], m[1]);
            if (in == null) continue;
            String room = tags.path("room").asText(tags.path("amenity").asText(""));
            PoiCategory cat = switch (room) {
                case "class", "classroom", "lecture", "seminar" -> PoiCategory.classroom;
                case "lab", "laboratory", "computer" -> PoiCategory.lab;
                case "toilets", "toilet" -> PoiCategory.restroom;
                case "office", "administration" -> PoiCategory.office;
                case "auditorium", "conference" -> PoiCategory.auditorium;
                case "library" -> PoiCategory.library;
                case "study", "reading" -> PoiCategory.studySpace;
                default -> PoiCategory.classroom;
            };
            int level = parseLevel(tags.path("level").asText("0"));
            PoiEntity poi = new PoiEntity(inst.id, prefix + "r" + el.path("type").asText().charAt(0) + el.path("id").asText(),
                    clip(name.isBlank() ? "Room " + ref : name, 255), cat, clip(in.name, 255), null, level, ref.isBlank() ? null : clip(ref, 255),
                    in.primaryNode, List.of(room));
            poi.description = level == 0 ? "Inside " + in.name + "." : "Inside " + in.name + ", on floor " + level + ". Directions take you to the building entrance.";
            poiRows.add(poi);
            roomCount++;
        }

        jdbc.batchUpdate("INSERT INTO nav_node (id, institution_id, label, building, floor, x, y, kind) VALUES (?,?,?,?,?,?,?,?)", nodeRows);
        jdbc.batchUpdate("INSERT INTO nav_edge (institution_id, from_id, to_id, distance_meters, type, wheelchair_accessible, steep, blocked) VALUES (?,?,?,?,?,?,?,?)", edgeRows);
        pois.saveAll(poiRows);
        shapes.saveAll(shapeRows);

        // Map extent: everything we imported plus anything drawn by hand.
        List<Map<String, Object>> ext = jdbc.queryForList("SELECT MIN(x) a, MIN(y) b, MAX(x) c, MAX(y) d FROM nav_node WHERE institution_id = ?", inst.id);
        if (!ext.isEmpty() && ext.get(0).get("A") != null) {
            Map<String, Object> r = ext.get(0);
            inst.boundsMinX = ((Number) r.get("A")).doubleValue() - 20;
            inst.boundsMinY = ((Number) r.get("B")).doubleValue() - 20;
            inst.boundsMaxX = ((Number) r.get("C")).doubleValue() + 20;
            inst.boundsMaxY = ((Number) r.get("D")).doubleValue() + 20;
        }
        inst.mapImportedAt = Instant.now();
        institutions.save(inst);
        log.info("OSM import for {}: {} nodes, {} edges, {} places, {} buildings ({} named), {} entrances, {} rooms",
                inst.name, nodeRows.size(), edgeRows.size(), poiRows.size(), shapeRows.size(), named.size(), entranceCount, roomCount);
        return new Result(nodeRows.size(), edgeRows.size(), poiRows.size(), shapeRows.size(), entranceCount, roomCount, radius);
    }

    private static Object[] find(List<Object[]> rows, String id) {
        for (int i = rows.size() - 1; i >= 0; i--) if (rows.get(i)[0].equals(id)) return rows.get(i);
        throw new IllegalStateException(id);
    }

    /** The smallest named building containing the point (a café inside a hall inside a complex → the hall). */
    private static Bld containing(List<Bld> named, double x, double y) {
        Bld best = null;
        for (Bld b : named) if (b.contains(x, y) && (best == null || b.area() < best.area())) best = b;
        return best;
    }

    static int parseLevel(String s) {
        try {
            return (int) Math.round(Double.parseDouble(s.split("[;,]")[0].trim()));
        } catch (Exception e) {
            return 0;
        }
    }

    private static Double number(String s) {
        if (s == null || s.isBlank()) return null;
        try {
            return Double.parseDouble(s.trim().replaceAll("[^0-9.]+$", "").replace(" ", ""));
        } catch (NumberFormatException e) {
            return null;
        }
    }

    private Bld building(double lat0, double lng0, JsonNode el, JsonNode tags, String key) {
        Bld b = new Bld();
        b.key = key;
        b.kind = tags.path("building").asText("yes");
        String name = tags.path("name:en").asText(tags.path("name").asText(""));
        b.name = name.isBlank() ? null : name.trim();
        if (el.has("geometry")) {
            List<double[]> ring = new ArrayList<>();
            for (JsonNode g : el.get("geometry")) ring.add(toMeters(lat0, lng0, g.path("lat").asDouble(), g.path("lon").asDouble()));
            if (ring.size() >= 3) b.rings.add(ring);
            for (JsonNode n : el.path("nodes")) b.nodeIds.add(n.asLong());
        } else {
            for (JsonNode m : el.get("members")) {
                if (!"outer".equals(m.path("role").asText()) || !m.has("geometry")) continue;
                List<double[]> ring = new ArrayList<>();
                for (JsonNode g : m.get("geometry")) ring.add(toMeters(lat0, lng0, g.path("lat").asDouble(), g.path("lon").asDouble()));
                if (ring.size() >= 3) b.rings.add(ring);
            }
        }
        if (b.rings.isEmpty()) return null;
        b.bounds();
        Double h = number(tags.path("height").asText(null));
        Double lv = number(tags.path("building:levels").asText(null));
        Double minH = number(tags.path("min_height").asText(null));
        b.levels = lv == null ? null : (int) Math.round(lv);
        if (h != null) {
            b.height = h;
            b.heightSource = "osm";
        } else if (lv != null) {
            b.height = lv * FLOOR_HEIGHT + ("flat".equals(tags.path("roof:shape").asText("flat")) ? 0 : 1.5);
            b.heightSource = "levels";
        } else {
            b.height = switch (b.kind) {
                case "shed", "garage", "garages", "roof", "carport", "kiosk", "toilets", "hut" -> 3.5;
                case "house", "detached", "residential", "bungalow", "semidetached_house" -> 7;
                default -> 10;
            };
            b.heightSource = "estimate";
        }
        b.minHeight = minH == null ? 0 : minH;
        b.keywords.add(b.kind.equals("yes") ? "building" : b.kind.replace('_', ' '));
        return b;
    }

    private String json(Object o) {
        try {
            List<List<double[]>> rings = (List<List<double[]>>) o;
            List<List<double[]>> rounded = new ArrayList<>();
            for (List<double[]> r : rings) rounded.add(r.stream().map(p -> new double[]{round(p[0]), round(p[1])}).toList());
            return mapper.writeValueAsString(rounded);
        } catch (JsonProcessingException e) {
            throw new IllegalStateException(e);
        }
    }

    /** Removes an earlier OSM import for this institution. */
    private void clear(String institutionId, String prefix) {
        String like = prefix + "%";
        jdbc.update("DELETE FROM nav_edge WHERE institution_id = ? AND (from_id LIKE ? OR to_id LIKE ?)", institutionId, like, like);
        pois.deleteAll(pois.findByInstitutionId(institutionId).stream().filter(p -> p.id.startsWith(prefix)).toList());
        pois.flush();
        shapes.deleteAll(shapes.findByInstitutionId(institutionId).stream().filter(s -> s.id.startsWith(prefix)).toList());
        shapes.flush();
        jdbc.update("DELETE FROM nav_node WHERE institution_id = ? AND id LIKE ?", institutionId, like);
    }

    private Place place(double lat0, double lng0, JsonNode el, JsonNode tags, String key) {
        String amenity = tags.path("amenity").asText(""), shop = tags.path("shop").asText(""), leisure = tags.path("leisure").asText("");
        boolean busStop = "bus_stop".equals(tags.path("highway").asText(""));
        PoiCategory cat;
        String fallbackName;
        switch (amenity) {
            case "restaurant", "cafe", "fast_food", "food_court", "canteen", "ice_cream", "bar", "pub" -> { cat = PoiCategory.food; fallbackName = null; }
            case "toilets" -> { cat = PoiCategory.restroom; fallbackName = "Restroom"; }
            case "atm" -> { cat = PoiCategory.atm; fallbackName = "ATM"; }
            case "bank" -> { cat = PoiCategory.atm; fallbackName = null; }
            case "clinic", "doctors", "hospital", "pharmacy", "first_aid", "dentist" -> { cat = PoiCategory.firstAid; fallbackName = null; }
            case "library" -> { cat = PoiCategory.library; fallbackName = "Library"; }
            case "parking", "bicycle_parking", "motorcycle_parking" -> { cat = PoiCategory.parking; fallbackName = "Parking"; }
            case "bus_station" -> { cat = PoiCategory.busStop; fallbackName = "Bus station"; }
            case "drinking_water", "water_point" -> { cat = PoiCategory.water; fallbackName = "Drinking water"; }
            case "theatre", "arts_centre", "conference_centre", "events_venue", "auditorium" -> { cat = PoiCategory.auditorium; fallbackName = null; }
            case "post_office", "townhall", "police" -> { cat = PoiCategory.office; fallbackName = null; }
            case "printer", "copy_shop" -> { cat = PoiCategory.printing; fallbackName = "Printing"; }
            case "university", "college", "school", "research_institute" -> { cat = PoiCategory.block; fallbackName = null; }
            case "" -> { cat = null; fallbackName = null; }
            default -> { cat = PoiCategory.amenity; fallbackName = null; }
        }
        if (cat == null) {
            if (!shop.isEmpty()) cat = "copyshop".equals(shop) ? PoiCategory.printing : PoiCategory.shop;
            else if (!leisure.isEmpty()) cat = PoiCategory.sports;
            else if (busStop) { cat = PoiCategory.busStop; fallbackName = "Bus stop"; }
            else if (tags.has("office")) cat = PoiCategory.office;
            else return null;
        }
        String name = tags.path("name:en").asText(tags.path("name").asText(""));
        if (name.isBlank()) name = fallbackName;
        if (name == null || name.isBlank()) return null;
        double lat, lng;
        if (el.has("lat")) {
            lat = el.get("lat").asDouble();
            lng = el.get("lon").asDouble();
        } else if (el.has("center")) {
            lat = el.get("center").path("lat").asDouble();
            lng = el.get("center").path("lon").asDouble();
        } else {
            return null;
        }
        double[] m = toMeters(lat0, lng0, lat, lng);
        return new Place(key, name.trim(), cat, m[0], m[1], keywords(tags), tags.path("opening_hours").asText(null),
                !"no".equals(tags.path("wheelchair").asText()), tags.has("building"));
    }

    private static List<String> keywords(JsonNode tags) {
        List<String> out = new ArrayList<>();
        for (String k : List.of("amenity", "shop", "leisure", "cuisine", "building", "office")) {
            String v = tags.path(k).asText("");
            if (!v.isEmpty() && !v.equals("yes")) out.add(v.replace('_', ' '));
        }
        return out;
    }

    /** Douglas–Peucker between two kept points. */
    private static void simplify(List<Pt> pts, int i, int j, double tol, List<Integer> keep) {
        if (j - i < 2) return;
        Pt a = pts.get(i), b = pts.get(j);
        double dx = b.x - a.x, dy = b.y - a.y, len = Math.hypot(dx, dy);
        int worst = -1;
        double worstD = tol;
        for (int k = i + 1; k < j; k++) {
            Pt p = pts.get(k);
            double d = len < 1e-6 ? Math.hypot(p.x - a.x, p.y - a.y) : Math.abs(dy * p.x - dx * p.y + b.x * a.y - b.y * a.x) / len;
            if (d > worstD) {
                worstD = d;
                worst = k;
            }
        }
        if (worst < 0) return;
        keep.add(worst);
        simplify(pts, i, worst, tol, keep);
        simplify(pts, worst, j, tol, keep);
    }

    private static double round(double v) { return Math.round(v * 10) / 10.0; }

    private static String clip(String s, int max) { return s == null ? null : s.length() <= max ? s : s.substring(0, max); }

    /** Bucketed nearest-node search. */
    private static final class Grid {
        record Hit(String id, double distance) {}

        private final double cell;
        private final Map<Long, List<Object[]>> cells = new HashMap<>();

        Grid(double cell) { this.cell = cell; }

        private long key(long cx, long cy) { return (cx << 32) ^ (cy & 0xffffffffL); }

        void add(String id, double x, double y) {
            cells.computeIfAbsent(key((long) Math.floor(x / cell), (long) Math.floor(y / cell)), k -> new ArrayList<>()).add(new Object[]{id, x, y});
        }

        Hit nearest(double x, double y, double max) {
            long cx = (long) Math.floor(x / cell), cy = (long) Math.floor(y / cell);
            int rings = (int) Math.ceil(max / cell);
            Hit best = null;
            for (int r = 0; r <= rings; r++) {
                for (long i = cx - r; i <= cx + r; i++) {
                    for (long j = cy - r; j <= cy + r; j++) {
                        if (Math.max(Math.abs(i - cx), Math.abs(j - cy)) != r) continue;
                        for (Object[] o : cells.getOrDefault(key(i, j), List.of())) {
                            double d = Math.hypot((double) o[1] - x, (double) o[2] - y);
                            if (d <= max && (best == null || d < best.distance())) best = new Hit((String) o[0], d);
                        }
                    }
                }
                // Anything in a further ring is at least r*cell away.
                if (best != null && best.distance() <= r * cell) break;
            }
            return best;
        }
    }
}
