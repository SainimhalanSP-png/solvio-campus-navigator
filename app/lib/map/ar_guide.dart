import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import 'ar_align.dart';
import 'ar_core.dart';
import 'campus_state.dart';
import 'graph.dart';

/// Camera navigation with Google ARCore: the route drawn on the real floor, pinned in place as you walk.
///
/// How it stays accurate:
///  1. ARCore tracks the phone's own movement (camera + motion sensors) to within centimetres.
///  2. A QR sign links that movement to the campus map: ARCore finds the sign on the wall (where it is and
///     which way it faces), and the server says where that sign is on the map and which way it faces.
///  3. Every further sign corrects the small drift that builds up over long walks.
/// Without a sign's facing, two signs (or a few steps along the corridor) give the direction instead.
class ArCoreGuide extends ConsumerStatefulWidget {
  const ArCoreGuide({super.key, required this.route, required this.destination, required this.step, required this.onStep, required this.onExit});

  final PlannedRoute route;
  final Poi destination;
  final int step;
  final ValueChanged<int> onStep;
  final ValueChanged<int> onExit;

  @override
  ConsumerState<ArCoreGuide> createState() => _ArCoreGuideState();
}

class _ArCoreGuideState extends ConsumerState<ArCoreGuide> with SingleTickerProviderStateMixin {
  late final AnimationController _flow = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));
  StreamSubscription<ArEvent>? _sub;
  ArFrame? _frame;
  ArAlignment? _align;
  double? _floorY;
  late int _step = widget.step;
  String? _error;
  String? _lockedOn; // label of the last sign
  String _quality = '';
  bool _resolving = false;
  final _signs = <String, Json>{}; // raw code -> server answer
  final _anchors = <String, (Offset map, Offset ar)>{}; // sign code -> positions, on the current floor
  ({Offset map, Offset ar, int floor})? _walkStart;
  double _along = 0;
  double _off = 0;

  @override
  void initState() {
    super.initState();
    _sub = ArCore.events.listen(_onEvent);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _flow.stop();
    } else if (!_flow.isAnimating) {
      _flow.repeat();
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _flow.dispose();
    super.dispose();
  }

  CampusGraph? get _g => ref.read(campusProvider).valueOrNull;

  void _onEvent(ArEvent e) {
    if (!mounted) return;
    switch (e) {
      case ArFrame f:
        _onFrame(f);
      case ArQr q:
        _onQr(q);
      case ArError(:final message):
        setState(() => _error = message);
    }
  }

  void _onFrame(ArFrame f) {
    // Floor height: ARCore's detected floor when it has one, else a typical phone-in-hand height. Smoothed.
    final target = f.floorY ?? (f.pos[1] - 1.35);
    _floorY = _floorY == null ? target : _floorY! + (target - _floorY!) * (f.floorY != null ? 0.3 : 0.05);

    final g = _g;
    final walk = _walkStart;
    if (walk != null && g != null && f.tracking) {
      final now = Offset(f.pos[0], f.pos[2]);
      if ((now - walk.ar).distance >= 3) {
        final dir = _routeDirectionFrom(g, walk.map, walk.floor);
        if (dir != null) {
          _align = ArAlignment.fromWalk(startMap: walk.map, startAr: walk.ar, nowAr: now, routeDirMap: dir, floor: walk.floor);
          _quality = 'from your walk';
          _walkStart = null;
          _announce('Direction locked. Follow the arrows.');
        }
      }
    }

    final a = _align;
    if (a != null && g != null && f.tracking) {
      final me = a.toMap(f.pos[0], f.pos[2]);
      final line = <Offset>[];
      final idx = <int>[];
      for (var i = 0; i < widget.route.nodeIds.length; i++) {
        final n = g.nodes[widget.route.nodeIds[i]]!;
        line.add(n.pos);
        idx.add(i);
      }
      // Only judge progress on segments of the floor we're aligned to.
      var best = (along: 0.0, off: double.infinity, segment: 0);
      var walked = 0.0;
      for (var i = 0; i + 1 < line.length; i++) {
        final na = g.nodes[widget.route.nodeIds[i]]!, nb = g.nodes[widget.route.nodeIds[i + 1]]!;
        final seg = (line[i + 1] - line[i]).distance;
        if (na.floor == a.floor && nb.floor == a.floor) {
          final p = projectOnPolyline([line[i], line[i + 1]], me);
          if (p.off < best.off) best = (along: walked + p.along, off: p.off, segment: i);
        }
        walked += seg;
      }
      _along = best.along;
      _off = best.off;
      final steps = widget.route.steps;
      final s = steps.lastIndexWhere((x) => x.startIndex <= best.segment);
      if (s >= 0 && s != _step && best.off < 6) {
        _step = s;
        widget.onStep(s);
        if (ref.read(settingsProvider).haptics) HapticFeedback.selectionClick();
        _announce(steps[s].text);
      }
    }
    setState(() => _frame = f);
  }

  /// Unit direction of the route on the map, starting at the point nearest [from] on [floor].
  Offset? _routeDirectionFrom(CampusGraph g, Offset from, int floor) {
    final ids = widget.route.nodeIds;
    for (var i = 0; i + 1 < ids.length; i++) {
      final a = g.nodes[ids[i]]!, b = g.nodes[ids[i + 1]]!;
      if (a.floor != floor || b.floor != floor) continue;
      final p = projectOnPolyline([a.pos, b.pos], from);
      if (p.off < 8) {
        final d = b.pos - a.pos;
        if (d.distance > 0.5) return d / d.distance;
      }
    }
    return null;
  }

  Future<void> _onQr(ArQr q) async {
    if (_resolving) return;
    _resolving = true;
    try {
      var sign = _signs[q.raw];
      if (sign == null) {
        sign = await ref.read(positionProvider.notifier).scan(q.raw);
        _signs[q.raw] = sign;
      }
      if (!mounted) return;
      final map = Offset((sign['x'] as num).toDouble(), (sign['y'] as num).toDouble());
      final floor = (sign['floor'] as num?)?.toInt() ?? 0;
      final facing = (sign['facing'] as num?)?.toDouble();
      final ar = Offset(q.position[0], q.position[2]);
      if (_align != null && _align!.floor != floor) _anchors.clear();
      _anchors[q.raw] = (map, ar);

      ArAlignment? next;
      if (facing != null) {
        next = ArAlignment.fromSign(signMap: map, facingBearingDeg: facing, signAr: ar, normalAr: q.normal, floor: floor);
        _quality = switch (q.quality) { 'edge' => 'sign measured on the wall', 'surface' => 'sign measured on the wall', _ => 'estimated: face the sign squarely' };
      }
      // Two or more signs on this floor fit even better, and need no facing at all.
      final fit = ArAlignment.fromPoints(_anchors.values.toList(), floor);
      // A guessed facing ("camera": the phone assumed it was square to the sign) is weaker than two signs.
      if (fit != null && (next == null || _anchors.length >= 3 || q.quality == 'camera')) {
        next = fit;
        _quality = '${_anchors.length} signs';
      }
      if (next == null && _align != null && _align!.floor == floor) {
        next = ArAlignment.at(_align!.yaw, map, ar, floor); // keep the heading, correct the position
        _quality = 'position corrected';
      }
      setState(() {
        _lockedOn = sign!.s('label');
        if (next != null) {
          _align = next;
          _walkStart = null;
        } else {
          _walkStart = (map: map, ar: Offset(q.position[0], q.position[2]), floor: floor);
        }
      });
      if (ref.read(settingsProvider).haptics) HapticFeedback.mediumImpact();
      _announce(next != null ? 'Locked on at ${sign.s('label')}.' : 'Found ${sign.s('label')}. Walk a few steps along the route to set the direction.');
    } catch (_) {
      // Not one of this campus's signs, or offline: ignore.
    } finally {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      _resolving = false;
    }
  }

  void _announce(String text) {
    if (!mounted) return;
    SemanticsService.sendAnnouncement(View.of(context), text, TextDirection.ltr);
  }

  @override
  Widget build(BuildContext context) {
    final g = ref.watch(campusProvider).valueOrNull;
    final f = _frame;
    final steps = widget.route.steps;
    final s = steps[_step.clamp(0, steps.length - 1)];
    final total = widget.route.meters;
    final left = _align == null ? null : math.max(0.0, total - _along);

    String status;
    if (_error != null) {
      status = _error!;
    } else if (f == null) {
      status = 'Starting the camera…';
    } else if (f.problem != null) {
      status = f.problem!;
    } else if (_align == null && _walkStart != null) {
      status = 'Found ${_lockedOn ?? 'the sign'}. Now walk a few steps along the corridor the route takes.';
    } else if (_align == null) {
      status = 'Point the camera at a Solvio QR sign (near entrances, stairs and lifts) to lock on.';
    } else if (_off > 6) {
      status = "You're about ${_off.round()} m off the route. Head back, or scan the nearest QR sign.";
    } else {
      status = 'Locked on at ${_lockedOn ?? 'a sign'} · $_quality';
    }

    return Stack(fit: StackFit.expand, children: [
      const ArCoreCameraView(),
      if (g != null && f != null && f.tracking && _align != null && _floorY != null)
        IgnorePointer(
          child: ExcludeSemantics(
            child: AnimatedBuilder(
              animation: _flow,
              builder: (context, _) => CustomPaint(
                painter: _RoutePainter(
                  graph: g,
                  route: widget.route,
                  destination: widget.destination,
                  align: _align!,
                  frame: f,
                  floorY: _floorY!,
                  along: _along,
                  t: _flow.value,
                  color: context.colors.secondary,
                ),
              ),
            ),
          ),
        ),
      SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(Space.md),
            child: Semantics(
              liveRegion: true,
              label: '${s.text}.${left == null ? '' : ' ${Fmt.meters(left)} to ${widget.destination.name}.'} $status',
              child: ExcludeSemantics(
                child: Container(
                  padding: const EdgeInsets.all(Space.md),
                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.62), borderRadius: BorderRadius.circular(Radii.lg)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(s.text, style: context.text.titleMedium?.copyWith(color: Colors.white)),
                    if (left != null) ...[
                      const SizedBox(height: 2),
                      Text('${Fmt.meters(left)} to ${widget.destination.name}', style: context.text.bodySmall?.copyWith(color: Colors.white70)),
                    ],
                    const SizedBox(height: Space.sm),
                    Row(children: [
                      Icon(_align != null && (f?.tracking ?? false) ? Icons.gps_fixed : Icons.qr_code_scanner, color: Colors.white, size: 18),
                      const SizedBox(width: 6),
                      Expanded(child: Text(status, style: context.text.bodySmall?.copyWith(color: Colors.white))),
                    ]),
                  ]),
                ),
              ),
            ),
          ),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.all(Space.md),
            child: Row(children: [
              IconButton.filledTonal(
                tooltip: 'Back to the map',
                iconSize: 28,
                onPressed: () => widget.onExit(_step),
                icon: const Icon(Icons.map_outlined),
              ),
              const SizedBox(width: Space.sm),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                  onPressed: _step >= steps.length - 1
                      ? () => widget.onExit(_step)
                      : () {
                          setState(() => _step++);
                          widget.onStep(_step);
                          _announce(steps[_step].text);
                        },
                  icon: Icon(_step >= steps.length - 1 ? Icons.flag : Icons.arrow_forward),
                  label: Text(_step >= steps.length - 1 ? 'Done' : 'Next step'),
                ),
              ),
            ]),
          ),
        ]),
      ),
    ]);
  }
}

/// The route on the floor: a translucent path, moving chevrons, a marker where you change floor, and the
/// destination pin. Everything is placed in ARCore's world, so it stays fixed as the phone moves.
class _RoutePainter extends CustomPainter {
  _RoutePainter({
    required this.graph,
    required this.route,
    required this.destination,
    required this.align,
    required this.frame,
    required this.floorY,
    required this.along,
    required this.t,
    required this.color,
  });

  final CampusGraph graph;
  final PlannedRoute route;
  final Poi destination;
  final ArAlignment align;
  final ArFrame frame;
  final double floorY, along, t;
  final Color color;

  Offset? _screen(Offset map, double height, Size size) {
    final ar = align.toAr(map);
    return projectAr(frame.view, frame.proj, ar.dx, floorY + height, ar.dy, size.width, size.height);
  }

  @override
  void paint(Canvas canvas, Size size) {
    // The route on this floor as a polyline with cumulative distances, stopping where the floor changes.
    final pts = <Offset>[];
    final cum = <double>[];
    var walked = 0.0;
    Offset? floorChange;
    var up = true;
    for (var i = 0; i < route.nodeIds.length; i++) {
      final n = graph.nodes[route.nodeIds[i]]!;
      if (i > 0) walked += (n.pos - graph.nodes[route.nodeIds[i - 1]]!.pos).distance;
      if (n.floor != align.floor) {
        if (walked >= along && pts.isNotEmpty && floorChange == null) {
          floorChange = pts.last;
          up = n.floor > align.floor;
          break;
        }
        pts.clear();
        cum.clear();
        continue;
      }
      pts.add(n.pos);
      cum.add(walked);
    }
    if (pts.length < 2) return;

    Offset at(double d) {
      for (var i = 0; i + 1 < pts.length; i++) {
        if (d <= cum[i + 1] || i + 2 == pts.length) {
          final span = cum[i + 1] - cum[i];
          final k = span <= 0 ? 0.0 : ((d - cum[i]) / span).clamp(0.0, 1.0);
          return Offset.lerp(pts[i], pts[i + 1], k)!;
        }
      }
      return pts.last;
    }

    Offset dirAt(double d) {
      final a = at(d - 0.2), b = at(d + 0.2);
      final v = b - a;
      return v.distance < 1e-3 ? const Offset(0, -1) : v / v.distance;
    }

    final start = math.max(cum.first, along - 1);
    final end = math.min(cum.last, along + 30);
    if (end <= start) return;

    // Path ribbon, 70 cm wide, built from short quads so it bends with the corridor.
    final ribbon = Paint()..color = color.withValues(alpha: 0.28);
    const stepM = 0.5;
    for (var d = start; d < end; d += stepM) {
      final d2 = math.min(end, d + stepM);
      final p1 = at(d), p2 = at(d2);
      final n1 = dirAt(d), n2 = dirAt(d2);
      final s1 = Offset(-n1.dy, n1.dx) * 0.35, s2 = Offset(-n2.dy, n2.dx) * 0.35;
      final q = [_screen(p1 + s1, 0.01, size), _screen(p2 + s2, 0.01, size), _screen(p2 - s2, 0.01, size), _screen(p1 - s1, 0.01, size)];
      if (q.any((e) => e == null)) continue;
      canvas.drawPath(Path()..addPolygon(q.cast<Offset>(), true), ribbon);
    }

    // Chevrons every 1.5 m, flowing forward.
    final fill = Paint()..color = color;
    final edge = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (var d = start + (t * 1.5); d < end; d += 1.5) {
      final p = at(d), n = dirAt(d), side = Offset(-n.dy, n.dx);
      final tip = _screen(p + n * 0.25, 0.02, size);
      final l = _screen(p - n * 0.15 + side * 0.28, 0.02, size);
      final r = _screen(p - n * 0.15 - side * 0.28, 0.02, size);
      final m = _screen(p, 0.02, size);
      if (tip == null || l == null || r == null || m == null) continue;
      final fade = (1 - (d - along) / 30).clamp(0.25, 1.0);
      final path = Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(l.dx, l.dy)
        ..lineTo(m.dx, m.dy)
        ..lineTo(r.dx, r.dy)
        ..close();
      canvas.drawPath(path, fill..color = color.withValues(alpha: fade));
      canvas.drawPath(path, edge..color = Colors.white.withValues(alpha: 0.85 * fade));
    }

    // Floor change: a floating up/down marker where you take the stairs or lift.
    if (floorChange != null) _marker(canvas, size, floorChange, up ? Icons.arrow_upward : Icons.arrow_downward, up ? 'Up' : 'Down');

    // Destination pin, if it's on this floor.
    final dn = destination.nodeId == null ? null : graph.nodes[destination.nodeId];
    if (dn != null && dn.floor == align.floor) _marker(canvas, size, dn.pos, Icons.place, destination.name);
  }

  void _marker(Canvas canvas, Size size, Offset map, IconData icon, String label) {
    final base = _screen(map, 0, size);
    final top = _screen(map, 1.6, size);
    if (base == null || top == null) return;
    canvas.drawLine(base, top, Paint()
      ..color = color
      ..strokeWidth = 3);
    final r = ((base - top).distance * 0.18).clamp(14.0, 40.0);
    canvas.drawCircle(top, r, Paint()..color = color);
    final tp = TextPainter(
      text: TextSpan(text: String.fromCharCode(icon.codePoint), style: TextStyle(fontFamily: icon.fontFamily, package: icon.fontPackage, fontSize: r * 1.2, color: Colors.white)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, top - Offset(tp.width / 2, tp.height / 2));
    final lp = TextPainter(
      text: TextSpan(text: label, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 4)])),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: 160);
    lp.paint(canvas, top + Offset(-lp.width / 2, r + 4));
  }

  @override
  bool shouldRepaint(_RoutePainter old) => true;
}
