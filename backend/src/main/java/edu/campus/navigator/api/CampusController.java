package edu.campus.navigator.api;

import edu.campus.navigator.domain.CampusInfo.*;
import edu.campus.navigator.domain.Enums.ReportKind;
import edu.campus.navigator.domain.Institution;
import edu.campus.navigator.domain.NodeEntity;
import edu.campus.navigator.domain.PoiEntity;
import edu.campus.navigator.domain.ReportEntity;
import edu.campus.navigator.repo.Repositories.*;
import edu.campus.navigator.security.AuthUser;
import edu.campus.navigator.service.AcademicService;
import edu.campus.navigator.service.ReportService;
import edu.campus.navigator.service.ReportService.ReportDto;
import edu.campus.navigator.util.Http;
import edu.campus.navigator.util.Obj;
import java.time.*;
import java.time.temporal.ChronoUnit;
import java.util.*;
import java.util.stream.Collectors;
import org.springframework.http.ResponseEntity;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

/** Everything about the physical campus: map graph, places, live reports, positioning, crowds, transport, safety. */
@RestController
@RequestMapping("/api/v1/campus")
public class CampusController {
    private final AcademicService academics;
    private final NodeRepo nodes; private final EdgeRepo edges; private final PoiRepo pois;
    @org.springframework.beans.factory.annotation.Autowired private BuildingShapeRepo buildingShapes;
    @org.springframework.beans.factory.annotation.Autowired private com.fasterxml.jackson.databind.ObjectMapper json;
    private final ReportService reportService; private final ReportRepo reportRepo;
    private final CheckpointRepo checkpoints; private final PresenceRepo presence;
    private final TransportRouteRepo transportRoutes; private final TransportNoticeRepo transportNotices;
    private final EmergencyContactRepo emergencyContacts; private final SafetyAlertRepo safetyAlerts;
    private final CourseRepo courses; private final EnrollmentRepo enrollments;

    @org.springframework.beans.factory.annotation.Value("${campus.map.tile-url:https://tile.openstreetmap.org/{z}/{x}/{y}.png}") String tileUrl;
    @org.springframework.beans.factory.annotation.Value("${campus.map.tile-attribution:© OpenStreetMap contributors}") String tileAttribution;
    @org.springframework.beans.factory.annotation.Value("${campus.map.tile-max-zoom:19}") int tileMaxZoom;

    public CampusController(AcademicService academics, NodeRepo nodes, EdgeRepo edges, PoiRepo pois, ReportService reportService,
                            ReportRepo reportRepo, CheckpointRepo checkpoints, PresenceRepo presence,
                            TransportRouteRepo transportRoutes, TransportNoticeRepo transportNotices,
                            EmergencyContactRepo emergencyContacts, SafetyAlertRepo safetyAlerts, CourseRepo courses,
                            EnrollmentRepo enrollments) {
        this.academics = academics; this.nodes = nodes; this.edges = edges; this.pois = pois; this.reportService = reportService;
        this.reportRepo = reportRepo; this.checkpoints = checkpoints; this.presence = presence; this.transportRoutes = transportRoutes;
        this.transportNotices = transportNotices; this.emergencyContacts = emergencyContacts; this.safetyAlerts = safetyAlerts;
        this.courses = courses; this.enrollments = enrollments;
    }

    // ---- Map -------------------------------------------------------------------

    @GetMapping("/graph")
    public Obj graph(AuthUser user) {
        Institution i = academics.institution(user.institutionId());
        Obj out = Obj.of();
        if (i.latitude != null && i.longitude != null) {
            // Real-world placement: the app shows the campus on a street map and follows the device's GPS.
            out.with("origin", Obj.of().with("lat", i.latitude).with("lng", i.longitude))
                    .with("tiles", Obj.of().with("url", tileUrl).with("attribution", tileAttribution).with("maxZoom", tileMaxZoom))
                    .with("mapImportedAt", i.mapImportedAt);
        }
        return out
                .with("bounds", Obj.of().with("minX", i.boundsMinX).with("minY", i.boundsMinY).with("maxX", i.boundsMaxX).with("maxY", i.boundsMaxY))
                .with("nodes", nodes.findByInstitutionId(i.id))
                .with("buildings", buildingShapes.findByInstitutionId(i.id).stream().map(b -> {
                    try {
                        return Obj.of().with("id", b.id).with("name", b.name).with("poiId", b.poiId).with("levels", b.levels)
                                .with("height", b.height).with("minHeight", b.minHeight).with("heightSource", b.heightSource)
                                .with("entrancesMapped", b.entrancesMapped).with("outline", json.readTree(b.outline));
                    } catch (Exception e) {
                        return Obj.of().with("id", b.id);
                    }
                }).toList())
                .with("edges", edges.findByInstitutionId(i.id));
    }

    @GetMapping("/pois")
    public List<PoiEntity> pois(AuthUser user) {
        return pois.findByInstitutionId(user.institutionId());
    }

    // ---- Live reports (moved here from /api/v1/reports) ------------------------------

    @GetMapping("/reports")
    public List<ReportDto> reports(AuthUser user) { return reportService.active(user); }

    public record CreateReportRequest(ReportKind kind, String targetId, String note) {}

    @PostMapping("/reports")
    public ReportDto createReport(AuthUser user, @RequestBody CreateReportRequest body) {
        return reportService.create(user, body.kind(), body.targetId(), body.note());
    }

    @PostMapping("/reports/{id}/confirm")
    public ReportDto confirm(AuthUser user, @PathVariable String id) { return reportService.confirm(user, id); }

    /** 200 + report while votes are still needed; 204 once the report is cleared. */
    @PostMapping("/reports/{id}/resolve")
    public ResponseEntity<ReportDto> resolve(AuthUser user, @PathVariable String id) {
        ReportDto updated = reportService.resolve(user, id);
        return updated == null ? ResponseEntity.noContent().build() : ResponseEntity.ok(updated);
    }

    // ---- Indoor positioning: QR checkpoints ---------------------------------------------

    /**
     * Resolves a scanned checkpoint code (payload "solvio://checkpoint/CODE" or just "CODE") to a map node,
     * and records an anonymous presence ping (no user id) for the crowd heatmap.
     */
    @PostMapping("/checkpoints/scan")
    @Transactional
    public Obj scan(AuthUser user, @RequestBody Map<String, String> body) {
        String raw = Http.required(body.get("code"), "code");
        String code = raw.contains("/") ? raw.substring(raw.lastIndexOf('/') + 1) : raw;
        Checkpoint cp = checkpoints.findByCodeIgnoreCase(code.trim())
                .filter(c -> c.institutionId.equals(user.institutionId()))
                .orElseThrow(() -> Http.notFound("Checkpoint"));
        NodeEntity node = nodes.findById(cp.nodeId).orElseThrow(() -> Http.notFound("Checkpoint location"));
        PresencePing ping = new PresencePing();
        ping.institutionId = user.institutionId();
        ping.nodeId = node.id;
        ping.building = node.building;
        presence.save(ping);
        return Obj.of().with("nodeId", node.id).with("label", cp.label != null ? cp.label : node.label)
                .with("floor", node.floor).with("building", node.building)
                .with("x", node.x).with("y", node.y).with("facing", cp.facing);
    }

    /** Teachers/admins can print these as QR codes and stick them around campus. */
    @GetMapping("/checkpoints")
    public List<Checkpoint> checkpoints(AuthUser user) {
        if (user.isStudent()) throw Http.forbidden("Only staff can list checkpoints");
        return checkpoints.findByInstitutionId(user.institutionId());
    }

    /** Opt-in anonymous "I'm here" ping when the user sets their location manually (Settings → share presence). */
    @PostMapping("/presence")
    @Transactional
    public void ping(AuthUser user, @RequestBody Map<String, String> body) {
        NodeEntity node = nodes.findById(Http.required(body.get("nodeId"), "nodeId"))
                .filter(n -> n.institutionId.equals(user.institutionId())).orElseThrow(() -> Http.notFound("Node"));
        PresencePing p = new PresencePing();
        p.institutionId = user.institutionId();
        p.nodeId = node.id;
        p.building = node.building;
        presence.save(p);
    }

    @Scheduled(fixedDelay = 15 * 60_000)
    @Transactional
    public void prunePresence() { presence.deleteByCreatedAtBefore(Instant.now().minus(Duration.ofHours(3))); }

    // ---- Crowd heatmap -------------------------------------------------------------------

    /**
     * How busy each building/place is right now, from three honest signals: anonymous check-ins in the last
     * 30 minutes, live "crowded"/"full" reports, and how many enrolled students have a class there now.
     */
    @GetMapping("/heatmap")
    public Obj heatmap(AuthUser user) {
        Institution inst = academics.institution(user.institutionId());
        Map<String, PoiEntity> poiMap = academics.poisById(inst.id);
        Map<String, Double> byBuilding = new HashMap<>();
        Map<String, Double> byPoi = new HashMap<>();
        Map<String, Integer> checkIns = new HashMap<>();

        for (PresencePing p : presence.findByInstitutionIdAndCreatedAtAfter(inst.id, Instant.now().minus(Duration.ofMinutes(30)))) {
            if (p.building != null) {
                byBuilding.merge(p.building, 1.0, Double::sum);
                checkIns.merge(p.building, 1, Integer::sum);
            }
        }
        for (ReportEntity r : reportRepo.findByInstitutionIdAndResolvedFalseAndExpiresAtAfter(inst.id, Instant.now())) {
            if (r.kind != ReportKind.crowded && r.kind != ReportKind.full) continue;
            PoiEntity p = poiMap.get(r.targetId);
            if (p == null) continue;
            double w = (r.kind == ReportKind.full ? 8 : 5) * Math.min(3, r.confirmedBy.size());
            byPoi.merge(p.id, w, Double::sum);
            if (p.building != null) byBuilding.merge(p.building, w, Double::sum);
        }
        LocalDate today = academics.today(inst);
        LocalTime now = LocalTime.now(academics.zone(inst));
        List<edu.campus.navigator.domain.Academic.Course> running = courses.findByInstitutionId(inst.id).stream()
                .filter(c -> Objects.equals(c.term, inst.currentTermName)).toList();
        for (Obj o : academics.occurrences(inst, running, today, today)) {
            if ("cancelled".equals(o.get("status"))) continue;
            LocalTime s = LocalTime.parse((String) o.get("start")), e = LocalTime.parse((String) o.get("end"));
            if (now.isBefore(s) || now.isAfter(e)) continue;
            PoiEntity p = poiMap.get((String) o.get("poiId"));
            if (p == null) continue;
            double students = enrollments.findByCourseId((String) o.get("courseId")).size();
            byPoi.merge(p.id, students / 4.0, Double::sum);
            if (p.building != null) byBuilding.merge(p.building, students / 6.0, Double::sum);
        }
        double max = Math.max(10, byBuilding.values().stream().mapToDouble(Double::doubleValue).max().orElse(0));
        List<Obj> buildings = byBuilding.entrySet().stream()
                .sorted(Map.Entry.<String, Double>comparingByValue().reversed())
                .map(e -> Obj.of().with("building", e.getKey()).with("level", AcademicService.round2(Math.min(1, e.getValue() / max)))
                        .with("checkIns", checkIns.getOrDefault(e.getKey(), 0)))
                .toList();
        double maxPoi = Math.max(10, byPoi.values().stream().mapToDouble(Double::doubleValue).max().orElse(0));
        List<Obj> places = byPoi.entrySet().stream()
                .map(e -> Obj.of().with("poiId", e.getKey()).with("level", AcademicService.round2(Math.min(1, e.getValue() / maxPoi))))
                .toList();
        return Obj.of().with("updatedAt", Instant.now().toString()).with("buildings", buildings).with("places", places);
    }

    // ---- Free rooms / empty study spaces ------------------------------------------------

    /** Bookable rooms with no class for at least the next {@code minutes} minutes. */
    @GetMapping("/free-rooms")
    public List<Obj> freeRooms(AuthUser user, @RequestParam(defaultValue = "60") int minutes) {
        Institution inst = academics.institution(user.institutionId());
        LocalDate today = academics.today(inst);
        LocalTime now = LocalTime.now(academics.zone(inst));
        LocalTime until = now.plusMinutes(Math.max(15, Math.min(minutes, 240)));
        List<edu.campus.navigator.domain.Academic.Course> running = courses.findByInstitutionId(inst.id).stream()
                .filter(c -> Objects.equals(c.term, inst.currentTermName)).toList();
        List<Obj> todays = academics.occurrences(inst, running, today, today).stream()
                .filter(o -> !"cancelled".equals(o.get("status"))).toList();
        List<Obj> out = new ArrayList<>();
        for (PoiEntity p : pois.findByInstitutionId(inst.id)) {
            if (!p.bookableRoom && p.category != edu.campus.navigator.domain.Enums.PoiCategory.studySpace) continue;
            LocalTime nextClass = null;
            boolean busy = false;
            for (Obj o : todays) {
                if (!p.id.equals(o.get("poiId"))) continue;
                LocalTime s = LocalTime.parse((String) o.get("start")), e = LocalTime.parse((String) o.get("end"));
                if (s.isBefore(until) && e.isAfter(now)) busy = true;
                if (s.isAfter(now) && (nextClass == null || s.isBefore(nextClass))) nextClass = s;
            }
            if (busy) continue;
            out.add(Obj.of().with("poiId", p.id).with("name", p.name).with("building", p.building).with("floor", p.floor)
                    .with("capacity", p.capacity).with("freeUntil", nextClass == null ? null : nextClass.toString())
                    .with("studySpace", p.category == edu.campus.navigator.domain.Enums.PoiCategory.studySpace));
        }
        out.sort(Comparator.comparing((Obj o) -> o.get("freeUntil") == null ? "99:99" : (String) o.get("freeUntil")).reversed());
        return out;
    }

    // ---- Transport ------------------------------------------------------------------------

    @GetMapping("/transport")
    public Obj transport(AuthUser user) {
        Institution inst = academics.institution(user.institutionId());
        ZoneId zone = academics.zone(inst);
        ZonedDateTime now = ZonedDateTime.now(zone);
        List<Obj> routes = new ArrayList<>();
        for (TransportRoute r : transportRoutes.findByInstitutionIdOrderByName(inst.id)) {
            Set<String> days = Set.of(r.days.split(","));
            boolean runsToday = days.contains(String.valueOf(now.getDayOfWeek().getValue()));
            List<Obj> stops = new ArrayList<>();
            for (String s : r.stops) {
                String[] p = s.split("\\|");
                stops.add(Obj.of().with("name", p[0]).with("offset", p.length > 1 ? Integer.parseInt(p[1].trim()) : 0));
            }
            List<String> upcoming = new ArrayList<>();
            if (runsToday) {
                for (String d : r.departures) {
                    LocalTime t = LocalTime.parse(d);
                    if (t.isAfter(now.toLocalTime().minusMinutes(1))) upcoming.add(d);
                    if (upcoming.size() == 4) break;
                }
            }
            Integer minutesToNext = upcoming.isEmpty() ? null
                    : (int) ChronoUnit.MINUTES.between(now.toLocalTime(), LocalTime.parse(upcoming.get(0)));
            routes.add(Obj.of().with("id", r.id).with("name", r.name).with("color", r.color).with("description", r.description)
                    .with("stops", stops).with("departures", r.departures).with("upcoming", upcoming).with("runsToday", runsToday)
                    .with("days", r.days).with("minutesToNext", minutesToNext).with("campusStopPoiId", r.campusStopPoiId));
        }
        List<Obj> notices = transportNotices.findByInstitutionIdAndExpiresAtAfterOrderByCreatedAtDesc(inst.id, Instant.now()).stream()
                .map(n -> Obj.of().with("id", n.id).with("routeId", n.routeId).with("message", n.message)
                        .with("createdAt", n.createdAt.toString())).toList();
        return Obj.of().with("routes", routes).with("notices", notices)
                .with("note", "Times are from the published timetable. Live vehicle tracking needs a GPS feed from the bus operator.");
    }

    // ---- Emergency & safety ------------------------------------------------------------------

    @GetMapping("/emergency")
    public Obj emergency(AuthUser user) {
        String inst = user.institutionId();
        List<PoiEntity> firstAid = pois.findByInstitutionId(inst).stream()
                .filter(p -> p.category == edu.campus.navigator.domain.Enums.PoiCategory.firstAid).toList();
        return Obj.of()
                .with("contacts", emergencyContacts.findByInstitutionIdOrderBySortOrder(inst))
                .with("alerts", safetyAlerts.findByInstitutionIdAndExpiresAtAfterOrderByCreatedAtDesc(inst, Instant.now()))
                .with("firstAidPoiIds", firstAid.stream().map(p -> p.id).collect(Collectors.toList()));
    }
}
