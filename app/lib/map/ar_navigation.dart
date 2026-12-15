import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../ui/book_loader.dart';
import 'ar_core.dart';
import 'ar_guide.dart';
import 'campus_state.dart';
import 'graph.dart';

/// Which way the arrow points for a step: degrees to turn (negative = left), or a floor change.
class ArDirection {
  final double turn; // -180..180
  final StepKind kind;
  final int floorDelta;
  const ArDirection(this.turn, this.kind, this.floorDelta);

  String get spoken {
    if (kind == StepKind.arrive) return 'You have arrived';
    if (kind == StepKind.elevator) return floorDelta > 0 ? 'Take the lift up' : 'Take the lift down';
    if (kind == StepKind.stairs) return floorDelta > 0 ? 'Take the stairs up' : 'Take the stairs down';
    final a = turn.abs();
    if (a < 25) return 'Go straight ahead';
    if (a > 135) return 'Turn around';
    final side = turn < 0 ? 'left' : 'right';
    return a < 60 ? 'Bear $side' : 'Turn $side';
  }
}

/// Turn at the start of step [i]: the angle between the way you arrived and the way the step leaves.
ArDirection arDirection(CampusGraph g, PlannedRoute r, int i) {
  final s = r.steps[i];
  final ids = r.nodeIds;
  final at = g.nodes[ids[s.startIndex]]!;
  final end = g.nodes[ids[s.endIndex.clamp(0, ids.length - 1)]]!;
  if (s.kind == StepKind.elevator || s.kind == StepKind.stairs) {
    return ArDirection(0, s.kind, end.floor - at.floor);
  }
  if (s.kind == StepKind.arrive || s.startIndex == 0 || s.startIndex + 1 >= ids.length) {
    return ArDirection(0, s.kind, 0);
  }
  final before = g.nodes[ids[s.startIndex - 1]]!.pos;
  final next = g.nodes[ids[s.startIndex + 1]]!.pos;
  final a = at.pos - before, b = next - at.pos;
  if (a.distance < 0.01 || b.distance < 0.01) return ArDirection(0, s.kind, 0);
  var d = (math.atan2(b.dy, b.dx) - math.atan2(a.dy, a.dx)) * 180 / math.pi;
  while (d > 180) {
    d -= 360;
  }
  while (d < -180) {
    d += 360;
  }
  return ArDirection(d, s.kind, 0);
}

/// Camera view with directional arrows drawn down the corridor. The arrows follow the route's steps;
/// a QR checkpoint seen by the camera snaps guidance to the right step. Returns the step reached.
class ArNavigationScreen extends ConsumerStatefulWidget {
  const ArNavigationScreen({super.key, required this.route, required this.destination, this.step = 0});

  final PlannedRoute route;
  final Poi destination;
  final int step;

  @override
  ConsumerState<ArNavigationScreen> createState() => _ArNavigationScreenState();
}

class _ArNavigationScreenState extends ConsumerState<ArNavigationScreen> with SingleTickerProviderStateMixin {
  late int _step = widget.step;
  late final AnimationController _flow = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));
  final _camera = MobileScannerController(formats: const [BarcodeFormat.qrCode], detectionSpeed: DetectionSpeed.noDuplicates);
  bool _cameraFailed = false;
  String? _lastCode;

  /// checking → core (ARCore), install (offer Google Play Services for AR), or simple (camera + route arrows).
  String _mode = 'checking';
  String? _note;
  late final AppLifecycleListener _life = AppLifecycleListener(onResume: () {
    if (_mode == 'install') _decide();
  });

  @override
  void initState() {
    super.initState();
    _life;
    _decide();
  }

  Future<void> _decide() async {
    final a = await ArCore.availability();
    if (!mounted) return;
    if (a == 'needs_install') {
      setState(() => _mode = 'install');
      return;
    }
    if (a != 'supported') {
      setState(() => _mode = 'simple');
      return;
    }
    final ok = await ArCore.cameraPermission();
    if (!mounted) return;
    setState(() {
      _mode = ok ? 'core' : 'simple';
      if (!ok) _note = 'Allow the camera for Solvio to see the arrows over the camera.';
    });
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
    _life.dispose();
    _flow.dispose();
    _camera.dispose();
    super.dispose();
  }

  void _go(int i) {
    if (i < 0 || i >= widget.route.steps.length) return;
    if (ref.read(settingsProvider).haptics) HapticFeedback.selectionClick();
    setState(() => _step = i);
    SemanticsService.sendAnnouncement(View.of(context), widget.route.steps[i].text, TextDirection.ltr);
  }

  Future<void> _onCode(String code) async {
    if (code == _lastCode) return;
    _lastCode = code;
    try {
      final res = await ref.read(positionProvider.notifier).scan(code);
      final node = res['nodeId'] as String?;
      final idx = node == null ? -1 : widget.route.nodeIds.indexOf(node);
      if (idx < 0 || !mounted) return;
      final steps = widget.route.steps;
      final i = steps.indexWhere((s) => idx >= s.startIndex && idx < math.max(s.endIndex, s.startIndex + 1));
      if (i >= 0 && i != _step) _go(i);
    } catch (_) {
      // Not a Solvio checkpoint, or offline: keep the current step.
    }
  }

  @override
  Widget build(BuildContext context) {
    switch (_mode) {
      case 'checking':
        return const Scaffold(backgroundColor: Colors.black, body: Center(child: BookLoader(label: 'Getting the camera ready…')));
      case 'core':
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) Navigator.pop(context, _step);
          },
          child: Scaffold(
            backgroundColor: Colors.black,
            body: ArCoreGuide(
              route: widget.route,
              destination: widget.destination,
              step: _step,
              onStep: (i) => _step = i,
              onExit: (i) => Navigator.pop(context, i),
            ),
          ),
        );
      case 'install':
        return Scaffold(
          appBar: AppBar(title: const Text('Camera navigation')),
          body: ListView(padding: Space.page, children: [
            const Icon(Icons.view_in_ar_outlined, size: 56),
            const SizedBox(height: Space.md),
            Text('Pinned arrows need Google Play Services for AR', style: context.text.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: Space.sm),
            Text(
                "It's Google's free app that lets the phone track its own movement, so arrows stay fixed on the floor as you walk. "
                'It runs on the phone; nothing about where you are is sent anywhere.',
                textAlign: TextAlign.center),
            const SizedBox(height: Space.lg),
            FilledButton.icon(
              icon: const Icon(Icons.download_outlined),
              label: const Text('Get it from Google Play'),
              onPressed: () async {
                final r = await ArCore.install();
                if (!mounted) return;
                if (r == 'installed') {
                  _decide();
                } else if (r == 'declined' || r == 'unsupported' || r == 'error') {
                  setState(() => _mode = 'simple');
                }
              },
            ),
            TextButton(onPressed: () => setState(() => _mode = 'simple'), child: const Text('Use simple arrows instead')),
            const SizedBox(height: Space.md),
            Text('This feature runs on Google Play Services for AR (ARCore), which is provided by Google LLC and governed by the Google Privacy Policy.',
                textAlign: TextAlign.center, style: context.text.bodySmall),
          ]),
        );
    }
    final g = ref.watch(campusProvider).valueOrNull;
    final route = widget.route;
    final s = route.steps[_step];
    final dir = g == null ? const ArDirection(0, StepKind.walk, 0) : arDirection(g, route, _step);
    final last = _step == route.steps.length - 1;
    var left = 0.0;
    for (var i = _step; i < route.steps.length; i++) {
      left += route.steps[i].meters;
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _step);
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(fit: StackFit.expand, children: [
          // Camera, or a plain backdrop when there is no camera (desktop, denied permission).
          if (!_cameraFailed)
            ExcludeSemantics(
              child: MobileScanner(
                controller: _camera,
                fit: BoxFit.cover,
                errorBuilder: (context, error) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && !_cameraFailed) setState(() => _cameraFailed = true);
                  });
                  return const SizedBox.shrink();
                },
                onDetect: (capture) {
                  final v = capture.barcodes.map((b) => b.rawValue).whereType<String>().firstOrNull;
                  if (v != null) _onCode(v);
                },
              ),
            )
          else
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF26343B), Color(0xFF0E1417)]),
              ),
            ),
          // The arrows, painted on the floor ahead.
          ExcludeSemantics(
            child: AnimatedBuilder(
              animation: _flow,
              builder: (_, _) => CustomPaint(painter: _FloorArrows(dir, _flow.value, context.colors.secondary)),
            ),
          ),
          // Instruction card.
          SafeArea(
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.all(Space.md),
                child: Semantics(
                  liveRegion: true,
                  label: '${s.text}. ${Fmt.meters(left)} to ${widget.destination.name}. Step ${_step + 1} of ${route.steps.length}.',
                  child: ExcludeSemantics(
                    child: Container(
                      padding: const EdgeInsets.all(Space.md),
                      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.62), borderRadius: BorderRadius.circular(Radii.lg)),
                      child: Row(children: [
                        Icon(_iconFor(dir), color: Colors.white, size: 36),
                        const SizedBox(width: Space.md),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(s.text, style: context.text.titleMedium?.copyWith(color: Colors.white)),
                            const SizedBox(height: 2),
                            Text('${dir.spoken} · ${Fmt.meters(left)} to ${widget.destination.name}',
                                style: context.text.bodySmall?.copyWith(color: Colors.white70)),
                          ]),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
              if (_note != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.lg),
                  child: Text(_note!, textAlign: TextAlign.center, style: context.text.bodySmall?.copyWith(color: Colors.white70)),
                ),
              if (_cameraFailed)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.lg),
                  child: Text("The camera isn't available here, so the arrows are shown without it.",
                      textAlign: TextAlign.center, style: context.text.bodySmall?.copyWith(color: Colors.white70)),
                ),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.md, 0, Space.md, Space.sm),
                child: Text('Point the camera ahead. Scanning a Solvio QR sign puts you on the right step.',
                    textAlign: TextAlign.center, style: context.text.bodySmall?.copyWith(color: Colors.white70)),
              ),
              Padding(
                padding: const EdgeInsets.all(Space.md),
                child: Row(children: [
                  IconButton.filledTonal(
                    tooltip: 'Back to the map',
                    iconSize: 28,
                    onPressed: () => Navigator.pop(context, _step),
                    icon: const Icon(Icons.map_outlined),
                  ),
                  const SizedBox(width: Space.sm),
                  IconButton.filledTonal(
                    tooltip: 'Previous step',
                    iconSize: 28,
                    onPressed: _step == 0 ? null : () => _go(_step - 1),
                    icon: const Icon(Icons.undo),
                  ),
                  const SizedBox(width: Space.sm),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                      onPressed: last ? () => Navigator.pop(context, _step) : () => _go(_step + 1),
                      icon: Icon(last ? Icons.flag : Icons.arrow_forward),
                      label: Text(last ? 'Done' : _step + 2 == route.steps.length ? "I'm there" : 'Next step'),
                    ),
                  ),
                ]),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  IconData _iconFor(ArDirection d) {
    switch (d.kind) {
      case StepKind.arrive:
        return Icons.place;
      case StepKind.elevator:
        return Icons.elevator_outlined;
      case StepKind.stairs:
        return d.floorDelta > 0 ? Icons.north : Icons.south;
      default:
        final a = d.turn.abs();
        if (a < 25) return Icons.straight;
        if (a > 135) return Icons.u_turn_left;
        return d.turn < 0 ? (a < 60 ? Icons.turn_slight_left : Icons.turn_left) : (a < 60 ? Icons.turn_slight_right : Icons.turn_right);
    }
  }
}

/// Chevrons laid on the floor in perspective: straight down the corridor, then bending toward the turn.
class _FloorArrows extends CustomPainter {
  _FloorArrows(this.dir, this.t, this.color);

  final ArDirection dir;
  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final horizon = size.height * 0.42;
    final cx = size.width / 2;
    if (dir.kind == StepKind.arrive) {
      _pin(canvas, Offset(cx, size.height * 0.62), size.width * 0.16);
      return;
    }
    if (dir.kind == StepKind.elevator || dir.kind == StepKind.stairs) {
      _vertical(canvas, Offset(cx, size.height * 0.6), size.width * 0.22, dir.floorDelta >= 0);
      return;
    }
    // Path on the ground plane: z from near (1) to far (0); x bends with the turn after the midpoint.
    final bend = (dir.turn.clamp(-120.0, 120.0)) / 120.0;
    Offset project(double z, double x) {
      final depth = 1 / (0.35 + 2.2 * z); // nearer = bigger
      return Offset(cx + x * size.width * 0.9 * depth, horizon + (size.height - horizon) * depth * 0.62);
    }

    double xAt(double z) => z < 0.45 ? 0 : bend * math.pow((z - 0.45) / 0.55, 1.6) * 1.1;

    // Translucent path ribbon.
    final ribbon = Path();
    const n = 24;
    final leftPts = <Offset>[], rightPts = <Offset>[];
    for (var i = 0; i <= n; i++) {
      final z = i / n;
      leftPts.add(project(z, xAt(z) - 0.18));
      rightPts.add(project(z, xAt(z) + 0.18));
    }
    ribbon.addPolygon([...leftPts, ...rightPts.reversed], true);
    canvas.drawPath(ribbon, Paint()..color = color.withValues(alpha: 0.22));

    // Moving chevrons.
    const count = 6;
    for (var k = 0; k < count; k++) {
      final z = ((k + t) / count).clamp(0.0, 0.98);
      final c = project(z, xAt(z));
      final ahead = project(z + 0.02, xAt(z + 0.02));
      final angle = math.atan2(ahead.dy - c.dy, ahead.dx - c.dx) + math.pi / 2;
      final w = (project(z, xAt(z) + 0.14).dx - c.dx).abs();
      final fade = (1 - z).clamp(0.2, 1.0);
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(angle);
      final chevron = Path()
        ..moveTo(-w, w * 0.35)
        ..lineTo(0, -w * 0.45)
        ..lineTo(w, w * 0.35)
        ..lineTo(w * 0.62, w * 0.6)
        ..lineTo(0, -w * 0.05)
        ..lineTo(-w * 0.62, w * 0.6)
        ..close();
      canvas.drawPath(chevron, Paint()..color = Colors.black.withValues(alpha: 0.35 * fade)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4));
      canvas.drawPath(chevron, Paint()..color = color.withValues(alpha: fade));
      canvas.drawPath(chevron, Paint()
        ..color = Colors.white.withValues(alpha: 0.9 * fade)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2);
      canvas.restore();
    }
  }

  void _vertical(Canvas canvas, Offset c, double w, bool up) {
    for (var k = 0; k < 3; k++) {
      final phase = ((k / 3 + t) % 1.0);
      final y = c.dy + (up ? 1 - phase : phase) * w * 1.6 - w * 0.8;
      final p = Path()
        ..moveTo(c.dx - w, y + (up ? w * 0.4 : -w * 0.4))
        ..lineTo(c.dx, y + (up ? -w * 0.4 : w * 0.4))
        ..lineTo(c.dx + w, y + (up ? w * 0.4 : -w * 0.4));
      canvas.drawPath(p, Paint()
        ..color = color.withValues(alpha: 1 - (phase - 0.5).abs())
        ..style = PaintingStyle.stroke
        ..strokeWidth = 14
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round);
    }
  }

  void _pin(Canvas canvas, Offset c, double r) {
    final bob = math.sin(t * math.pi * 2) * r * 0.12;
    final top = c.translate(0, -r * 1.2 + bob);
    canvas.drawOval(Rect.fromCenter(center: c.translate(0, r * 0.4), width: r * 1.4, height: r * 0.4), Paint()..color = Colors.black38);
    final p = Path()
      ..addOval(Rect.fromCircle(center: top, radius: r * 0.7))
      ..moveTo(top.dx - r * 0.6, top.dy + r * 0.35)
      ..lineTo(c.dx, c.dy + bob)
      ..lineTo(top.dx + r * 0.6, top.dy + r * 0.35);
    canvas.drawPath(p, Paint()..color = color);
    canvas.drawCircle(top, r * 0.28, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_FloorArrows old) => old.t != t || old.dir.turn != dir.turn || old.dir.kind != dir.kind || old.color != color;
}
