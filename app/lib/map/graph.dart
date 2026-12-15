import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import '../core/api.dart';
import '../core/session.dart';

// =============================================================================================
// Model
// =============================================================================================

enum NodeKind { place, elevator, stairs, entrance, ramp }

enum EdgeType { corridor, stairs, elevator, ramp, outdoor }

enum PoiCategory {
  classroom, lab, block, food, restroom, atm, firstAid, library, printing, parking, busStop, amenity, water, studySpace, office,
  auditorium, sports, shop
}

/// Where the campus is in the real world. Plan coordinates are metres from [lat0]/[lng0], x to the east and
/// y to the south; the server's importer uses the same formula (OsmImporter.toMeters).
class GeoFrame {
  static const earthRadius = 6371008.8;
  final double lat0, lng0;
  final String tileUrl, attribution;
  final int maxZoom;
  final DateTime? importedAt;

  const GeoFrame(this.lat0, this.lng0, {required this.tileUrl, required this.attribution, this.maxZoom = 19, this.importedAt});

  double get _cos => math.cos(lat0 * math.pi / 180);

  Offset toMeters(double lat, double lng) =>
      Offset((lng - lng0) * math.pi / 180 * _cos * earthRadius, -(lat - lat0) * math.pi / 180 * earthRadius);

  (double lat, double lng) toLatLng(Offset m) =>
      (lat0 - m.dy / earthRadius * 180 / math.pi, lng0 + m.dx / (earthRadius * _cos) * 180 / math.pi);

  static GeoFrame? fromGraph(Json g) {
    final o = g.mo('origin');
    if (o == null) return null;
    final t = g.mo('tiles') ?? const {};
    return GeoFrame(
      o.d('lat'),
      o.d('lng'),
      tileUrl: t.s('url', 'https://tile.openstreetmap.org/{z}/{x}/{y}.png'),
      attribution: t.s('attribution', '© OpenStreetMap contributors'),
      maxZoom: t['maxZoom'] is num ? (t['maxZoom'] as num).toInt() : 19,
      importedAt: g.t('mapImportedAt'),
    );
  }
}

/// A building's real outline (from OpenStreetMap or drawn by the institution), with its height and floors.
class BuildingShape {
  final String id, name;
  final String? poiId;
  final List<List<Offset>> rings;
  final int? levels;
  final double height, minHeight;

  /// "osm" (measured), "levels" (floors × 3.2 m) or "estimate" (no height data on the map yet).
  final String heightSource;
  final bool entrancesMapped;
  late final Rect bounds = _bounds();

  BuildingShape(this.id, this.name, this.poiId, this.rings, this.levels, this.height, this.minHeight, this.heightSource, this.entrancesMapped);

  factory BuildingShape.fromJson(Json j) => BuildingShape(
        j.s('id'),
        j.s('name'),
        j.so('poiId'),
        [
          for (final r in (j['outline'] as List? ?? const []))
            [for (final p in (r as List)) Offset(((p as List)[0] as num).toDouble(), (p[1] as num).toDouble())],
        ],
        j['levels'] is num ? (j['levels'] as num).toInt() : null,
        j['height'] is num ? (j['height'] as num).toDouble() : 10,
        j['minHeight'] is num ? (j['minHeight'] as num).toDouble() : 0,
        j.s('heightSource', 'estimate'),
        j.b('entrancesMapped'),
      );

  Rect _bounds() {
    var r = Rect.zero;
    var first = true;
    for (final ring in rings) {
      for (final p in ring) {
        r = first ? Rect.fromLTWH(p.dx, p.dy, 0, 0) : r.expandToInclude(Rect.fromLTWH(p.dx, p.dy, 0, 0));
        first = false;
      }
    }
    return r;
  }

  bool contains(Offset p) {
    if (!bounds.inflate(0.01).contains(p)) return false;
    var inside = false;
    for (final ring in rings) {
      for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
        final a = ring[i], b = ring[j];
        if ((a.dy > p.dy) != (b.dy > p.dy) && p.dx < (b.dx - a.dx) * (p.dy - a.dy) / (b.dy - a.dy) + a.dx) inside = !inside;
      }
    }
    return inside;
  }

  Offset get center => bounds.center;
}

/// Where [p] falls along a polyline: distance along it, distance from it, and the segment index.
({double along, double off, int segment, Offset snapped}) projectOnPolyline(List<Offset> line, Offset p) {
  var best = (along: 0.0, off: double.infinity, segment: 0, snapped: line.isEmpty ? p : line.first);
  var walked = 0.0;
  for (var i = 0; i + 1 < line.length; i++) {
    final a = line[i], b = line[i + 1];
    final ab = b - a;
    final len2 = ab.distanceSquared;
    final t = len2 == 0 ? 0.0 : (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / len2).clamp(0.0, 1.0);
    final q = a + ab * t;
    final d = (p - q).distance;
    if (d < best.off) best = (along: walked + ab.distance * t, off: d, segment: i, snapped: q);
    walked += ab.distance;
  }
  return best;
}

T _enum<T extends Enum>(List<T> values, Object? name, T fallback) =>
    values.firstWhere((v) => v.name == name, orElse: () => fallback);

String floorName(int f) => f == 0 ? 'Ground floor' : 'Floor $f';
String floorShort(int f) => f == 0 ? 'G' : '$f';

class NavNode {
  final String id, label, building;
  final int floor;
  final double x, y;
  final NodeKind kind;
  final String? maintenanceNote;

  const NavNode({
    required this.id,
    required this.label,
    required this.building,
    required this.floor,
    required this.x,
    required this.y,
    this.kind = NodeKind.place,
    this.maintenanceNote,
  });

  Offset get pos => Offset(x, y);
  bool get outdoor => building == 'Outdoor';

  factory NavNode.fromJson(Json j) => NavNode(
        id: j.s('id'),
        label: j.s('label'),
        building: j.s('building'),
        floor: j.i('floor'),
        x: j.d('x'),
        y: j.d('y'),
        kind: _enum(NodeKind.values, j['kind'], NodeKind.place),
        maintenanceNote: j.so('maintenanceNote'),
      );
}

class NavEdge {
  final String fromId, toId;
  final double distance;
  final EdgeType type;
  final bool accessible, steep, blocked;

  const NavEdge(this.fromId, this.toId, this.distance, this.type,
      {this.accessible = true, this.steep = false, this.blocked = false});

  static String keyFor(String a, String b) => a.compareTo(b) <= 0 ? '$a|$b' : '$b|$a';
  String get key => keyFor(fromId, toId);
  bool get vertical => type == EdgeType.stairs || type == EdgeType.elevator;

  NavEdge reversed() => NavEdge(toId, fromId, distance, type, accessible: accessible, steep: steep, blocked: blocked);

  factory NavEdge.fromJson(Json j) => NavEdge(
        j.s('fromId'),
        j.s('toId'),
        j.d('distanceMeters'),
        _enum(EdgeType.values, j['type'], EdgeType.corridor),
        accessible: j.b('wheelchairAccessible', true),
        steep: j.b('steep'),
        blocked: j.b('blocked'),
      );
}

class Poi {
  final String id, name, building;
  final PoiCategory category;
  final String? buildingCode, roomNumber, nodeId, openingHours, description, maintenanceNote;
  final int floor;
  final int? capacity;
  final bool accessible, accessibleEntrance, accessibleRestroom, bookable;
  final List<String> keywords;

  const Poi({
    required this.id,
    required this.name,
    required this.building,
    required this.category,
    required this.floor,
    this.buildingCode,
    this.roomNumber,
    this.nodeId,
    this.openingHours,
    this.description,
    this.maintenanceNote,
    this.capacity,
    this.accessible = true,
    this.accessibleEntrance = false,
    this.accessibleRestroom = false,
    this.bookable = false,
    this.keywords = const [],
  });

  factory Poi.fromJson(Json j) => Poi(
        id: j.s('id'),
        name: j.s('name'),
        building: j.s('building'),
        category: _enum(PoiCategory.values, j['category'], PoiCategory.amenity),
        floor: j.i('floor'),
        buildingCode: j.so('buildingCode'),
        roomNumber: j.so('roomNumber'),
        nodeId: j.so('nodeId'),
        openingHours: j.so('openingHours'),
        description: j.so('description'),
        maintenanceNote: j.so('maintenanceNote'),
        capacity: (j['capacity'] as num?)?.toInt(),
        accessible: j.b('wheelchairAccessible', true),
        accessibleEntrance: j.b('accessibleEntrance'),
        accessibleRestroom: j.b('accessibleRestroom'),
        bookable: j.b('bookableRoom'),
        keywords: ((j['keywords'] as List?) ?? const []).cast<String>(),
      );

  /// "Science Block · Room 201 · Floor 2"
  String get locationLine {
    final parts = <String>[if (building != 'Outdoor') building, if (roomNumber != null) 'Room $roomNumber'];
    if (building != 'Outdoor') parts.add(floorName(floor));
    return parts.isEmpty ? 'Outdoors' : parts.join(' · ');
  }
}

class Building {
  final String name;
  final Rect footprint;
  final List<int> floors;
  final String? code;
  const Building(this.name, this.footprint, this.floors, this.code);
}

/// A community report that affects routing (blocked corridor / broken elevator) or crowding.
class LiveReport {
  final String id, kind, targetId;
  final String? note;
  final int confirmations;
  final bool affectsRouting, mine;
  final DateTime? createdAt;

  const LiveReport(this.id, this.kind, this.targetId, this.note, this.confirmations, this.affectsRouting, this.mine, this.createdAt);

  factory LiveReport.fromJson(Json j) => LiveReport(
        j.s('id'), j.s('kind'), j.s('targetId'), j.so('note'), j.i('confirmations'), j.b('affectsRouting'), j.b('mine'), j.t('createdAt'));
}

// =============================================================================================
// Graph
// =============================================================================================

class CampusGraph {
  final Map<String, NavNode> nodes = {};
  final Map<String, List<NavEdge>> _adj = {};
  final List<NavEdge> edges = [];
  final List<Poi> pois;
  late final Rect bounds;
  late final GeoFrame? geo;
  late final List<BuildingShape> footprints;
  late final Map<String, BuildingShape> footprintByPoi = {for (final b in footprints) if (b.poiId != null) b.poiId!: b};
  late final Map<String, Building> buildings;
  late final Map<String, Poi> poiById = {for (final p in pois) p.id: p};
  late final Map<String, Poi> poiByNode = {for (final p in pois.reversed) if (p.nodeId != null) p.nodeId!: p};

  CampusGraph(Json graph, this.pois) {
    for (final n in graph.l('nodes')) {
      final node = NavNode.fromJson(n);
      nodes[node.id] = node;
      _adj.putIfAbsent(node.id, () => []);
    }
    for (final e in graph.l('edges')) {
      final edge = NavEdge.fromJson(e);
      if (!nodes.containsKey(edge.fromId) || !nodes.containsKey(edge.toId)) continue;
      edges.add(edge);
      _adj[edge.fromId]!.add(edge);
      _adj[edge.toId]!.add(edge.reversed());
    }
    final b = graph.mo('bounds');
    bounds = b != null
        ? Rect.fromLTRB(b.d('minX'), b.d('minY'), b.d('maxX'), b.d('maxY'))
        : _derivedBounds();
    buildings = _deriveBuildings();
    geo = GeoFrame.fromGraph(graph);
    footprints = [
      for (final b in graph.l('buildings'))
        if (b['outline'] is List && (b['outline'] as List).isNotEmpty) BuildingShape.fromJson(b),
    ];
  }

  /// The building at a point on the map (smallest one, if they overlap).
  BuildingShape? footprintAt(Offset p) {
    BuildingShape? best;
    for (final b in footprints) {
      if (b.contains(p) && (best == null || b.bounds.width * b.bounds.height < best.bounds.width * best.bounds.height)) best = b;
    }
    return best;
  }

  /// All the ways into a building at ground level (its mapped doors), so routes can use the nearest one.
  List<String> entrancesOf(String building) => [
        for (final n in nodes.values)
          if (n.building == building && n.kind == NodeKind.entrance && n.floor == 0) n.id,
      ];

  /// The point on the walking network nearest to [p]: the edge it lies on and how far along it.
  ({NavEdge edge, double t, double distance})? nearestOnNetwork(Offset p, {int floor = 0}) {
    ({NavEdge edge, double t, double distance})? best;
    for (final e in edges) {
      final a = nodes[e.fromId]!, b = nodes[e.toId]!;
      if (e.vertical) continue;
      if (!(a.outdoor || a.floor == floor) || !(b.outdoor || b.floor == floor)) continue;
      final ab = b.pos - a.pos;
      final len2 = ab.distanceSquared;
      final t = len2 == 0 ? 0.0 : (((p.dx - a.x) * ab.dx + (p.dy - a.y) * ab.dy) / len2).clamp(0.0, 1.0);
      final d = (p - (a.pos + ab * t)).distance;
      if (best == null || d < best.distance) best = (edge: e, t: t, distance: d);
    }
    return best;
  }

  Rect _derivedBounds() {
    if (nodes.isEmpty) return const Rect.fromLTWH(0, 0, 100, 100);
    final xs = nodes.values.map((n) => n.x), ys = nodes.values.map((n) => n.y);
    return Rect.fromLTRB(xs.reduce(math.min) - 10, ys.reduce(math.min) - 10, xs.reduce(math.max) + 10, ys.reduce(math.max) + 10);
  }

  /// Building outlines are derived from where its nodes are, so any institution's graph draws a sensible
  /// map without hand-made floor plans.
  Map<String, Building> _deriveBuildings() {
    final groups = <String, List<NavNode>>{};
    for (final n in nodes.values) {
      if (n.outdoor || n.building.isEmpty) continue;
      groups.putIfAbsent(n.building, () => []).add(n);
    }
    final codes = <String, String>{};
    for (final p in pois) {
      if (p.buildingCode != null) codes[p.building] = p.buildingCode!;
    }
    return {
      for (final e in groups.entries)
        e.key: Building(
          e.key,
          Rect.fromLTRB(
            e.value.map((n) => n.x).reduce(math.min) - 3,
            e.value.map((n) => n.y).reduce(math.min) - 3,
            e.value.map((n) => n.x).reduce(math.max) + 3,
            e.value.map((n) => n.y).reduce(math.max) + 3,
          ),
          (e.value.map((n) => n.floor).toSet().toList()..sort()),
          codes[e.key],
        ),
    };
  }

  Iterable<NavEdge> edgesOf(String id) => _adj[id] ?? const [];

  List<int> get allFloors => (nodes.values.map((n) => n.floor).toSet().toList()..sort());

  NavNode? nearestNode(Offset p, {int? floor, bool placesOnly = false}) {
    NavNode? best;
    var bestD = double.infinity;
    for (final n in nodes.values) {
      if (floor != null && n.floor != floor && !n.outdoor) continue;
      if (placesOnly && n.kind != NodeKind.place && n.kind != NodeKind.entrance) continue;
      final d = (n.pos - p).distanceSquared;
      if (d < bestD) {
        bestD = d;
        best = n;
      }
    }
    return best;
  }

  /// A sensible default starting point: the first entrance (or any node).
  String get defaultStart =>
      nodes.values.firstWhere((n) => n.kind == NodeKind.entrance && n.outdoor, orElse: () =>
          nodes.values.firstWhere((n) => n.kind == NodeKind.entrance, orElse: () => nodes.values.first)).id;

  /// Edge keys closed by confirmed community reports.
  Set<String> blockedKeys(List<LiveReport> reports) {
    final out = <String>{};
    for (final r in reports.where((r) => r.affectsRouting)) {
      if (r.kind == 'pathBlocked') {
        out.add(r.targetId.contains('|') ? NavEdge.keyFor(r.targetId.split('|')[0], r.targetId.split('|')[1]) : r.targetId);
      } else if (r.kind == 'elevatorBroken') {
        for (final e in edgesOf(r.targetId)) {
          if (e.type == EdgeType.elevator) out.add(e.key);
        }
      }
    }
    return out;
  }
}

// =============================================================================================
// Route planning
// =============================================================================================

class RoutePrefs {
  final double metersPerMinute;
  final bool avoidStairs, preferElevators, avoidSteep;
  final Set<String> blocked;
  final Map<String, double> crowdByBuilding; // 0..1

  const RoutePrefs({
    this.metersPerMinute = 78,
    this.avoidStairs = false,
    this.preferElevators = false,
    this.avoidSteep = false,
    this.blocked = const {},
    this.crowdByBuilding = const {},
  });

  factory RoutePrefs.from(AppSettings s, {Set<String> blocked = const {}, Map<String, double> crowd = const {}}) => RoutePrefs(
        metersPerMinute: s.walkingMetersPerMinute.toDouble(),
        avoidStairs: s.avoidStairs,
        preferElevators: s.preferElevators,
        avoidSteep: s.avoidSteep,
        blocked: blocked,
        crowdByBuilding: crowd,
      );
}

enum StepKind { start, walk, outside, enter, exit, elevator, stairs, ramp, arrive }

class RouteStep {
  final StepKind kind;
  final String text; // full sentence
  final String short; // for "…, then <short>"
  final double meters;
  final int seconds;
  final int floor;
  final String building;
  final int startIndex, endIndex; // indices into PlannedRoute.nodeIds
  const RouteStep(this.kind, this.text, this.short, this.meters, this.seconds, this.floor, this.building, this.startIndex, this.endIndex);
}

class PlannedRoute {
  final RouteMode mode;
  final List<String> nodeIds;
  final List<NavEdge> edges;
  final double meters;
  final int seconds;
  final int floorChanges;
  final double outdoorMeters;
  final bool stepFree;
  final List<RouteStep> steps;
  final List<String> warnings;

  const PlannedRoute(this.mode, this.nodeIds, this.edges, this.meters, this.seconds, this.floorChanges, this.outdoorMeters,
      this.stepFree, this.steps, this.warnings);

  int get minutes => math.max(1, (seconds / 60).ceil());
  bool get isEmpty => nodeIds.length < 2;
  String signature() => nodeIds.join('>');
}

class RoutePlanner {
  RoutePlanner(this.g);
  final CampusGraph g;

  static const elevatorWaitSeconds = 40.0;
  static const elevatorSecondsPerFloor = 6.0;

  /// Real walking time of one edge in seconds.
  double edgeSeconds(NavEdge e, RoutePrefs p) {
    final mps = p.metersPerMinute / 60;
    switch (e.type) {
      case EdgeType.elevator:
        final note = g.nodes[e.toId]?.maintenanceNote ?? g.nodes[e.fromId]?.maintenanceNote;
        return elevatorWaitSeconds + elevatorSecondsPerFloor + (note != null ? 60 : 0);
      case EdgeType.stairs:
        return e.distance / (mps * 0.45); // climbing is much slower than walking
      case EdgeType.ramp:
        return e.distance / (mps * (e.steep ? 0.7 : 0.9));
      case EdgeType.corridor:
      case EdgeType.outdoor:
        return e.distance / mps;
    }
  }

  double? _cost(NavEdge e, RouteMode mode, RoutePrefs p) {
    if (e.blocked || p.blocked.contains(e.key)) return null;
    final stepFreeNeeded = mode == RouteMode.accessible || p.avoidStairs;
    if (stepFreeNeeded && (e.type == EdgeType.stairs || !e.accessible)) return null;
    var c = mode == RouteMode.shortest ? (e.type == EdgeType.elevator ? 4.0 : e.distance) : edgeSeconds(e, p);
    if (e.steep && (p.avoidSteep || mode == RouteMode.accessible)) c *= 4;
    if (p.preferElevators && e.type == EdgeType.stairs) c *= 3;
    switch (mode) {
      case RouteMode.indoor:
        if (e.type == EdgeType.outdoor || e.type == EdgeType.ramp && (g.nodes[e.toId]?.outdoor ?? false)) c *= 8;
      case RouteMode.fewerFloors:
        if (e.vertical) c += 150;
      case RouteMode.leastCrowded:
        final b = g.nodes[e.toId]?.building ?? '';
        c *= 1 + 3 * (p.crowdByBuilding[b] ?? 0);
      default:
        break;
    }
    return c;
  }

  PlannedRoute? plan(String from, String to, RouteMode mode, RoutePrefs p) => planMulti({from: 0}, {to}, mode, p);

  /// A* search from any of [starts] (each with metres already to walk, e.g. to the end of the path you're
  /// standing on) to whichever of [goals] is cheapest to reach (e.g. the nearest of a building's doors).
  /// The heuristic is straight-line distance at walking pace, which never overestimates, so the result is
  /// exactly as good as plain Dijkstra but explores far fewer points on a large campus.
  PlannedRoute? planMulti(Map<String, double> starts, Set<String> goals, RouteMode mode, RoutePrefs p) {
    starts = {for (final e in starts.entries) if (g.nodes.containsKey(e.key)) e.key: e.value};
    goals = goals.where(g.nodes.containsKey).toSet();
    if (starts.isEmpty || goals.isEmpty) return null;
    final here = starts.keys.where(goals.contains).firstOrNull;
    if (here != null) {
      final n = g.nodes[here]!;
      return PlannedRoute(mode, [here], const [], 0, 0, 0, 0, true, [
        RouteStep(StepKind.arrive, "You're already here.", 'arrive', 0, 0, n.floor, n.building, 0, 0)
      ], const []);
    }
    final goalNodes = goals.map((id) => g.nodes[id]!).toList();
    final perMeter = mode == RouteMode.shortest ? 1.0 : 60 / p.metersPerMinute;
    final s0 = {for (final e in starts.entries) e.key: e.value * perMeter};
    double h(String id) {
      final n = g.nodes[id]!;
      var best = double.infinity;
      for (final t in goalNodes) {
        final d = (n.pos - t.pos).distance;
        if (d < best) best = d;
      }
      // 0.95: hand-drawn paths can be a touch shorter than the straight line; this keeps the estimate optimistic.
      return best * perMeter * 0.95;
    }

    final dist = <String, double>{...s0};
    final prev = <String, NavEdge>{};
    final done = <String>{};
    final heap = _Heap();
    for (final e in s0.entries) {
      heap.push(e.key, e.value + h(e.key));
    }
    String? reached;
    while (heap.isNotEmpty) {
      final (id, _) = heap.pop();
      if (!done.add(id)) continue;
      if (goals.contains(id)) {
        reached = id;
        break;
      }
      final d = dist[id]!;
      for (final e in g.edgesOf(id)) {
        if (done.contains(e.toId)) continue;
        final c = _cost(e, mode, p);
        if (c == null) continue;
        final nd = d + c;
        if (nd < (dist[e.toId] ?? double.infinity)) {
          dist[e.toId] = nd;
          prev[e.toId] = e;
          heap.push(e.toId, nd + h(e.toId));
        }
      }
    }
    if (reached == null) return null;
    final edges = <NavEdge>[];
    var cur = reached;
    while (!s0.containsKey(cur) || prev.containsKey(cur) && dist[cur]! < s0[cur]!) {
      final e = prev[cur]!;
      edges.add(e);
      cur = e.fromId;
    }
    final from = cur;
    final path = edges.reversed.toList();
    final ids = [from, ...path.map((e) => e.toId)];
    final meters = path.fold<double>(0, (a, e) => a + (e.vertical ? 0 : e.distance));
    final secs = path.fold<double>(0, (a, e) => a + edgeSeconds(e, p));
    final floors = path.where((e) => e.vertical).length;
    final outdoor = path.where((e) => e.type == EdgeType.outdoor).fold<double>(0, (a, e) => a + e.distance);
    final stepFree = path.every((e) => e.type != EdgeType.stairs && e.accessible);
    final warnings = <String>[
      for (final e in path.where((e) => e.steep)) 'Includes a steep ramp near ${g.nodes[e.toId]?.label ?? 'the route'}.',
      for (final id in ids)
        if (g.nodes[id]?.maintenanceNote != null) g.nodes[id]!.maintenanceNote!,
    ];
    return PlannedRoute(mode, ids, path, meters, secs.round(), floors, outdoor, stepFree, describe(ids, path, p), warnings.toSet().toList());
  }

  /// Where a route from a real position may start: both ends of the path you're on, with the metres to each.
  Map<String, double> startsAt(Offset point) {
    final hit = g.nearestOnNetwork(point);
    if (hit == null) return const {};
    final len = hit.edge.distance;
    return {hit.edge.fromId: hit.t * len, hit.edge.toId: (1 - hit.t) * len};
  }

  /// Where a route to [poi] may end: a building's place → any of its ground-floor doors; anything else → its point.
  Set<String> goalsFor(Poi poi) {
    final node = poi.nodeId == null ? null : g.nodes[poi.nodeId];
    if (node == null) return const {};
    if (node.kind == NodeKind.entrance && node.floor == 0 && !node.outdoor) {
      final doors = g.entrancesOf(node.building);
      if (doors.isNotEmpty) return doors.toSet();
    }
    return {node.id};
  }

  /// Plans every mode and keeps the distinct ones, so the user sees real alternatives (not five copies).
  List<PlannedRoute> alternatives(String from, String to, RoutePrefs p, {RouteMode preferred = RouteMode.fastest}) =>
      alternativesMulti({from: 0}, {to}, p, preferred: preferred);

  List<PlannedRoute> alternativesMulti(Map<String, double> starts, Set<String> goals, RoutePrefs p, {RouteMode preferred = RouteMode.fastest}) {
    final out = <PlannedRoute>[];
    final seen = <String>{};
    final order = [preferred, ...RouteMode.values.where((m) => m != preferred)];
    for (final m in order) {
      if (m == RouteMode.leastCrowded && p.crowdByBuilding.isEmpty && m != preferred) continue;
      final r = planMulti(starts, goals, m, p);
      if (r == null) continue;
      if (seen.add(r.signature())) out.add(r);
    }
    return out;
  }

  // ---- Instructions -------------------------------------------------------------------------

  List<RouteStep> describe(List<String> ids, List<NavEdge> path, RoutePrefs p) {
    final steps = <RouteStep>[];
    if (path.isEmpty) return steps;
    final mps = p.metersPerMinute / 60;
    var i = 0;
    while (i < path.length) {
      final e = path[i];
      final from = g.nodes[e.fromId]!;
      if (e.type == EdgeType.elevator || e.type == EdgeType.stairs) {
        var j = i;
        while (j + 1 < path.length && path[j + 1].type == e.type) {
          j++;
        }
        final target = g.nodes[path[j].toId]!;
        final up = target.floor > from.floor;
        final secs = path.sublist(i, j + 1).fold<double>(0, (a, x) => a + edgeSeconds(x, p)).round();
        if (e.type == EdgeType.elevator) {
          steps.add(RouteStep(StepKind.elevator, 'Take the elevator ${up ? 'up' : 'down'} to ${floorName(target.floor)}.',
              'take the elevator to ${floorName(target.floor)}', 0, secs, target.floor, target.building, i, j + 1));
        } else {
          final n = (target.floor - from.floor).abs();
          steps.add(RouteStep(
              StepKind.stairs,
              'Take the stairs ${up ? 'up' : 'down'} $n floor${n == 1 ? '' : 's'} to ${floorName(target.floor)}.',
              'take the stairs to ${floorName(target.floor)}',
              0,
              secs,
              target.floor,
              target.building,
              i,
              j + 1));
        }
        i = j + 1;
        continue;
      }
      // A run of horizontal edges with the same "context" (inside one building / outside / ramp).
      final outside = from.outdoor || g.nodes[e.toId]!.outdoor;
      var j = i;
      double meters = e.distance;
      while (j + 1 < path.length) {
        final nx = path[j + 1];
        if (nx.vertical) break;
        final a = g.nodes[nx.fromId]!, b = g.nodes[nx.toId]!;
        final nxOutside = a.outdoor || b.outdoor;
        if (nxOutside != outside || nx.type == EdgeType.ramp || e.type == EdgeType.ramp) break;
        // Break the run at a real turn so instructions read "turn left" at corners.
        if (_turn(g.nodes[path[j].fromId]!, a, b) != null && nx.distance > 6 && meters > 6) break;
        j++;
        meters += nx.distance;
      }
      final end = g.nodes[path[j].toId]!;
      final secs = (meters / mps).round();
      final turn = i > 0 && !path[i - 1].vertical ? _turn(g.nodes[path[i - 1].fromId]!, from, g.nodes[e.toId]!) : null;
      final dist = _m(meters);
      if (e.type == EdgeType.ramp) {
        steps.add(RouteStep(StepKind.ramp, 'Follow the ramp ($dist)${e.steep ? ' — it is steep' : ''}.', 'follow the ramp', meters, secs,
            end.floor, end.building, i, j + 1));
      } else if (outside && !from.outdoor && from.kind == NodeKind.entrance) {
        steps.add(RouteStep(StepKind.exit, 'Leave ${from.building} through the ${from.label.toLowerCase().replaceAll(from.building.toLowerCase(), '').trim()}, then walk $dist towards ${_toward(end)}.',
            'leave the building', meters, secs, end.floor, end.building, i, j + 1));
      } else if (outside) {
        steps.add(RouteStep(StepKind.outside, '${turn != null ? '${_cap(turn)} and walk' : 'Walk'} $dist outside towards ${_toward(end)}.',
            'walk $dist outside', meters, secs, end.floor, end.building, i, j + 1));
      } else if (from.outdoor || (i > 0 && g.nodes[path[i - 1].fromId]!.outdoor)) {
        steps.add(RouteStep(StepKind.enter, 'Enter ${end.building}${from.kind == NodeKind.entrance ? '' : ''} and walk $dist${_along(end)}.',
            'enter ${end.building}', meters, secs, end.floor, end.building, i, j + 1));
      } else {
        steps.add(RouteStep(StepKind.walk, '${turn != null ? '${_cap(turn)} and walk' : 'Walk'} $dist${_along(end)}.', 'walk $dist',
            meters, secs, end.floor, end.building, i, j + 1));
      }
      i = j + 1;
    }
    final last = g.nodes[ids.last]!;
    final poi = g.poiByNode[last.id];
    final side = path.length >= 2 ? _side(g.nodes[path.last.fromId]!, last, g.nodes[path[path.length - 2].fromId]!) : null;
    steps.add(RouteStep(StepKind.arrive, 'Arrive at ${poi?.name ?? last.label}${side != null ? ' — it\'s on your $side' : ''}.',
        'arrive', 0, 0, last.floor, last.building, ids.length - 1, ids.length - 1));
    return steps;
  }

  String _toward(NavNode n) {
    final poi = g.poiByNode[n.id];
    if (poi != null) return poi.name;
    if (n.kind == NodeKind.entrance) return n.label;
    return n.outdoor ? n.label : n.building;
  }

  String _along(NavNode end) {
    if (end.kind == NodeKind.elevator) return ' to the elevator';
    if (end.kind == NodeKind.stairs) return ' to the stairs';
    if (end.kind == NodeKind.entrance) return ' to the ${end.label.toLowerCase().contains('entrance') ? 'exit' : end.label}';
    final poi = g.poiByNode[end.id];
    return poi != null ? ' to ${poi.name}' : ' along the corridor';
  }

  /// Turn between segment a→b and b→c (map y grows downward).
  static String? _turn(NavNode a, NavNode b, NavNode c) {
    final v1 = b.pos - a.pos, v2 = c.pos - b.pos;
    if (v1.distance < 1 || v2.distance < 1) return null;
    final angle = math.atan2(v1.dx * v2.dy - v1.dy * v2.dx, v1.dx * v2.dx + v1.dy * v2.dy) * 180 / math.pi;
    if (angle.abs() < 30) return null;
    if (angle.abs() > 150) return 'turn around';
    return angle > 0 ? 'turn right' : 'turn left';
  }

  /// Which side the destination is on relative to the direction of travel along the corridor.
  static String? _side(NavNode corridor, NavNode dest, NavNode before) {
    final travel = corridor.pos - before.pos;
    final toDest = dest.pos - corridor.pos;
    if (travel.distance < 1 || toDest.distance < 1) return null;
    final cross = travel.dx * toDest.dy - travel.dy * toDest.dx;
    if (cross.abs() < travel.distance * toDest.distance * 0.3) return null;
    return cross > 0 ? 'right' : 'left';
  }

  static String _m(double m) => m < 10 ? '${m.round()} m' : '${(m / 5).round() * 5} m';
  static String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}

class _Heap {
  final _ids = <String>[];
  final _ds = <double>[];
  bool get isNotEmpty => _ids.isNotEmpty;

  void push(String id, double d) {
    _ids.add(id);
    _ds.add(d);
    var i = _ids.length - 1;
    while (i > 0) {
      final p = (i - 1) >> 1;
      if (_ds[p] <= _ds[i]) break;
      _swap(i, p);
      i = p;
    }
  }

  (String, double) pop() {
    final top = (_ids.first, _ds.first);
    final lastId = _ids.removeLast(), lastD = _ds.removeLast();
    if (_ids.isNotEmpty) {
      _ids[0] = lastId;
      _ds[0] = lastD;
      var i = 0;
      while (true) {
        final l = 2 * i + 1, r = l + 1;
        var m = i;
        if (l < _ds.length && _ds[l] < _ds[m]) m = l;
        if (r < _ds.length && _ds[r] < _ds[m]) m = r;
        if (m == i) break;
        _swap(i, m);
        i = m;
      }
    }
    return top;
  }

  void _swap(int a, int b) {
    final ti = _ids[a], td = _ds[a];
    _ids[a] = _ids[b];
    _ds[a] = _ds[b];
    _ids[b] = ti;
    _ds[b] = td;
  }
}

/// Headline for the next-instruction card: "Walk 25 m, then take the elevator to Floor 3".
String combinedInstruction(List<RouteStep> steps, int index) {
  if (index >= steps.length) return '';
  final s = steps[index];
  final base = s.text.endsWith('.') ? s.text.substring(0, s.text.length - 1) : s.text;
  if (index + 1 < steps.length && s.kind != StepKind.arrive && steps[index + 1].kind != StepKind.arrive && s.meters < 60) {
    return '$base, then ${steps[index + 1].short}.';
  }
  return '$base.';
}
