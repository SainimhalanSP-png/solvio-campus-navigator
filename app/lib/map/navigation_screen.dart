import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../ui/components.dart';
import 'ar_navigation.dart';
import 'campus_3d_view.dart';
import 'campus_state.dart';
import 'geo_map_view.dart';
import 'graph.dart';
import 'locate_sheet.dart';
import 'map_screen.dart' show stepIcon;
import 'map_view.dart';

/// Full-screen, step-by-step guidance.
///
/// Outdoors it follows the phone's live GPS: the map keeps you centred, the remaining distance and arrival
/// time count down as you walk, steps advance by themselves, and if you leave the route a new one is
/// planned from where you are. Inside buildings GPS isn't reliable, so progress there moves when you tap
/// "Next" or scan a QR checkpoint (which also re-routes you if you've wandered off).
class NavigationScreen extends ConsumerStatefulWidget {
  const NavigationScreen({super.key, required this.route, required this.destination});

  final PlannedRoute route;
  final Poi destination;

  @override
  ConsumerState<NavigationScreen> createState() => _NavigationScreenState();
}

class _NavigationScreenState extends ConsumerState<NavigationScreen> {
  late PlannedRoute _route = widget.route;
  final _tc = TransformationController();
  final _cardKey = GlobalKey(), _panelKey = GlobalKey();
  double _fullHeight = 0;

  /// Screen space covered by the instruction card (top) and the controls (bottom).
  EdgeInsets _covered = const EdgeInsets.fromLTRB(0, 230, 0, 230);

  void _measureCovers() {
    final card = _cardKey.currentContext?.findRenderObject() as RenderBox?;
    final panel = _panelKey.currentContext?.findRenderObject() as RenderBox?;
    if (card == null || panel == null || !card.hasSize || !panel.hasSize) return;
    final top = card.localToGlobal(Offset(0, card.size.height)).dy + 8;
    final screenH = MediaQuery.sizeOf(context).height;
    final bottom = screenH - panel.localToGlobal(Offset.zero).dy + 8;
    final next = EdgeInsets.fromLTRB(0, top, 0, bottom);
    if ((next.top - _covered.top).abs() > 2 || (next.bottom - _covered.bottom).abs() > 2) {
      final first = _covered == const EdgeInsets.fromLTRB(0, 230, 0, 230);
      setState(() => _covered = next);
      if (first) _frame();
    }
  }
  Size _viewport = Size.zero;
  int _step = 0;
  bool _auto = false;
  Timer? _timer;
  DateTime _stepStarted = DateTime.now();
  bool _arrived = false;

  // Live GPS guidance
  final _mc = MapController();
  bool _mapReady = false;
  bool _follow = true;
  bool _in3d = false;
  double _walked = 0;
  Offset? _snapped;
  int _offRoute = 0;
  DateTime _lastReroute = DateTime.fromMillisecondsSinceEpoch(0);
  late List<Offset> _line = _lineOf(widget.route);
  late List<double> _cum = _cumOf(_line);

  RouteStep get _current => _route.steps[_step.clamp(0, _route.steps.length - 1)];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _frame();
      if (_g?.geo != null) ref.read(gpsProvider.notifier).start();
    });
    ref.listenManual(positionProvider, (_, pos) => _onPosition(pos));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _tc.dispose();
    _mc.dispose();
    super.dispose();
  }

  List<Offset> _lineOf(PlannedRoute r) {
    final g = ref.read(campusProvider).valueOrNull;
    return g == null ? const [] : r.nodeIds.map((id) => g.nodes[id]!.pos).toList();
  }

  static List<double> _cumOf(List<Offset> line) {
    final out = <double>[0];
    for (var i = 1; i < line.length; i++) {
      out.add(out.last + (line[i] - line[i - 1]).distance);
    }
    return out;
  }

  double get _lineLength => _cum.isEmpty ? 0 : _cum.last;

  /// Live guidance is on while a usable GPS fix is coming in (outdoors, typically within ~30 m).
  bool get _live {
    final pos = ref.read(positionProvider);
    return _g?.geo != null && pos != null && pos.source == PositionSource.gps && pos.point != null && !pos.stale && (pos.accuracy ?? 99) <= 50;
  }

  void _onPosition(MyPosition? pos) {
    final g = _g;
    if (!mounted || g?.geo == null || pos == null || pos.source != PositionSource.gps || pos.point == null || _arrived) return;
    if (_line.length < 2) return;
    final acc = pos.accuracy ?? 99;
    if (acc > 50) {
      setState(() {}); // shows "weak GPS"; keep the last good progress
      return;
    }
    final proj = projectOnPolyline(_line, pos.point!);

    // Off the route for a few fixes in a row (not just GPS jitter): plan again from here.
    if (proj.off > math.max(25, acc * 1.2)) {
      _offRoute++;
      if (_offRoute >= 3 && DateTime.now().difference(_lastReroute) > const Duration(seconds: 8)) {
        _lastReroute = DateTime.now();
        _offRoute = 0;
        _replanFrom(pos.nodeId, quiet: true, point: pos.point);
        return;
      }
    } else {
      _offRoute = 0;
    }

    final remaining = _lineLength - proj.along;
    if (remaining <= math.max(10, acc * 0.8)) {
      _walked = _lineLength;
      _go(_route.steps.length - 1);
      return;
    }
    // Which step are we on: the last one that starts at or before where we are along the route.
    var step = 0;
    for (var i = 0; i < _route.steps.length; i++) {
      final st = _route.steps[i];
      if (st.kind == StepKind.arrive) break;
      if (_cum[st.startIndex.clamp(0, _cum.length - 1)] <= proj.along + 3) step = i;
    }
    setState(() {
      _walked = proj.along;
      // On the route: show you on it (as satnavs do). Off it: show where you really are.
      _snapped = proj.off <= math.max(15, acc) ? proj.snapped : null;
    });
    if (step != _step && step > 0) {
      _go(step);
    } else if (_follow) {
      _followMe();
    }
  }

  void _followMe() {
    final g = _g, pos = ref.read(positionProvider);
    if (!_mapReady || g?.geo == null || pos?.point == null) return;
    _mc.move(latLngOf(g!.geo!, pos!.point!), math.max(_mc.camera.zoom, 18), offset: const Offset(0, 60));
  }

  void _replanFrom(String nodeId, {bool quiet = false, Offset? point}) {
    final g = _g;
    if (g == null) return;
    final reports = ref.read(reportsProvider).valueOrNull ?? const [];
    final planner = RoutePlanner(g);
    final starts = point != null ? planner.startsAt(point) : <String, double>{};
    final r = planner.planMulti(starts.isEmpty ? {nodeId: 0} : starts, planner.goalsFor(widget.destination), _route.mode,
        RoutePrefs.from(ref.read(settingsProvider), blocked: g.blockedKeys(reports)));
    if (r == null) {
      if (!quiet) toast(context, "Couldn't find a new route from there.");
      return;
    }
    setState(() {
      _route = r;
      _line = _lineOf(r);
      _cum = _cumOf(_line);
      _walked = 0;
      _snapped = null;
    });
    if (ref.read(settingsProvider).haptics) HapticFeedback.mediumImpact();
    _go(0);
    toast(context, quiet ? 'Off route — new route from here' : 'New route from your location');
  }

  CampusGraph? get _g => ref.read(campusProvider).valueOrNull;

  void _frame() {
    final g = _g;
    if (g == null) return;
    final s = _current;
    final ids = _route.nodeIds.sublist(s.startIndex, math.min(s.endIndex + 1, _route.nodeIds.length));
    final pts = ids.map((id) => g.nodes[id]!.pos).toList();
    if (g.geo != null) {
      if (!_mapReady) return;
      if (_live && _follow) {
        _followMe();
      } else {
        _mc.fitCamera(CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(pts.map((p) => latLngOf(g.geo!, p)).toList()),
          padding: EdgeInsets.fromLTRB(40, 200, 40, 220),
          maxZoom: 19,
        ));
      }
      return;
    }
    if (_viewport.isEmpty) return;
    final minX = pts.map((p) => p.dx).reduce(math.min), maxX = pts.map((p) => p.dx).reduce(math.max);
    final minY = pts.map((p) => p.dy).reduce(math.min), maxY = pts.map((p) => p.dy).reduce(math.max);
    final w = (maxX - minX + 40) * kMapScale, h = (maxY - minY + 40) * kMapScale;
    // Frame the step in the part of the map between the instruction card and the controls.
    final visible = Rect.fromLTRB(0, _covered.top, _viewport.width, math.max(_covered.top + 120, _fullHeight - _covered.bottom));
    final zoom = math.min(visible.width / w, visible.height / h).clamp(0.6, 3.2);
    final c = (Offset((minX + maxX) / 2, (minY + maxY) / 2) - g.bounds.topLeft) * kMapScale;
    _tc.value = Matrix4.identity()
      ..translateByDouble(visible.center.dx - c.dx * zoom, visible.center.dy - c.dy * zoom, 0, 1)
      ..scaleByDouble(zoom, zoom, 1, 1);
  }

  void _go(int step) {
    if (step < 0 || step >= _route.steps.length) return;
    if (ref.read(settingsProvider).haptics) HapticFeedback.selectionClick();
    setState(() {
      _step = step;
      _stepStarted = DateTime.now();
      _arrived = _current.kind == StepKind.arrive;
    });
    if (_arrived && ref.read(settingsProvider).haptics) HapticFeedback.mediumImpact();
    WidgetsBinding.instance.addPostFrameCallback((_) => _frame());
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (!_auto || _arrived) return;
    final secs = math.max(6, _current.seconds);
    _timer = Timer(Duration(seconds: secs), () {
      if (mounted) _go(_step + 1);
    });
  }

  Future<void> _resync() async {
    await showLocateSheet(context, ref);
    final pos = ref.read(positionProvider);
    final g = _g;
    if (pos == null || g == null || !mounted) return;
    final idx = _route.nodeIds.indexOf(pos.nodeId);
    if (idx >= 0) {
      final step = _route.steps.indexWhere((s) => idx >= s.startIndex && idx < math.max(s.endIndex, s.startIndex + 1));
      _go(step < 0 ? _route.steps.length - 1 : step);
      toast(context, 'Back on track');
      return;
    }
    // Off the route: plan again from here with the same kind of route.
    _replanFrom(pos.nodeId);
  }

  void _finish() {
    // With live GPS the position is already right; otherwise remember that you're now here.
    if (!_live) ref.read(positionProvider.notifier).set(widget.destination.nodeId!, PositionSource.manual);
    rememberPlace(ref.read(apiProvider), widget.destination.id);
    Navigator.pop(context);
  }

  int get _remainingSeconds {
    if (_live && !_arrived) {
      // Your route's pace (walking speed, plus time for stairs and lifts) applied to what's left.
      final pace = _route.meters > 0 ? _route.seconds / _route.meters : 0.8;
      return (_remainingMeters * pace).round();
    }
    var s = 0;
    for (var i = _step; i < _route.steps.length; i++) {
      s += _route.steps[i].seconds;
    }
    if (_auto && !_arrived) s -= DateTime.now().difference(_stepStarted).inSeconds.clamp(0, _current.seconds);
    return math.max(0, s);
  }

  double get _remainingMeters {
    if (_live && !_arrived) return math.max(0, _lineLength - _walked);
    var m = 0.0;
    for (var i = _step; i < _route.steps.length; i++) {
      m += _route.steps[i].meters;
    }
    return m;
  }

  @override
  Widget build(BuildContext context) {
    final g = ref.watch(campusProvider).valueOrNull;
    final settings = ref.watch(settingsProvider);
    if (g == null) return const Scaffold(body: PageLoader(label: 'Finding your way…'));
    final s = _current;
    final next = _step + 1 < _route.steps.length ? _route.steps[_step + 1] : null;
    final startNode = g.nodes[_route.nodeIds[s.startIndex]]!;
    final viewFloor = s.kind == StepKind.elevator || s.kind == StepKind.stairs ? startNode.floor : s.floor;
    final changingFloor = s.kind == StepKind.elevator || s.kind == StepKind.stairs;
    final eta = DateTime.now().add(Duration(seconds: _remainingSeconds));

    return Scaffold(
      body: LayoutBuilder(builder: (context, c) {
        _viewport = Size(c.maxWidth, c.maxHeight * 0.55);
        _fullHeight = c.maxHeight;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _measureCovers();
        });
        return Stack(children: [
          Positioned.fill(
            child: AnimatedSwitcher(
              duration: motion(context, ref, 450),
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: ScaleTransition(scale: Tween(begin: 0.96, end: 1.0).animate(a), child: child),
              ),
              child: _in3d && has3D(g)
                  ? Campus3DView(
                      key: const ValueKey('3d'),
                      graph: g,
                      route: _route,
                      walkedMeters: _live ? _walked : null,
                      position: _snapped ?? positionPoint(g, ref.watch(positionProvider)),
                      destinationPoiId: widget.destination.id,
                      follow: _live,
                    )
                  : g.geo != null
                  ? GeoCampusMap(
                      key: const ValueKey('geo'),
                      graph: g,
                      controller: _mc,
                      floor: viewFloor,
                      route: _route,
                      walkedMeters: _live ? _walked : null,
                      snappedPoint: _live ? _snapped : null,
                      destinationPoiId: widget.destination.id,
                      position: ref.watch(positionProvider),
                      reports: ref.watch(reportsProvider).valueOrNull ?? const [],
                      onReady: () {
                        _mapReady = true;
                        _frame();
                      },
                      onUserMove: () {
                        if (_follow) setState(() => _follow = false);
                      },
                    )
                  : CampusMapView(
                key: ValueKey('floor-$viewFloor'),
                graph: g,
                floor: viewFloor,
                controller: _tc,
                route: _route,
                activeStep: _step,
                destinationPoiId: widget.destination.id,
                position: ref.watch(positionProvider),
                reports: ref.watch(reportsProvider).valueOrNull ?? const [],
                reduceMotion: settings.reduceMotion,
                obscured: _covered,
              ),
            ),
          ),
          // ---- Instruction card ----------------------------------------------------------------------
          Positioned(
            left: 12,
            right: 12,
            top: MediaQuery.of(context).padding.top + 10,
            child: Readable(
              key: _cardKey,
              maxWidth: 640,
              child: Semantics(
                liveRegion: true,
                child: AnimatedSwitcher(
                  duration: motion(context, ref, 250),
                  child: Container(
                    key: ValueKey('step-$_step-${_route.signature().hashCode}'),
                    padding: const EdgeInsets.all(Space.lg),
                    decoration: BoxDecoration(
                      color: _arrived ? context.tones.success : (context.isDark ? Palette.inkDark : Palette.ink),
                      borderRadius: BorderRadius.circular(Radii.lg),
                      boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 14, offset: Offset(0, 4))],
                    ),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(Radii.md)),
                          child: Icon(_arrived ? Icons.check_circle_outline : stepIcon(s.kind), color: Colors.white, size: 30),
                        ),
                        const SizedBox(width: Space.md),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(
                              _arrived ? "You've arrived" : combinedInstruction(_route.steps, _step),
                              style: context.text.titleLarge?.copyWith(color: Colors.white, height: 1.25),
                            ),
                            const SizedBox(height: Space.xs),
                            Text(
                              _arrived
                                  ? '${widget.destination.name} · ${widget.destination.locationLine}'
                                  : [
                                      if (s.meters > 0) Fmt.meters(s.meters),
                                      if (s.seconds > 0) '~${math.max(1, (s.seconds / 60).round())} min',
                                      'Step ${_step + 1} of ${_route.steps.length}',
                                    ].join(' · '),
                              style: context.text.bodyMedium?.copyWith(color: Colors.white70),
                            ),
                          ]),
                        ),
                      ]),
                      if (changingFloor && !_arrived) ...[
                        const SizedBox(height: Space.md),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(Radii.sm)),
                          child: Row(children: [
                            Text(floorName(startNode.floor), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                            const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.arrow_forward, color: Colors.white, size: 18)),
                            Text(floorName(s.floor), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                            const SizedBox(width: Space.sm),
                            const Expanded(
                              child: Text('The map switches floor when you tap Next.',
                                  style: TextStyle(color: Colors.white70, fontSize: 12), overflow: TextOverflow.ellipsis),
                            ),
                          ]),
                        ),
                      ],
                      if (next != null && !_arrived && next.kind != StepKind.arrive) ...[
                        const SizedBox(height: Space.sm),
                        Text('Then: ${next.text}', style: context.text.bodySmall?.copyWith(color: Colors.white60), maxLines: 1, overflow: TextOverflow.ellipsis),
                      ],
                    ]),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            right: 16,
            bottom: has3D(g) ? 330 : 280,
            child: FloatingActionButton.small(
              heroTag: 'arview',
              tooltip: 'Camera view with arrows',
              onPressed: () async {
                final reached = await Navigator.of(context).push<int>(
                    MaterialPageRoute(builder: (_) => ArNavigationScreen(route: _route, destination: widget.destination, step: _step)));
                if (reached != null && mounted && reached != _step) _go(reached);
              },
              child: const Icon(Icons.camera_alt_outlined),
            ),
          ),
          if (has3D(g))
            Positioned(
              right: 16,
              bottom: 280,
              child: FloatingActionButton.small(
                heroTag: 'view3d',
                tooltip: _in3d ? 'Flat map' : '3D view',
                onPressed: () => setState(() {
                  _in3d = !_in3d;
                  if (!_in3d) _mapReady = false;
                }),
                child: Icon(_in3d ? Icons.map_outlined : Icons.view_in_ar_outlined),
              ),
            ),
          if (g.geo != null && !_follow && _live && !_in3d)
            Positioned(
              right: 16,
              bottom: 230,
              child: FloatingActionButton.small(
                heroTag: 'recenter',
                tooltip: 'Follow me',
                onPressed: () {
                  setState(() => _follow = true);
                  _followMe();
                },
                child: const Icon(Icons.navigation),
              ),
            ),
          // ---- Bottom controls ------------------------------------------------------------------------
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Readable(
              key: _panelKey,
              maxWidth: 640,
              child: Container(
                margin: const EdgeInsets.all(8),
                padding: EdgeInsets.fromLTRB(Space.lg, Space.md, Space.lg, Space.md + MediaQuery.of(context).padding.bottom * 0.5),
                decoration: BoxDecoration(
                  color: context.colors.surface,
                  borderRadius: BorderRadius.circular(Radii.lg),
                  boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 14, offset: Offset(0, 2))],
                ),
                child: _arrived ? _arrival(context) : _controls(context, eta),
              ),
            ),
          ),
        ]);
      }),
    );
  }

  Widget _controls(BuildContext context, DateTime eta) {
    final mins = math.max(1, (_remainingSeconds / 60).ceil());
    final live = _live;
    final pos = ref.watch(positionProvider);
    final gps = ref.watch(gpsProvider);
    final hasGeo = _g?.geo != null;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$mins min', style: context.text.headlineSmall),
            Text('${Fmt.meters(_remainingMeters)} · arrive ${Fmt.time(eta)}',
                style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
          ]),
        ),
        if (hasGeo && live)
          StatusBadge('Live GPS · ±${pos!.accuracyMeters} m', tone: Tone.success, icon: Icons.gps_fixed)
        else if (hasGeo && gps.status == GpsStatus.live)
          const StatusBadge('Weak GPS signal', tone: Tone.warning, icon: Icons.gps_not_fixed)
        else
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Text('Auto', style: context.text.labelMedium),
            Switch(
              value: _auto,
              onChanged: (v) {
                setState(() {
                  _auto = v;
                  _stepStarted = DateTime.now();
                });
                _schedule();
              },
            ),
          ]),
        ]),
      ]),
      const SizedBox(height: Space.sm),
      LinearProgressIndicator(
        value: live && _lineLength > 0 ? (_walked / _lineLength).clamp(0.0, 1.0) : (_step) / math.max(1, _route.steps.length - 1),
        borderRadius: BorderRadius.circular(4),
        minHeight: 6,
      ),
      const SizedBox(height: Space.md),
      Row(children: [
        IconButton.outlined(tooltip: 'Previous step', onPressed: _step == 0 ? null : () => _go(_step - 1), icon: const Icon(Icons.undo)),
        const SizedBox(width: Space.sm),
        IconButton.outlined(tooltip: 'Scan a checkpoint to re-sync', onPressed: _resync, icon: const Icon(Icons.qr_code_scanner)),
        const SizedBox(width: Space.sm),
        Expanded(
          child: FilledButton.icon(
            onPressed: () => _go(_step + 1),
            icon: const Icon(Icons.check),
            label: Text(_step + 2 == _route.steps.length ? "I'm there" : 'Done — next'),
          ),
        ),
        const SizedBox(width: Space.sm),
        IconButton.outlined(
          tooltip: 'End navigation',
          onPressed: () => Navigator.pop(context),
          icon: Icon(Icons.close, color: context.tones.danger),
        ),
      ]),
    ]);
  }

  Widget _arrival(BuildContext context) {
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Is this the right place?', style: context.text.titleMedium),
      const SizedBox(height: Space.xs),
      Text('Confirming sets your location here so the next route starts from the right spot.',
          style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
      const SizedBox(height: Space.md),
      Row(children: [
        Expanded(child: OutlinedButton(onPressed: () => _go(_step - 1), child: const Text('Not yet'))),
        const SizedBox(width: Space.sm),
        Expanded(flex: 2, child: FilledButton.icon(onPressed: _finish, icon: const Icon(Icons.check), label: const Text("Yes, I'm here"))),
      ]),
    ]);
  }
}
