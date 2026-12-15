import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'campus_state.dart';
import 'graph.dart';

/// The campus in 3D: every building's real outline raised to its real height (from OpenStreetMap's height or
/// floor count; estimated where the map has neither), with paths, your route, your position and the
/// destination. Drag to turn and tilt, pinch to zoom, drag with two fingers to move, tap a building to pick it.
class Campus3DView extends StatefulWidget {
  const Campus3DView({
    super.key,
    required this.graph,
    this.route,
    this.walkedMeters,
    this.position,
    this.destinationPoiId,
    this.selectedPoiId,
    this.onTapPoi,
    this.follow = false,
  });

  final CampusGraph graph;
  final PlannedRoute? route;
  final double? walkedMeters;
  final Offset? position;
  final String? destinationPoiId;
  final String? selectedPoiId;
  final ValueChanged<Poi>? onTapPoi;

  /// Keep the camera on [position], looking the way the route goes (for navigation).
  final bool follow;

  @override
  State<Campus3DView> createState() => _Campus3DViewState();
}

class Camera3D {
  Offset target;
  double yaw; // radians, 0 = looking north
  double pitch; // radians above the horizon
  double distance; // metres from the target

  Camera3D(this.target, {this.yaw = 0, this.pitch = 0.75, this.distance = 450});

  /// World (x east, y south, z up) → screen. Returns null behind the camera.
  ({Offset p, double depth})? project(double x, double y, double z, Size size) {
    final dx = x - target.dx, dy = y - target.dy;
    final c = math.cos(yaw), s = math.sin(yaw);
    final rx = dx * c - dy * s;
    final ry = dx * s + dy * c;
    final sp = math.sin(pitch), cp = math.cos(pitch);
    final camX = rx;
    final camY = -ry * sp + z * cp;
    final depth = -ry * cp - z * sp + distance;
    if (depth < 2) return null;
    final f = size.height * 1.1;
    return (p: Offset(size.width / 2 + f * camX / depth, size.height * 0.55 - f * camY / depth), depth: depth);
  }
}

class _Campus3DViewState extends State<Campus3DView> {
  late Camera3D _cam = _initialCamera();
  double _startDistance = 450;
  Size _size = Size.zero;
  List<_Shape> _lastShapes = const [];

  Camera3D _initialCamera() {
    final g = widget.graph;
    final focus = widget.position ?? _destinationCenter() ?? _campusCenter();
    final span = g.footprints.isEmpty ? 400.0 : math.min(1200.0, math.max(250.0, _campusSpan()));
    return Camera3D(focus, yaw: 0, pitch: 0.75, distance: widget.follow ? 220 : span);
  }

  Offset _campusCenter() {
    final g = widget.graph;
    if (g.footprints.isEmpty) return g.bounds.center;
    final xs = g.footprints.map((b) => b.center.dx).toList()..sort();
    final ys = g.footprints.map((b) => b.center.dy).toList()..sort();
    return Offset(xs[xs.length ~/ 2], ys[ys.length ~/ 2]);
  }

  double _campusSpan() {
    final g = widget.graph;
    final xs = g.footprints.map((b) => b.center.dx).toList()..sort();
    final ys = g.footprints.map((b) => b.center.dy).toList()..sort();
    final lo = (xs.length * 0.1).floor(), hi = (xs.length * 0.9).floor().clamp(0, xs.length - 1);
    return math.max(xs[hi] - xs[lo], ys[hi] - ys[lo]) * 1.1;
  }

  Offset? _destinationCenter() {
    final id = widget.destinationPoiId ?? widget.selectedPoiId;
    if (id == null) return null;
    final b = widget.graph.footprintByPoi[id];
    if (b != null) return b.center;
    final n = widget.graph.nodes[widget.graph.poiById[id]?.nodeId];
    return n?.pos;
  }

  @override
  void didUpdateWidget(Campus3DView old) {
    super.didUpdateWidget(old);
    if (widget.follow && widget.position != null) {
      _cam.target = widget.position!;
      final dir = _routeDirection();
      if (dir != null) _cam.yaw = dir;
    } else if (old.destinationPoiId != widget.destinationPoiId || old.selectedPoiId != widget.selectedPoiId) {
      final c = _destinationCenter();
      if (c != null) _cam.target = c;
    }
  }

  /// Which way the route heads from where you are, so "up" on screen is the way to walk.
  double? _routeDirection() {
    final r = widget.route, pos = widget.position;
    if (r == null || pos == null || r.nodeIds.length < 2) return null;
    final pts = r.nodeIds.map((id) => widget.graph.nodes[id]!.pos).toList();
    final proj = projectOnPolyline(pts, pos);
    final i = math.min(proj.segment + 1, pts.length - 1);
    final v = pts[i] - proj.snapped;
    if (v.distance < 1) return null;
    // Rotate so the segment points "north" on screen.
    return math.atan2(v.dx, -v.dy);
  }

  void _tap(TapUpDetails d) {
    // Front-most roof under the finger.
    for (final s in _lastShapes.reversed) {
      if (s.roof != null && s.roof!.contains(d.localPosition) && s.building.poiId != null) {
        final poi = widget.graph.poiById[s.building.poiId];
        if (poi != null) widget.onTapPoi?.call(poi);
        return;
      }
    }
  }

  void _resetView() => setState(() => _cam = _initialCamera());

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      _size = c.biggest;
      return Stack(children: [
        Positioned.fill(
          child: GestureDetector(
            onTapUp: _tap,
            onScaleStart: (d) {
              _startDistance = _cam.distance;
            },
            onScaleUpdate: (d) {
              setState(() {
                if (d.pointerCount == 1) {
                  // One finger: turn (sideways) and tilt (up/down).
                  _cam.yaw += d.focalPointDelta.dx * 0.006;
                  _cam.pitch = (_cam.pitch + d.focalPointDelta.dy * 0.004).clamp(0.18, 1.45);
                } else {
                  // Two fingers: pinch to zoom, drag to move across the campus.
                  _cam.distance = (_startDistance / d.scale).clamp(40.0, 3000.0);
                  final k = _cam.distance / (_size.height * 1.1);
                  final c0 = math.cos(_cam.yaw), s0 = math.sin(_cam.yaw);
                  final mx = -d.focalPointDelta.dx * k, my = -d.focalPointDelta.dy * k / math.max(0.3, math.sin(_cam.pitch));
                  _cam.target += Offset(mx * c0 + my * s0, -mx * s0 + my * c0);
                }
              });
            },
            child: CustomPaint(
              size: Size.infinite,
              painter: _ScenePainter(
                graph: widget.graph,
                cam: _cam,
                route: widget.route,
                walked: widget.walkedMeters,
                position: widget.position,
                destinationPoiId: widget.destinationPoiId,
                selectedPoiId: widget.selectedPoiId,
                colors: context.colors,
                tones: context.tones,
                dark: context.isDark,
                onShapes: (s) => _lastShapes = s,
              ),
            ),
          ),
        ),
        Positioned(
          right: 12,
          bottom: 12,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            _RoundButton(icon: Icons.explore_outlined, tooltip: 'Face north', onTap: () => setState(() => _cam.yaw = 0)),
            const SizedBox(height: 6),
            _RoundButton(icon: Icons.center_focus_strong_outlined, tooltip: 'Reset view', onTap: _resetView),
          ]),
        ),
        if (widget.graph.footprints.any((b) => b.heightSource == 'estimate'))
          Positioned(
            left: 12,
            bottom: 12,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: context.colors.surface.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(Radii.sm)),
                child: Text('Paler buildings: height not on the map yet (estimated)', style: context.text.labelSmall),
              ),
            ),
          ),
      ]);
    });
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: context.colors.surface,
        shape: const CircleBorder(),
        elevation: 2,
        child: IconButton(tooltip: tooltip, icon: Icon(icon), onPressed: onTap),
      );
}

class _Shape {
  final BuildingShape building;
  final double depth;
  final Path? roof;
  _Shape(this.building, this.depth, this.roof);
}

class _ScenePainter extends CustomPainter {
  _ScenePainter({
    required this.graph,
    required this.cam,
    required this.route,
    required this.walked,
    required this.position,
    required this.destinationPoiId,
    required this.selectedPoiId,
    required this.colors,
    required this.tones,
    required this.dark,
    required this.onShapes,
  }) : _yaw = cam.yaw,
       _pitch = cam.pitch,
       _dist = cam.distance,
       _target = cam.target;

  final CampusGraph graph;
  final Camera3D cam;
  final PlannedRoute? route;
  final double? walked;
  final Offset? position;
  final String? destinationPoiId, selectedPoiId;
  final ColorScheme colors;
  final Tones tones;
  final bool dark;
  final ValueChanged<List<_Shape>> onShapes;
  final double _yaw, _pitch, _dist;
  final Offset _target;

  static final _light = _norm(const [-0.45, -0.6, 0.66]);

  static List<double> _norm(List<double> v) {
    final l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
    return [v[0] / l, v[1] / l, v[2] / l];
  }

  Color _shade(Color base, double k) => Color.lerp(Colors.black, base, k.clamp(0.0, 1.0))!;

  @override
  void paint(Canvas canvas, Size size) {
    // Sky and ground.
    final horizon = cam.project(_target.dx + 0, _target.dy - 5000 * math.cos(_yaw), 0, size);
    final sky = dark ? const Color(0xFF101820) : const Color(0xFFDDE8F0);
    final ground = tones.mapGround;
    canvas.drawRect(Offset.zero & size, Paint()..color = ground);
    if (horizon != null && horizon.p.dy > 0) {
      canvas.drawRect(Rect.fromLTWH(0, 0, size.width, horizon.p.dy.clamp(0, size.height)), Paint()..color = sky);
    }

    // Paths on the ground.
    final pathPaint = Paint()
      ..color = tones.mapPath
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (final e in graph.edges) {
      final a = graph.nodes[e.fromId]!, b = graph.nodes[e.toId]!;
      if (!(a.outdoor || a.floor == 0) || !(b.outdoor || b.floor == 0)) continue;
      final pa = cam.project(a.x, a.y, 0, size), pb = cam.project(b.x, b.y, 0, size);
      if (pa == null || pb == null) continue;
      pathPaint.strokeWidth = (900 / ((pa.depth + pb.depth) / 2)).clamp(0.6, 5);
      canvas.drawLine(pa.p, pb.p, pathPaint);
    }

    // Route on the ground: walked part faded.
    final r = route;
    if (r != null && r.nodeIds.length > 1) {
      final pts = r.nodeIds.map((id) => graph.nodes[id]!.pos).toList();
      var acc = 0.0;
      for (var i = 1; i < pts.length; i++) {
        final seg = (pts[i] - pts[i - 1]).distance;
        final done = walked != null && acc + seg <= walked!;
        acc += seg;
        final pa = cam.project(pts[i - 1].dx, pts[i - 1].dy, 0.4, size), pb = cam.project(pts[i].dx, pts[i].dy, 0.4, size);
        if (pa == null || pb == null) continue;
        final w = (2600 / ((pa.depth + pb.depth) / 2)).clamp(2.5, 12.0);
        canvas.drawLine(pa.p, pb.p, Paint()
          ..color = Colors.white
          ..strokeWidth = w + 3
          ..strokeCap = StrokeCap.round);
        canvas.drawLine(pa.p, pb.p, Paint()
          ..color = done ? colors.outline : colors.primary
          ..strokeWidth = w
          ..strokeCap = StrokeCap.round);
      }
    }

    // Buildings, far to near (painter's algorithm), each with its walls far to near, then its roof.
    final highlight = <String>{
      for (final id in [destinationPoiId, selectedPoiId])
        if (id != null) ...[
          if (graph.footprintByPoi[id] != null) graph.footprintByPoi[id]!.id,
          if (graph.nodes[graph.poiById[id]?.nodeId] != null) ?graph.footprintAt(graph.nodes[graph.poiById[id]!.nodeId]!.pos)?.id,
        ],
    };
    final camPos = _cameraWorld();
    final order = <(BuildingShape, double)>[];
    for (final b in graph.footprints) {
      final c = b.center;
      final p = cam.project(c.dx, c.dy, 0, size);
      if (p == null) continue;
      if (p.p.dx < -size.width || p.p.dx > size.width * 2 || p.p.dy < -size.height || p.p.dy > size.height * 2) continue;
      order.add((b, (c - camPos).distance));
    }
    order.sort((a, b) => b.$2.compareTo(a.$2));

    final shapes = <_Shape>[];
    final labels = <(Offset, String, double)>[];
    for (final (b, d) in order) {
      final hi = highlight.contains(b.id);
      final estimated = b.heightSource == 'estimate';
      final base = hi
          ? colors.primary
          : (dark ? const Color(0xFF8A939C) : const Color(0xFFD9D4CC)).withValues(alpha: estimated ? 0.75 : 1);
      final ring = b.rings.first;
      // Walls
      final walls = <(double, Path, Color)>[];
      for (var i = 0; i < ring.length; i++) {
        final a = ring[i], c = ring[(i + 1) % ring.length];
        if ((a - c).distance < 0.2) continue;
        final p1 = cam.project(a.dx, a.dy, b.minHeight, size), p2 = cam.project(c.dx, c.dy, b.minHeight, size);
        final p3 = cam.project(c.dx, c.dy, b.height, size), p4 = cam.project(a.dx, a.dy, b.height, size);
        if (p1 == null || p2 == null || p3 == null || p4 == null) continue;
        // Light: wall normal (perpendicular to the edge, horizontal).
        final ex = c.dx - a.dx, ey = c.dy - a.dy;
        final len = math.sqrt(ex * ex + ey * ey);
        final nx = ey / len, ny = -ex / len;
        final lit = 0.55 + 0.45 * (nx * _light[0] + ny * _light[1]).abs();
        final mid = Offset((a.dx + c.dx) / 2, (a.dy + c.dy) / 2);
        walls.add(((mid - camPos).distance, Path()..addPolygon([p1.p, p2.p, p3.p, p4.p], true), _shade(base, lit * 0.92)));
      }
      walls.sort((x, y) => y.$1.compareTo(x.$1));
      for (final (_, path, color) in walls) {
        canvas.drawPath(path, Paint()..color = color);
        canvas.drawPath(path, Paint()
          ..color = Colors.black.withValues(alpha: 0.08)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.5);
      }
      // Roof
      final roofPts = <Offset>[];
      for (final p in ring) {
        final q = cam.project(p.dx, p.dy, b.height, size);
        if (q == null) break;
        roofPts.add(q.p);
      }
      Path? roof;
      if (roofPts.length == ring.length) {
        roof = Path()..addPolygon(roofPts, true);
        canvas.drawPath(roof, Paint()..color = _shade(base, 1.05));
        canvas.drawPath(roof, Paint()
          ..color = hi ? colors.primary : Colors.black.withValues(alpha: 0.15)
          ..style = PaintingStyle.stroke
          ..strokeWidth = hi ? 2 : 0.6);
      }
      shapes.add(_Shape(b, d, roof));
      if (b.name.isNotEmpty) {
        final top = cam.project(b.center.dx, b.center.dy, b.height + 2, size);
        if (top != null) labels.add((top.p, b.name, top.depth));
      }
    }
    onShapes(shapes);

    // You
    final pos = position;
    if (pos != null) {
      final p = cam.project(pos.dx, pos.dy, 0.6, size);
      if (p != null) {
        final rad = (1800 / p.depth).clamp(5.0, 12.0);
        canvas.drawCircle(p.p, rad * 2.2, Paint()..color = colors.primary.withValues(alpha: 0.18));
        canvas.drawCircle(p.p, rad + 3, Paint()..color = Colors.white);
        canvas.drawCircle(p.p, rad, Paint()..color = colors.primary);
      }
    }

    // Destination pin standing above its building.
    final destId = destinationPoiId;
    if (destId != null) {
      final poi = graph.poiById[destId];
      final fp = graph.footprintByPoi[destId] ?? (poi?.nodeId == null ? null : graph.footprintAt(graph.nodes[poi!.nodeId]?.pos ?? Offset.zero));
      final at = fp?.center ?? graph.nodes[poi?.nodeId]?.pos;
      if (at != null) {
        final h = (fp?.height ?? 0) + 8;
        final bottom = cam.project(at.dx, at.dy, h - 8, size), top = cam.project(at.dx, at.dy, h + 14, size);
        if (bottom != null && top != null) {
          canvas.drawLine(bottom.p, top.p, Paint()
            ..color = tones.danger
            ..strokeWidth = 3);
          canvas.drawCircle(top.p, 9, Paint()..color = tones.danger);
          canvas.drawCircle(top.p, 4, Paint()..color = Colors.white);
        }
      }
    }

    // Names: nearest first, skipping any that would overlap one already drawn.
    labels.sort((a, b) => a.$3.compareTo(b.$3));
    final taken = <Rect>[];
    for (final (p, name, depth) in labels.take(30)) {
      if (depth > 1500) continue;
      final tp = TextPainter(
        text: TextSpan(
          text: name,
          style: TextStyle(
            fontSize: (2600 / depth).clamp(9.0, 13.0),
            fontWeight: FontWeight.w600,
            color: dark ? Colors.white : const Color(0xFF1C2430),
            shadows: [Shadow(color: dark ? Colors.black : Colors.white, blurRadius: 4)],
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 2,
        ellipsis: '…',
      )..layout(maxWidth: 140);
      final rect = Rect.fromCenter(center: p, width: tp.width + 6, height: tp.height + 4);
      if (taken.any((t) => t.overlaps(rect)) || !(Offset.zero & size).contains(p)) continue;
      taken.add(rect);
      tp.paint(canvas, rect.topLeft + const Offset(3, 2));
    }
  }

  /// The camera's position on the ground plane, for sorting by distance.
  Offset _cameraWorld() {
    final back = _dist * math.cos(_pitch);
    // In rotated space the camera sits at (0, +back); rotate back to world.
    final c = math.cos(_yaw), s = math.sin(_yaw);
    return _target + Offset(back * s, back * c);
  }

  @override
  bool shouldRepaint(_ScenePainter old) =>
      old._yaw != _yaw ||
      old._pitch != _pitch ||
      old._dist != _dist ||
      old._target != _target ||
      old.route != route ||
      old.walked != walked ||
      old.position != position ||
      old.destinationPoiId != destinationPoiId ||
      old.selectedPoiId != selectedPoiId ||
      old.dark != dark;
}

/// Used by screens that only want to know whether 3D has anything to show.
bool has3D(CampusGraph g) => g.footprints.isNotEmpty;

/// The position to draw in 3D: the live fix if there is one, else the known point.
Offset? positionPoint(CampusGraph g, MyPosition? pos) => pos?.point ?? (pos == null ? null : g.nodes[pos.nodeId]?.pos);
