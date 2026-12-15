import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'campus_state.dart';
import 'graph.dart';
import 'poi_style.dart';

/// Pixels per metre at zoom 1.
const double kMapScale = 7.0;

class MapLayers {
  final bool heat;
  final bool labels;
  final bool reports;
  const MapLayers({this.heat = false, this.labels = true, this.reports = true});
  MapLayers copyWith({bool? heat, bool? labels, bool? reports}) =>
      MapLayers(heat: heat ?? this.heat, labels: labels ?? this.labels, reports: reports ?? this.reports);
}

/// Interactive 2D campus map for one floor: buildings, corridors, places, live reports, crowd tint,
/// the current route (animated as it's drawn), start/destination markers and a pulsing "you are here".
class CampusMapView extends StatefulWidget {
  const CampusMapView({
    super.key,
    required this.graph,
    required this.floor,
    required this.controller,
    this.route,
    this.activeStep,
    this.destinationPoiId,
    this.selectedPoiId,
    this.position,
    this.crowd = CrowdLevels.empty,
    this.reports = const [],
    this.layers = const MapLayers(),
    this.onTapPoi,
    this.onTapEmpty,
    this.onLongPressNode,
    this.reduceMotion = false,
    this.obscured = EdgeInsets.zero,
  });

  final CampusGraph graph;
  final int floor;
  final TransformationController controller;
  final PlannedRoute? route;
  final int? activeStep;
  final String? destinationPoiId;
  final String? selectedPoiId;
  final MyPosition? position;
  final CrowdLevels crowd;
  final List<LiveReport> reports;
  final MapLayers layers;
  final ValueChanged<Poi>? onTapPoi;
  final VoidCallback? onTapEmpty;
  final ValueChanged<NavNode>? onLongPressNode;
  final bool reduceMotion;

  /// Parts of the map covered by cards and panels on top of it. The map never shrinks smaller than the
  /// space left between them, and always settles back into it after a pinch or drag.
  final EdgeInsets obscured;

  @override
  State<CampusMapView> createState() => _CampusMapViewState();
}

class _CampusMapViewState extends State<CampusMapView> with TickerProviderStateMixin {
  late final AnimationController _draw = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));
  late final AnimationController _settle = AnimationController(vsync: this, duration: const Duration(milliseconds: 280));
  Animation<Matrix4>? _settleTo;
  double _zoom = 1;
  Size _viewport = Size.zero;
  bool _touching = false;
  Timer? _afterMove;

  Size get _content => widget.graph.bounds.size * kMapScale;

  /// The part of the screen where the map can be seen (not under a card).
  Rect get _visible {
    final o = widget.obscured;
    final r = Rect.fromLTRB(o.left, o.top, _viewport.width - o.right, _viewport.height - o.bottom);
    // Cards taller than the screen (landscape phones): fall back to the whole view.
    return r.width < 80 || r.height < 80 ? Offset.zero & _viewport : r;
  }

  /// The zoom at which the whole campus just fits in the visible part.
  double get _fitScale {
    final v = _visible, c = _content;
    if (c.isEmpty || v.isEmpty) return 0.3;
    return math.min(v.width / c.width, v.height / c.height);
  }

  double get _minScale => (_fitScale * 0.9).clamp(0.05, 1.0);

  /// Where the map should be: at least the smallest zoom, and filling the visible part (or centred in
  /// it when it's smaller), so it can't slide away under the cards.
  Matrix4 _clamped(Matrix4 m) {
    final v = _visible, c = _content;
    var s = m.getMaxScaleOnAxis();
    var tx = m.getTranslation().x, ty = m.getTranslation().y;
    if (s < _minScale) {
      // Keep the point under the middle of the visible part where it is while zooming back in.
      final cx = (v.center.dx - tx) / s, cy = (v.center.dy - ty) / s;
      s = _minScale;
      tx = v.center.dx - cx * s;
      ty = v.center.dy - cy * s;
    }
    double axis(double t, double size, double start, double end) {
      if (size <= end - start) return start + (end - start - size) / 2; // smaller: centre it
      // Bigger: a place at the edge of campus can still be brought to the middle, but the map
      // can't be pushed more than a third of the way out of view.
      final slack = (end - start) / 3;
      return t.clamp(end - size - slack, start + slack);
    }

    tx = axis(tx, c.width * s, v.left, v.right);
    ty = axis(ty, c.height * s, v.top, v.bottom);
    return Matrix4.identity()
      ..translateByDouble(tx, ty, 0, 1)
      ..scaleByDouble(s, s, 1, 1);
  }

  void _settleIntoView() {
    if (_viewport.isEmpty || !mounted) return;
    final now = widget.controller.value;
    final target = _clamped(now);
    final moved = (target.getTranslation() - now.getTranslation()).length > 1 || (target.getMaxScaleOnAxis() - now.getMaxScaleOnAxis()).abs() > 0.001;
    if (!moved) return;
    if (widget.reduceMotion) {
      widget.controller.value = target;
      return;
    }
    _settleTo = Matrix4Tween(begin: now, end: target).animate(CurvedAnimation(parent: _settle, curve: Curves.easeOutCubic));
    _settle.forward(from: 0);
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onTransform);
    _settle.addListener(() {
      if (_settleTo != null) widget.controller.value = _settleTo!.value;
    });
    if (widget.route != null) _animateRoute();
    if (!widget.reduceMotion) _pulse.repeat();
  }

  @override
  void didUpdateWidget(CampusMapView old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onTransform);
      widget.controller.addListener(_onTransform);
    }
    if (old.route?.signature() != widget.route?.signature()) _animateRoute();
    if (old.floor != widget.floor && widget.route != null && !widget.reduceMotion) _draw.forward(from: 0.4);
    if (old.obscured != widget.obscured) WidgetsBinding.instance.addPostFrameCallback((_) => _settleIntoView());
  }

  void _animateRoute() {
    if (widget.reduceMotion) {
      _draw.value = 1;
    } else {
      _draw.forward(from: 0);
    }
  }

  void _onTransform() {
    // Zoom buttons and the screen's own framing move the map too: once a move has finished, settle it.
    if (!_touching && !_settle.isAnimating) {
      _afterMove?.cancel();
      _afterMove = Timer(const Duration(milliseconds: 250), _settleIntoView);
    }
    final z = widget.controller.value.getMaxScaleOnAxis();
    // Rebuild only when crossing label thresholds, not on every frame of a pinch.
    if ((z > 1.5) != (_zoom > 1.5) || (z > 2.6) != (_zoom > 2.6)) setState(() => _zoom = z);
    _zoom = z;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTransform);
    _afterMove?.cancel();
    _settle.dispose();
    _draw.dispose();
    _pulse.dispose();
    super.dispose();
  }

  Offset _toCanvas(Offset m) => (m - widget.graph.bounds.topLeft) * kMapScale;

  void _handleTap(TapUpDetails d) {
    final g = widget.graph;
    final meters = d.localPosition / kMapScale + g.bounds.topLeft;
    Poi? best;
    var bestD = 6.0 * 6.0 / (_zoom.clamp(0.6, 4)); // tap radius shrinks as you zoom in
    for (final p in g.pois) {
      final n = p.nodeId == null ? null : g.nodes[p.nodeId];
      if (n == null || (!n.outdoor && n.floor != widget.floor && p.category != PoiCategory.block)) continue;
      final dist = (n.pos - meters).distanceSquared;
      if (dist < bestD) {
        bestD = dist;
        best = p;
      }
    }
    if (best != null) {
      widget.onTapPoi?.call(best);
    } else {
      widget.onTapEmpty?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.graph;
    final size = g.bounds.size * kMapScale;
    final tones = context.tones;
    return Container(
      color: tones.mapGround,
      child: LayoutBuilder(builder: (context, box) {
        final fresh = _viewport != box.biggest;
        _viewport = box.biggest;
        // Framing set by the screen (fit the route, focus a place) is also kept inside the visible part.
        if (fresh) WidgetsBinding.instance.addPostFrameCallback((_) => _settleIntoView());
        return InteractiveViewer(
        transformationController: widget.controller,
        constrained: false,
        minScale: _minScale,
        maxScale: 6,
        // Free while the fingers are down; it settles back into the visible part when they lift.
        boundaryMargin: const EdgeInsets.all(double.infinity),
        onInteractionStart: (_) {
          _touching = true;
          _afterMove?.cancel();
          _settle.stop();
        },
        onInteractionEnd: (_) {
          _touching = false;
          _settleIntoView();
        },
        child: GestureDetector(
          onTapUp: _handleTap,
          onLongPressStart: widget.onLongPressNode == null
              ? null
              : (d) {
                  final n = g.nearestNode(d.localPosition / kMapScale + g.bounds.topLeft, floor: widget.floor, placesOnly: true);
                  if (n != null) widget.onLongPressNode!(n);
                },
          child: AnimatedBuilder(
            animation: Listenable.merge([_draw, _pulse]),
            builder: (context, _) => CustomPaint(
              size: size,
              painter: _MapPainter(
                graph: g,
                floor: widget.floor,
                toCanvas: _toCanvas,
                route: widget.route,
                activeStep: widget.activeStep,
                drawT: Curves.easeInOutCubic.transform(_draw.value),
                pulseT: _pulse.value,
                destinationPoiId: widget.destinationPoiId,
                selectedPoiId: widget.selectedPoiId,
                position: widget.position,
                crowd: widget.crowd,
                reports: widget.reports,
                layers: widget.layers,
                zoom: _zoom,
                colors: context.colors,
                tones: tones,
                text: context.text,
              ),
            ),
          ),
        ),
      );
      }),
    );
  }
}

class _MapPainter extends CustomPainter {
  _MapPainter({
    required this.graph,
    required this.floor,
    required this.toCanvas,
    required this.route,
    required this.activeStep,
    required this.drawT,
    required this.pulseT,
    required this.destinationPoiId,
    required this.selectedPoiId,
    required this.position,
    required this.crowd,
    required this.reports,
    required this.layers,
    required this.zoom,
    required this.colors,
    required this.tones,
    required this.text,
  });

  final CampusGraph graph;
  final int floor;
  final Offset Function(Offset) toCanvas;
  final PlannedRoute? route;
  final int? activeStep;
  final double drawT, pulseT, zoom;
  final String? destinationPoiId, selectedPoiId;
  final MyPosition? position;
  final CrowdLevels crowd;
  final List<LiveReport> reports;
  final MapLayers layers;
  final ColorScheme colors;
  final Tones tones;
  final TextTheme text;

  Offset p(NavNode n) => toCanvas(n.pos);

  @override
  void paint(Canvas canvas, Size size) {
    final ink = 1 / zoom.clamp(0.5, 4); // keep strokes/labels readable at any zoom

    // ---- Outdoor paths ----------------------------------------------------------------------
    final pathPaint = Paint()
      ..color = tones.mapPath
      ..strokeWidth = 18 * math.max(0.6, ink)
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    for (final e in graph.edges) {
      final a = graph.nodes[e.fromId]!, b = graph.nodes[e.toId]!;
      if (!(a.outdoor || b.outdoor)) continue;
      canvas.drawLine(p(a), p(b), pathPaint..color = e.steep ? tones.warning.withValues(alpha: 0.45) : tones.mapPath);
    }

    // ---- Buildings ------------------------------------------------------------------------
    for (final b in graph.buildings.values) {
      final r = Rect.fromPoints(toCanvas(b.footprint.topLeft), toCanvas(b.footprint.bottomRight));
      final rr = RRect.fromRectAndRadius(r, const Radius.circular(14));
      final hasFloor = b.floors.contains(floor);
      canvas.drawRRect(rr.shift(const Offset(0, 3)), Paint()..color = Colors.black.withValues(alpha: 0.06));
      canvas.drawRRect(rr, Paint()..color = hasFloor ? tones.mapBuilding : tones.mapBuilding.withValues(alpha: 0.45));
      final heat = crowd.buildings[b.name];
      if (layers.heat && heat != null && heat > 0) {
        final c = Color.lerp(tones.success, tones.danger, heat)!;
        canvas.drawRRect(rr, Paint()..color = c.withValues(alpha: 0.12 + 0.3 * heat));
      }
      canvas.drawRRect(rr, Paint()
        ..color = colors.outline.withValues(alpha: hasFloor ? 0.9 : 0.4)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5);
      // Building name sits on the outline so it never hides rooms.
      _label(canvas, b.code != null ? '${b.name} · ${b.code}' : b.name, Offset(r.left + 10, r.top - 2),
          text.labelMedium!.copyWith(fontWeight: FontWeight.w700, color: colors.onSurface.withValues(alpha: hasFloor ? 0.85 : 0.4)),
          scale: ink, anchorBottom: true, background: tones.mapGround);
      if (!hasFloor) {
        _label(canvas, 'No ${floorName(floor).toLowerCase()}', r.center,
            text.labelSmall!.copyWith(color: colors.onSurfaceVariant), scale: ink, center: true);
      }
    }

    // ---- Corridors on this floor ----------------------------------------------------------------
    final corridor = Paint()
      ..color = colors.outlineVariant
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    for (final e in graph.edges) {
      final a = graph.nodes[e.fromId]!, b = graph.nodes[e.toId]!;
      if (a.outdoor || b.outdoor || e.vertical || a.floor != floor || b.floor != floor) continue;
      canvas.drawLine(p(a), p(b), corridor);
    }
    // Elevators & stairs.
    for (final n in graph.nodes.values) {
      if (n.floor != floor || n.outdoor) continue;
      if (n.kind == NodeKind.elevator || n.kind == NodeKind.stairs) {
        final broken = layers.reports && reports.any((r) => r.kind == 'elevatorBroken' && r.targetId == n.id);
        _glyph(canvas, p(n), n.kind == NodeKind.elevator ? Icons.elevator_outlined : Icons.stairs_outlined,
            broken ? tones.danger : colors.onSurfaceVariant, 9 * math.max(0.7, ink), fill: colors.surface);
        if (n.maintenanceNote != null) _dot(canvas, p(n) + Offset(8 * ink, -8 * ink), tones.warning, 3.5 * ink);
      }
    }

    // ---- Blocked paths -------------------------------------------------------------------------
    if (layers.reports) {
      for (final r in reports.where((r) => r.kind == 'pathBlocked' && r.targetId.contains('|'))) {
        final ids = r.targetId.split('|');
        final a = graph.nodes[ids[0]], b = graph.nodes[ids[1]];
        if (a == null || b == null || (a.floor != floor && !a.outdoor)) continue;
        final mid = (p(a) + p(b)) / 2;
        canvas.drawLine(p(a), p(b), Paint()
          ..color = tones.danger.withValues(alpha: r.affectsRouting ? 0.8 : 0.4)
          ..strokeWidth = 5
          ..strokeCap = StrokeCap.round);
        _glyph(canvas, mid, Icons.block, tones.danger, 9 * math.max(0.7, ink), fill: colors.surface);
      }
    }

    // ---- Places ------------------------------------------------------------------------------
    for (final poi in graph.pois) {
      if (poi.category == PoiCategory.block) continue;
      final n = poi.nodeId == null ? null : graph.nodes[poi.nodeId];
      if (n == null || (!n.outdoor && n.floor != floor)) continue;
      final style = PoiStyle.of(poi.category);
      final selected = poi.id == selectedPoiId || poi.id == destinationPoiId;
      final heat = layers.heat ? crowd.places[poi.id] : null;
      if (heat != null && heat > 0) {
        canvas.drawCircle(p(n), (14 + 18 * heat) * math.max(0.7, ink),
            Paint()..color = Color.lerp(tones.success, tones.danger, heat)!.withValues(alpha: 0.25));
      }
      _glyph(canvas, p(n), style.icon, selected ? Colors.white : style.color, (selected ? 11 : 8.5) * math.max(0.65, ink),
          fill: selected ? colors.primary : colors.surface, border: selected ? colors.primary : style.color.withValues(alpha: 0.6));
      final showLabel = layers.labels && (zoom > 1.5 || selected || n.outdoor || poi.category == PoiCategory.auditorium);
      if (showLabel) {
        final name = poi.roomNumber != null && zoom < 2.6 ? poi.roomNumber! : poi.name;
        _label(canvas, name, p(n) + Offset(0, 13 * math.max(0.65, ink)),
            text.labelSmall!.copyWith(color: colors.onSurface, fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
            scale: ink, center: true, background: colors.surface.withValues(alpha: 0.85));
      }
    }

    // ---- Route -------------------------------------------------------------------------------
    final r = route;
    if (r != null && r.edges.isNotEmpty) _paintRoute(canvas, r, ink);

    // ---- You are here ------------------------------------------------------------------------------
    final pos = position;
    final me = pos == null ? null : graph.nodes[pos.nodeId];
    if (me != null && (me.floor == floor || me.outdoor)) {
      final c = p(me);
      final acc = pos!.accuracyMeters * kMapScale;
      canvas.drawCircle(c, acc, Paint()..color = tones.info.withValues(alpha: 0.10));
      canvas.drawCircle(c, acc, Paint()
        ..color = tones.info.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1);
      final pulseR = (9 + 16 * pulseT) * math.max(0.7, ink);
      canvas.drawCircle(c, pulseR, Paint()..color = tones.info.withValues(alpha: 0.35 * (1 - pulseT)));
      canvas.drawCircle(c, 9 * math.max(0.7, ink), Paint()..color = Colors.white);
      canvas.drawCircle(c, 6.5 * math.max(0.7, ink), Paint()..color = pos.stale ? tones.muted : tones.info);
    }
  }

  void _paintRoute(Canvas canvas, PlannedRoute r, double ink) {
    // Total drawn length grows with drawT so the route "draws itself" from the start.
    final total = r.edges.length;
    final visible = total * drawT;
    final stepStart = activeStep == null ? 0 : r.steps[activeStep!.clamp(0, r.steps.length - 1)].startIndex;
    final casing = Paint()
      ..color = colors.surface
      ..strokeWidth = 11 * math.max(0.6, ink)
      ..strokeCap = StrokeCap.round;
    final line = Paint()
      ..strokeWidth = 6 * math.max(0.6, ink)
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < total; i++) {
      if (i > visible) break;
      final e = r.edges[i];
      final a = graph.nodes[e.fromId]!, b = graph.nodes[e.toId]!;
      if (e.vertical) continue;
      final onFloor = (a.floor == floor || a.outdoor) && (b.floor == floor || b.outdoor);
      final frac = (visible - i).clamp(0.0, 1.0);
      final end = Offset.lerp(p(a), p(b), frac)!;
      final done = i < stepStart;
      if (onFloor) {
        canvas.drawLine(p(a), end, casing);
        canvas.drawLine(p(a), end, line..color = done ? colors.primary.withValues(alpha: 0.35) : colors.primary);
      } else {
        _dashed(canvas, p(a), end, colors.primary.withValues(alpha: 0.3), 4 * math.max(0.6, ink));
      }
    }
    // Floor-change markers where the route leaves/arrives on this floor.
    for (final e in r.edges.where((e) => e.vertical)) {
      final a = graph.nodes[e.fromId]!, b = graph.nodes[e.toId]!;
      if (a.floor == floor || b.floor == floor) {
        final other = a.floor == floor ? b.floor : a.floor;
        final at = a.floor == floor ? p(a) : p(b);
        _pill(canvas, at + Offset(0, -20 * math.max(0.7, ink)),
            '${e.type == EdgeType.elevator ? 'Lift' : 'Stairs'} → ${floorShort(other)}', colors.secondary, colors.onSecondary, ink);
      }
    }
    final start = graph.nodes[r.nodeIds.first]!;
    if (start.floor == floor || start.outdoor) {
      canvas.drawCircle(p(start), 9 * math.max(0.7, ink), Paint()..color = colors.surface);
      canvas.drawCircle(p(start), 6 * math.max(0.7, ink), Paint()..color = colors.primary);
    }
    final dest = graph.nodes[r.nodeIds.last]!;
    if ((dest.floor == floor || dest.outdoor) && drawT > 0.95) _pin(canvas, p(dest), tones.accent, ink);
  }

  void _pin(Canvas canvas, Offset at, Color color, double ink) {
    final s = math.max(0.75, ink);
    final path = Path()
      ..moveTo(at.dx, at.dy)
      ..cubicTo(at.dx - 12 * s, at.dy - 16 * s, at.dx - 12 * s, at.dy - 32 * s, at.dx, at.dy - 32 * s)
      ..cubicTo(at.dx + 12 * s, at.dy - 32 * s, at.dx + 12 * s, at.dy - 16 * s, at.dx, at.dy);
    canvas.drawShadow(path, Colors.black, 3, false);
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawCircle(at - Offset(0, 22 * s), 4.5 * s, Paint()..color = Colors.white);
  }

  void _dashed(Canvas c, Offset a, Offset b, Color color, double w) {
    final d = (b - a).distance;
    if (d == 0) return;
    final dir = (b - a) / d;
    final paint = Paint()
      ..color = color
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round;
    for (double t = 0; t < d; t += 12) {
      c.drawLine(a + dir * t, a + dir * math.min(t + 5, d), paint);
    }
  }

  void _dot(Canvas c, Offset at, Color color, double r) => c.drawCircle(at, r, Paint()..color = color);

  void _glyph(Canvas canvas, Offset at, IconData icon, Color color, double radius, {required Color fill, Color? border}) {
    canvas.drawCircle(at, radius + 1.5, Paint()..color = Colors.black.withValues(alpha: 0.08));
    canvas.drawCircle(at, radius, Paint()..color = fill);
    canvas.drawCircle(at, radius, Paint()
      ..color = border ?? color.withValues(alpha: 0.5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2);
    final tp = TextPainter(
      text: TextSpan(
          text: String.fromCharCode(icon.codePoint),
          style: TextStyle(fontSize: radius * 1.25, fontFamily: icon.fontFamily, package: icon.fontPackage, color: color)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, at - Offset(tp.width / 2, tp.height / 2));
  }

  void _pill(Canvas canvas, Offset center, String s, Color bg, Color fg, double ink) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: text.labelSmall!.copyWith(color: fg, fontWeight: FontWeight.w700)),
      textDirection: TextDirection.ltr,
    )..layout();
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(math.max(0.7, ink));
    final r = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: tp.width + 14, height: tp.height + 6), const Radius.circular(20));
    canvas.drawRRect(r, Paint()..color = bg);
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
    canvas.restore();
  }

  void _label(Canvas canvas, String s, Offset at, TextStyle style,
      {double scale = 1, bool center = false, bool anchorBottom = false, Color? background}) {
    final tp = TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.ltr, maxLines: 1, ellipsis: '…')
      ..layout(maxWidth: 220);
    canvas.save();
    canvas.translate(at.dx, at.dy);
    canvas.scale(math.max(0.6, scale));
    var o = Offset(center ? -tp.width / 2 : 0, anchorBottom ? -tp.height : (center ? 0 : -tp.height / 2));
    if (background != null) {
      canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(o.dx - 4, o.dy - 1, tp.width + 8, tp.height + 2), const Radius.circular(6)),
          Paint()..color = background);
    }
    tp.paint(canvas, o);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MapPainter old) => true;
}

// =============================================================================================
// 3D stacked-floor view
// =============================================================================================

/// "Cutaway" view of one building (or the whole campus): every floor drawn as a tilted slab stacked
/// above the last, with the route threading through the floors. Tap a slab to open that floor in 2D.
class FloorStackView extends StatelessWidget {
  const FloorStackView({super.key, required this.graph, required this.floor, this.route, this.position, this.onPickFloor, this.building});

  final CampusGraph graph;
  final int floor;
  final PlannedRoute? route;
  final MyPosition? position;
  final ValueChanged<int>? onPickFloor;
  final String? building;

  @override
  Widget build(BuildContext context) {
    final floors = graph.allFloors.reversed.toList();
    return LayoutBuilder(builder: (context, c) {
      final painter = _StackPainter(graph, floors, floor, route, position, building, context.colors, context.tones, context.text);
      return GestureDetector(
        onTapUp: (d) {
          final f = painter.floorAt(d.localPosition, c.biggest);
          if (f != null) onPickFloor?.call(f);
        },
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: MediaQuery.of(context).disableAnimations ? Duration.zero : const Duration(milliseconds: 700),
          curve: Curves.easeOutCubic,
          builder: (_, t, _) => CustomPaint(size: c.biggest, painter: painter..t = t),
        ),
      );
    });
  }
}

class _StackPainter extends CustomPainter {
  _StackPainter(this.graph, this.floors, this.current, this.route, this.position, this.building, this.colors, this.tones, this.text);

  final CampusGraph graph;
  final List<int> floors; // top first
  final int current;
  final PlannedRoute? route;
  final MyPosition? position;
  final String? building;
  final ColorScheme colors;
  final Tones tones;
  final TextTheme text;
  double t = 1;

  Rect get _area {
    if (building != null && graph.buildings[building] != null) return graph.buildings[building]!.footprint.inflate(8);
    return graph.bounds;
  }

  double _slabH(Size s) => (s.height - 40) / (floors.length + 1.2);

  Offset project(Offset m, int floorIndexFromBottom, Size s) {
    final a = _area;
    final w = s.width * 0.78;
    final scale = w / a.width;
    final u = (m.dx - a.left) * scale, v = (m.dy - a.top) * scale;
    // Simple oblique projection: depth compresses and skews right.
    const skew = 0.45, squash = 0.32;
    final slab = _slabH(s);
    final baseY = s.height - 30 - floorIndexFromBottom * slab * t;
    return Offset(s.width * 0.08 + u + v * skew * 0.5, baseY - (a.height * scale - v) * squash);
  }

  int? floorAt(Offset at, Size s) {
    final sorted = [...floors]..sort();
    for (var i = sorted.length - 1; i >= 0; i--) {
      final top = project(_area.topLeft, i, s).dy;
      final bottom = project(_area.bottomLeft, i, s).dy;
      if (at.dy >= top - 6 && at.dy <= bottom + 6) return sorted[i];
    }
    return null;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final sorted = [...floors]..sort();
    final a = _area;
    for (var i = 0; i < sorted.length; i++) {
      final f = sorted[i];
      final isCurrent = f == current;
      final corners = [a.topLeft, a.topRight, a.bottomRight, a.bottomLeft].map((c) => project(c, i, size)).toList();
      final slab = Path()..addPolygon(corners, true);
      canvas.drawPath(slab.shift(const Offset(0, 4)), Paint()..color = Colors.black.withValues(alpha: 0.07));
      canvas.drawPath(slab, Paint()..color = (isCurrent ? colors.primary.withValues(alpha: 0.10) : tones.mapGround).withValues(alpha: 0.92));
      canvas.drawPath(slab, Paint()
        ..color = isCurrent ? colors.primary : colors.outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = isCurrent ? 2 : 1);
      // Buildings that have this floor.
      for (final b in graph.buildings.values) {
        if (!b.floors.contains(f)) continue;
        if (building != null && b.name != building) continue;
        final r = b.footprint;
        final poly = [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft].map((c) => project(c, i, size)).toList();
        canvas.drawPath(Path()..addPolygon(poly, true), Paint()..color = tones.mapBuilding);
        canvas.drawPath(Path()..addPolygon(poly, true), Paint()
          ..color = colors.outline
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8);
      }
      final tp = TextPainter(
        text: TextSpan(
            text: floorName(f),
            style: text.labelMedium!.copyWith(color: isCurrent ? colors.primary : colors.onSurfaceVariant, fontWeight: FontWeight.w700)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, corners[3] + const Offset(-4, 4) - Offset(tp.width, 0) + const Offset(0, -18));
    }
    // Route through the floors.
    final r = route;
    if (r != null) {
      final idx = {for (var i = 0; i < sorted.length; i++) sorted[i]: i};
      final path = Path();
      var first = true;
      for (final id in r.nodeIds) {
        final n = graph.nodes[id]!;
        if (building != null && n.building != building && !n.outdoor) continue;
        final pt = project(n.pos, idx[n.floor] ?? 0, size);
        if (first) {
          path.moveTo(pt.dx, pt.dy);
          first = false;
        } else {
          path.lineTo(pt.dx, pt.dy);
        }
      }
      canvas.drawPath(path, Paint()
        ..color = colors.surface
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7
        ..strokeJoin = StrokeJoin.round);
      canvas.drawPath(path, Paint()
        ..color = colors.primary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeJoin = StrokeJoin.round);
      final dest = graph.nodes[r.nodeIds.last]!;
      canvas.drawCircle(project(dest.pos, idx[dest.floor] ?? 0, size), 7, Paint()..color = tones.accent);
    }
    final me = position == null ? null : graph.nodes[position!.nodeId];
    if (me != null) {
      final i = sorted.indexOf(me.floor);
      canvas.drawCircle(project(me.pos, i < 0 ? 0 : i, size), 7, Paint()..color = Colors.white);
      canvas.drawCircle(project(me.pos, i < 0 ? 0 : i, size), 5, Paint()..color = tones.info);
    }
  }

  @override
  bool shouldRepaint(_StackPainter old) => true;
}
