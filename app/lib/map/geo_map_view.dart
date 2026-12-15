import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../ui/components.dart';
import 'campus_state.dart';
import 'graph.dart';
import 'poi_style.dart';

/// The campus on a real street map (OpenStreetMap), with the live GPS dot, its accuracy circle and
/// heading, the planned route, closed paths and places. Used whenever the institution has a location.
class GeoCampusMap extends StatefulWidget {
  const GeoCampusMap({
    super.key,
    required this.graph,
    required this.controller,
    required this.floor,
    this.route,
    this.walkedMeters,
    this.destinationPoiId,
    this.selectedPoiId,
    this.position,
    this.reports = const [],
    this.onTapPoi,
    this.onTapEmpty,
    this.onLongPressNode,
    this.onReady,
    this.onUserMove,
    this.bottomPadding = 0,
    this.snappedPoint,
  });

  /// During navigation: where you are on the route (your fix snapped onto the path), drawn instead of the
  /// raw fix so the dot doesn't wander into buildings beside the path.
  final Offset? snappedPoint;

  final CampusGraph graph;
  final MapController controller;
  final int floor;
  final PlannedRoute? route;

  /// During navigation: how far along the route you are. The part behind you is drawn faded.
  final double? walkedMeters;
  final String? destinationPoiId;
  final String? selectedPoiId;
  final MyPosition? position;
  final List<LiveReport> reports;
  final ValueChanged<Poi>? onTapPoi;
  final VoidCallback? onTapEmpty;
  final ValueChanged<NavNode>? onLongPressNode;
  final VoidCallback? onReady;

  /// The person dragged or zoomed the map (so "follow me" should pause).
  final VoidCallback? onUserMove;
  final double bottomPadding;

  @override
  State<GeoCampusMap> createState() => _GeoCampusMapState();
}

LatLng latLngOf(GeoFrame geo, Offset m) {
  final (lat, lng) = geo.toLatLng(m);
  return LatLng(lat, lng);
}

/// The area covered by the campus map, as real-world bounds.
LatLngBounds campusBounds(CampusGraph g) {
  final geo = g.geo!;
  final pts = g.nodes.values.where((n) => n.outdoor || n.floor == 0).map((n) => n.pos).toList();
  if (pts.isEmpty) {
    final c = latLngOf(geo, Offset.zero);
    return LatLngBounds(LatLng(c.latitude - 0.003, c.longitude - 0.003), LatLng(c.latitude + 0.003, c.longitude + 0.003));
  }
  // Trim outliers (a road leaving campus) so the default view is the campus itself.
  final xs = pts.map((p) => p.dx).toList()..sort();
  final ys = pts.map((p) => p.dy).toList()..sort();
  final lo = (pts.length * 0.03).floor(), hi = math.max(lo, (pts.length * 0.97).ceil() - 1);
  return LatLngBounds(latLngOf(geo, Offset(xs[lo], ys[hi])), latLngOf(geo, Offset(xs[hi], ys[lo])));
}

class _GeoCampusMapState extends State<GeoCampusMap> {
  double _zoom = 16;

  CampusGraph get g => widget.graph;
  GeoFrame get geo => g.geo!;
  LatLng _ll(Offset m) => latLngOf(geo, m);

  bool _visible(NavNode n) => n.outdoor || n.floor == widget.floor || n.kind == NodeKind.entrance;

  /// Tapping a building selects it, so any building on the map can be a destination.
  void _tap(LatLng at) {
    final b = g.footprintAt(geo.toMeters(at.latitude, at.longitude));
    final poi = b?.poiId == null ? null : g.poiById[b!.poiId];
    if (poi != null && widget.onTapPoi != null) {
      widget.onTapPoi!(poi);
    } else {
      widget.onTapEmpty?.call();
    }
  }

  void _longPress(LatLng at) {
    final cb = widget.onLongPressNode;
    if (cb == null) return;
    final n = g.nearestNode(geo.toMeters(at.latitude, at.longitude), floor: widget.floor);
    if (n != null) cb(n);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final tones = context.tones;
    final route = widget.route;
    final pos = widget.position;

    // ---- Route: walked part faded, the rest bold ----
    final routeLayers = <Polyline>[];
    if (route != null && !route.isEmpty) {
      final pts = route.nodeIds.map((id) => g.nodes[id]!.pos).toList();
      final walked = widget.walkedMeters ?? 0;
      final ahead = <LatLng>[], behind = <LatLng>[];
      var acc = 0.0;
      for (var i = 0; i < pts.length; i++) {
        if (i > 0) {
          final seg = (pts[i] - pts[i - 1]).distance;
          if (acc < walked && acc + seg > walked) {
            final t = (walked - acc) / seg;
            final cut = _ll(pts[i - 1] + (pts[i] - pts[i - 1]) * t);
            behind.add(cut);
            ahead.add(cut);
          }
          acc += seg;
        }
        (acc <= walked ? behind : ahead).add(_ll(pts[i]));
      }
      if (behind.length > 1) {
        routeLayers.add(Polyline(points: behind, strokeWidth: 6, color: colors.outline.withValues(alpha: 0.7)));
      }
      if (ahead.length > 1) {
        routeLayers.add(Polyline(points: ahead, strokeWidth: 7, color: colors.primary, borderStrokeWidth: 2.5, borderColor: Colors.white));
      }
    }

    // ---- Exact building outlines; the selected / destination building stands out ----
    final selectedBuilding = {
      for (final id in [widget.selectedPoiId, widget.destinationPoiId])
        if (id != null) ...[
          g.footprintByPoi[id]?.id,
          g.footprintAt(g.nodes[g.poiById[id]?.nodeId]?.pos ?? const Offset(1e9, 1e9))?.id,
        ],
    }.whereType<String>().toSet();
    final polygons = <Polygon>[
      for (final b in g.footprints)
        Polygon(
          points: [for (final p in b.rings.first) _ll(p)],
          holePointsList: null,
          color: selectedBuilding.contains(b.id)
              ? colors.primary.withValues(alpha: 0.45)
              : (b.name.isEmpty ? tones.mapBuilding.withValues(alpha: 0.35) : tones.mapBuilding.withValues(alpha: 0.75)),
          borderColor: selectedBuilding.contains(b.id) ? colors.primary : colors.outline.withValues(alpha: 0.6),
          borderStrokeWidth: selectedBuilding.contains(b.id) ? 2.5 : 0.8,
        ),
      for (final b in g.footprints)
        for (final extra in b.rings.skip(1))
          Polygon(points: [for (final p in extra) _ll(p)], color: tones.mapBuilding.withValues(alpha: 0.75), borderColor: colors.outline.withValues(alpha: 0.6), borderStrokeWidth: 0.8),
    ];

    // ---- Closed paths (admin closures and confirmed reports) ----
    final blockedKeys = g.blockedKeys(widget.reports);
    final closed = <Polyline>[
      for (final e in g.edges)
        if ((e.blocked || blockedKeys.contains(e.key)) && _visible(g.nodes[e.fromId]!) && _visible(g.nodes[e.toId]!))
          Polyline(
            points: [_ll(g.nodes[e.fromId]!.pos), _ll(g.nodes[e.toId]!.pos)],
            strokeWidth: 5,
            color: tones.danger,
            pattern: StrokePattern.dashed(segments: const [8, 6]),
          ),
    ];

    // ---- Places: buildings always; small amenities once zoomed in ----
    // Keep the overview readable: buildings appear from street level, other places closer in.
    final showBuildings = _zoom >= 16.5;
    final showSmall = _zoom >= 17.5;
    final showLabels = _zoom >= 18.5;
    final markers = <Marker>[];
    for (final p in g.pois) {
      final n = p.nodeId == null ? null : g.nodes[p.nodeId];
      if (n == null || !_visible(n)) continue;
      final important = p.id == widget.selectedPoiId || p.id == widget.destinationPoiId;
      if (important) continue; // drawn as a pin below
      final isBuilding = p.category == PoiCategory.block;
      if (isBuilding ? !showBuildings : !showSmall) continue;
      final style = PoiStyle.of(p.category);
      markers.add(Marker(
        point: _ll(n.pos),
        width: showLabels ? 120 : 30,
        height: showLabels ? 52 : 30,
        alignment: showLabels ? const Alignment(0, 0.35) : Alignment.center,
        child: Semantics(
          button: true,
          label: p.name,
          child: GestureDetector(
            onTap: () => widget.onTapPoi?.call(p),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: style.color,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                  boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 3, offset: Offset(0, 1))],
                ),
                child: Icon(style.icon, size: 14, color: Colors.white),
              ),
              if (showLabels)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    p.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: style.color,
                      shadows: const [Shadow(color: Colors.white, blurRadius: 3), Shadow(color: Colors.white, blurRadius: 3)],
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ));
    }

    // ---- Selected place / destination pins ----
    for (final id in {widget.selectedPoiId, widget.destinationPoiId}.whereType<String>()) {
      final p = g.poiById[id];
      final n = p?.nodeId == null ? null : g.nodes[p!.nodeId];
      if (p == null || n == null) continue;
      final style = PoiStyle.of(p.category);
      markers.add(Marker(
        point: _ll(n.pos),
        width: 44,
        height: 54,
        alignment: Alignment.topCenter,
        child: GestureDetector(
          onTap: () => widget.onTapPoi?.call(p),
          child: Stack(alignment: Alignment.topCenter, children: [
            Icon(Icons.location_on, size: 54, color: id == widget.destinationPoiId ? tones.danger : style.color,
                shadows: const [Shadow(color: Colors.black38, blurRadius: 6)]),
            Positioned(top: 11, child: Icon(style.icon, size: 18, color: Colors.white)),
          ]),
        ),
      ));
    }

    // ---- You ----
    final circles = <CircleMarker>[];
    if (pos != null) {
      final where = widget.snappedPoint ?? pos.point ?? g.nodes[pos.nodeId]?.pos;
      if (where != null) {
        final ll = _ll(where);
        final fresh = !pos.stale;
        circles.add(CircleMarker(
          point: ll,
          radius: math.max(3, pos.accuracyMeters.toDouble()),
          useRadiusInMeter: true,
          color: colors.primary.withValues(alpha: 0.12),
          borderColor: colors.primary.withValues(alpha: 0.35),
          borderStrokeWidth: 1,
        ));
        markers.add(Marker(
          point: ll,
          width: 56,
          height: 56,
          child: IgnorePointer(
            child: Semantics(
              label: 'You are here',
              child: Stack(alignment: Alignment.center, children: [
                if (pos.heading != null)
                  Transform.rotate(
                    angle: pos.heading! * math.pi / 180,
                    child: CustomPaint(size: const Size(56, 56), painter: _HeadingPainter(colors.primary)),
                  ),
                Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: fresh ? colors.primary : colors.outline,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 3),
                    boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 4)],
                  ),
                ),
              ]),
            ),
          ),
        ));
      }
    }

    final dark = context.isDark;
    return FlutterMap(
      mapController: widget.controller,
      options: MapOptions(
        initialCameraFit: CameraFit.bounds(bounds: campusBounds(g), padding: EdgeInsets.fromLTRB(24, 140, 24, 80 + widget.bottomPadding)),
        // Zooming out stops around the campus, and its middle can't be dragged off screen.
        minZoom: 14,
        maxZoom: 21,
        cameraConstraint: CameraConstraint.containCenter(bounds: _around(campusBounds(g))),
        backgroundColor: tones.mapGround,
        interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
        onTap: (_, at) => _tap(at),
        onLongPress: (_, at) => _longPress(at),
        onMapReady: widget.onReady,
        onPositionChanged: (camera, hasGesture) {
          if (hasGesture) widget.onUserMove?.call();
          final z = camera.zoom;
          bool crossed(double t) => (z >= t) != (_zoom >= t);
          if (crossed(16.5) || crossed(17.5) || crossed(18.5)) {
            setState(() => _zoom = z);
          } else {
            _zoom = z;
          }
        },
      ),
      children: [
        TileLayer(
          urlTemplate: geo.tileUrl,
          userAgentPackageName: 'app.solvio.campus',
          maxNativeZoom: geo.maxZoom,
          maxZoom: 21,
          tileBuilder: dark ? darkModeTileBuilder : null,
        ),
        if (polygons.isNotEmpty && _zoom >= 15) PolygonLayer(polygons: polygons, polygonLabels: false),
        if (closed.isNotEmpty) PolylineLayer(polylines: closed),
        if (routeLayers.isNotEmpty) PolylineLayer(polylines: routeLayers),
        if (circles.isNotEmpty) CircleLayer(circles: circles),
        MarkerLayer(markers: markers),
        SimpleAttributionLayer.singleLink(
          text: geo.attribution,
          backgroundColor: colors.surface.withValues(alpha: 0.85),
          foregroundColor: colors.onSurface,
          onTap: () => openLink(context, 'https://www.openstreetmap.org/copyright'),
        ),
      ],
    );
  }
}

/// The soft cone in front of the dot showing which way you're walking.
class _HeadingPainter extends CustomPainter {
  _HeadingPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final path = Path()
      ..moveTo(c.dx, c.dy)
      ..lineTo(c.dx - 13, c.dy - 26)
      ..quadraticBezierTo(c.dx, c.dy - 32, c.dx + 13, c.dy - 26)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..shader = RadialGradient(colors: [color.withValues(alpha: 0.55), color.withValues(alpha: 0)])
            .createShader(Rect.fromCircle(center: c, radius: 30)),
    );
  }

  @override
  bool shouldRepaint(_HeadingPainter old) => old.color != color;
}

/// [b] grown by half its size on every side: room to pan around the campus without losing it.
LatLngBounds _around(LatLngBounds b) {
  final dLat = (b.north - b.south).abs() / 2 + 0.001, dLng = (b.east - b.west).abs() / 2 + 0.001;
  return LatLngBounds(LatLng(b.south - dLat, b.west - dLng), LatLng(b.north + dLat, b.east + dLng));
}
