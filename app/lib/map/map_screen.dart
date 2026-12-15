import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../campus/emergency_screen.dart';
import '../search/search_screen.dart';
import '../ui/components.dart';
import 'campus_3d_view.dart';
import 'campus_state.dart';
import 'geo_map_view.dart';
import 'graph.dart';
import 'locate_sheet.dart';
import 'map_view.dart';
import 'navigation_screen.dart';
import 'poi_style.dart';
import '../shell/shell_chrome.dart';

class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key});

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen> with TickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  final _tc = TransformationController();
  late final AnimationController _camera = AnimationController(vsync: this, duration: const Duration(milliseconds: 550));
  Animation<Matrix4>? _cameraAnim;
  Size _viewport = Size.zero;
  final _topKey = GlobalKey(), _sheetKey = GlobalKey();

  /// Screen space covered by the search bar (top) and the place / route card (bottom).
  EdgeInsets _covered = const EdgeInsets.only(top: 150);

  void _measureCovers() {
    if (!mounted) return;
    final topBox = _topKey.currentContext?.findRenderObject() as RenderBox?;
    final sheet = _sheetKey.currentContext?.findRenderObject() as RenderBox?;
    final top = topBox != null && topBox.hasSize ? topBox.localToGlobal(Offset(0, topBox.size.height)).dy + 8 : 150.0;
    final bottom = sheet != null && sheet.hasSize && sheet.size.height > 1 ? sheet.size.height + 8 : 0.0;
    if ((top - _covered.top).abs() > 2 || (bottom - _covered.bottom).abs() > 2) setState(() => _covered = EdgeInsets.only(top: top, bottom: bottom));
  }
  bool _fitted = false;
  final _mc = MapController();
  bool _mapReady = false;
  bool _gpsStarted = false;

  int _floor = 0;
  MapLayers _layers = const MapLayers();
  bool _show3d = false;
  Poi? _selected;
  Poi? _destination;
  List<PlannedRoute> _alts = const [];
  int _alt = 0;
  bool _sheetExpanded = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _floor = ref.read(settingsProvider).defaultFloor;
    _camera.addListener(() {
      if (_cameraAnim != null) _tc.value = _cameraAnim!.value;
    });
  }

  @override
  void dispose() {
    _mc.dispose();
    _tc.dispose();
    _camera.dispose();
    super.dispose();
  }

  // ---- Camera -------------------------------------------------------------------------------

  void _animateTo(Matrix4 target) {
    if (ref.read(settingsProvider).reduceMotion) {
      _tc.value = target;
      return;
    }
    _cameraAnim = Matrix4Tween(begin: _tc.value, end: target).animate(CurvedAnimation(parent: _camera, curve: Curves.easeInOutCubic));
    _camera.forward(from: 0);
  }

  CampusGraph? get _graph => ref.read(campusProvider).valueOrNull;
  bool get _geo => _graph?.geo != null && !_show3d;

  void _fit(CampusGraph g, {bool animate = true}) {
    if (_geo) {
      if (_mapReady) _mc.fitCamera(CameraFit.bounds(bounds: campusBounds(g), padding: const EdgeInsets.fromLTRB(24, 140, 24, 100)));
      return;
    }
    if (_viewport.isEmpty) return;
    final canvas = g.bounds.size * kMapScale;
    final s = math.min(_viewport.width / canvas.width, (_viewport.height - 120) / canvas.height) * 0.95;
    final dx = (_viewport.width - canvas.width * s) / 2, dy = 70 + (_viewport.height - 120 - canvas.height * s) / 2;
    final m = Matrix4.identity()
      ..translateByDouble(dx, dy, 0, 1)
      ..scaleByDouble(s, s, 1, 1);
    animate ? _animateTo(m) : _tc.value = m;
  }

  void _focus(CampusGraph g, Offset meters, {double zoom = 2.2}) {
    if (_geo) {
      if (!_mapReady) return;
      final z = (16.9 + math.log(zoom) / math.ln2).clamp(15.0, 20.0);
      _mc.move(latLngOf(g.geo!, meters), z, offset: Offset(0, -_viewport.height * 0.12));
      return;
    }
    if (_viewport.isEmpty) return;
    final c = (meters - g.bounds.topLeft) * kMapScale;
    final target = Offset(_viewport.width / 2, _viewport.height * 0.38);
    final m = Matrix4.identity()
      ..translateByDouble(target.dx - c.dx * zoom, target.dy - c.dy * zoom, 0, 1)
      ..scaleByDouble(zoom, zoom, 1, 1);
    _animateTo(m);
  }

  void _zoomBy(double factor) {
    if (_geo) {
      if (_mapReady) _mc.move(_mc.camera.center, _mc.camera.zoom + math.log(factor) / math.ln2);
      return;
    }
    final center = Offset(_viewport.width / 2, _viewport.height / 2);
    final scene = _tc.toScene(center);
    final current = _tc.value.getMaxScaleOnAxis();
    final next = (current * factor).clamp(0.3, 6.0);
    final m = Matrix4.identity()
      ..translateByDouble(center.dx - scene.dx * next, center.dy - scene.dy * next, 0, 1)
      ..scaleByDouble(next, next, 1, 1);
    _animateTo(m);
  }

  // ---- Selection & routing -------------------------------------------------------------------

  /// Where routes start: your real position. If it isn't known yet, Solvio asks for it (GPS, a QR
  /// checkpoint or picking the place) rather than pretending you're at some default spot.
  /// With a live GPS fix, start from your exact spot on the path you're on (either end); otherwise from the
  /// known point (QR checkpoint or picked place).
  Map<String, double> _starts(CampusGraph g, String from) {
    final pos = ref.read(positionProvider);
    if (pos?.source == PositionSource.gps && pos?.point != null) {
      final s = RoutePlanner(g).startsAt(pos!.point!);
      if (s.isNotEmpty) return s;
    }
    return {from: 0};
  }

  Future<String?> _from(CampusGraph g) async {
    String? known() {
      final pos = ref.read(positionProvider);
      return pos != null && g.nodes.containsKey(pos.nodeId) ? pos.nodeId : null;
    }

    if (known() != null) return known();
    if (g.geo != null) {
      final gps = ref.read(gpsProvider.notifier);
      await gps.start();
      if (mounted && ref.read(gpsProvider).status == GpsStatus.starting || ref.read(gpsProvider).status == GpsStatus.live) {
        if (mounted) toast(context, 'Finding your location…');
        for (var i = 0; i < 40 && known() == null; i++) {
          final st = ref.read(gpsProvider).status;
          if (st != GpsStatus.starting && st != GpsStatus.live) break;
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
      if (known() != null) return known();
    }
    if (!mounted) return null;
    await showLocateSheet(context, ref);
    return known();
  }

  RoutePrefs _prefs(CampusGraph g) {
    final reports = ref.read(reportsProvider).valueOrNull ?? const [];
    final crowd = ref.read(crowdProvider).valueOrNull ?? CrowdLevels.empty;
    return RoutePrefs.from(ref.read(settingsProvider), blocked: g.blockedKeys(reports), crowd: crowd.buildings);
  }

  void _select(CampusGraph g, Poi p, {bool focus = true}) {
    haptic(ref);
    final n = p.nodeId == null ? null : g.nodes[p.nodeId];
    setState(() {
      _selected = p;
      if (n != null && !n.outdoor) _floor = n.floor;
    });
    if (focus && n != null) _focus(g, n.pos);
  }

  Future<void> _directions(CampusGraph g, Poi p) async {
    final to = p.nodeId;
    if (to == null) return;
    final from = await _from(g);
    if (from == null || !mounted) return;
    final settings = ref.read(settingsProvider);
    final preferred = settings.avoidStairs ? RouteMode.accessible : settings.defaultRoute;
    final planner = RoutePlanner(g);
    final alts = planner.alternativesMulti(_starts(g, from), planner.goalsFor(p), _prefs(g), preferred: preferred);
    if (alts.isEmpty) {
      _noRoute(g, p, from, planner);
      return;
    }
    _showRoute(g, p, alts);
  }

  /// Explains why there is no route, instead of a bare "not found", and offers what can be done.
  void _noRoute(CampusGraph g, Poi p, String from, RoutePlanner planner) {
    final settings = ref.read(settingsProvider);
    final base = _prefs(g);
    final stepFree = base.avoidStairs || base.avoidSteep;
    final withStairs = stepFree
        ? planner.alternativesMulti(_starts(g, from), planner.goalsFor(p),
            RoutePrefs(metersPerMinute: base.metersPerMinute, blocked: base.blocked, crowdByBuilding: base.crowdByBuilding),
            preferred: settings.defaultRoute)
        : const <PlannedRoute>[];
    final openAll = base.blocked.isEmpty
        ? const <PlannedRoute>[]
        : planner.alternativesMulti(_starts(g, from), planner.goalsFor(p),
            RoutePrefs(metersPerMinute: base.metersPerMinute, avoidStairs: base.avoidStairs, avoidSteep: base.avoidSteep, crowdByBuilding: base.crowdByBuilding),
            preferred: settings.defaultRoute);
    final reasons = <(IconData, String)>[
      if (stepFree && withStairs.isNotEmpty)
        (Icons.stairs_outlined, 'Step-free routes are on, and every way to ${p.name} has stairs or a steep slope right now (a lift may be out of order).'),
      if (openAll.isNotEmpty)
        (Icons.block, '${base.blocked.length == 1 ? 'A path' : '${base.blocked.length} paths'} on the way '
            '${base.blocked.length == 1 ? 'is' : 'are'} reported closed by the community. The route opens again when the report is cleared.'),
      if (withStairs.isEmpty && openAll.isEmpty)
        (Icons.link_off, "${p.name} isn't connected to the paths around you on the campus map yet. Ask your campus admin to add a walkway to it."),
      if (ref.read(positionProvider) == null)
        (Icons.my_location, 'Your position is unknown, so the route starts from the main entrance. Pick a start point or turn on location.'),
    ];
    showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text('No route to ${p.name}', style: ctx.text.titleLarge),
          const SizedBox(height: Space.sm),
          for (final r in reasons)
            Bleed(child: ListTile(contentPadding: tileInset, leading: Icon(r.$1), title: Text(r.$2))),
          const SizedBox(height: Space.sm),
          if (stepFree && withStairs.isNotEmpty)
            FilledButton.icon(
              icon: const Icon(Icons.stairs_outlined),
              label: const Text('Show the route with stairs'),
              onPressed: () {
                Navigator.pop(ctx);
                _showRoute(g, p, withStairs);
              },
            ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EmergencyScreen()));
            },
            child: const Text('Need help? Campus contacts'),
          ),
        ]));
  }

  void _showRoute(CampusGraph g, Poi p, List<PlannedRoute> alts) {
    rememberPlace(ref.read(apiProvider), p.id);
    final start = g.nodes[alts.first.nodeIds.first]!;
    setState(() {
      _destination = p;
      _selected = p;
      _alts = alts;
      _alt = 0;
      _sheetExpanded = false;
      _floor = start.outdoor ? _floor : start.floor;
    });
    _fitRoute(g, alts.first);
  }

  void _fitRoute(CampusGraph g, PlannedRoute r) {
    final pts = r.nodeIds.map((id) => g.nodes[id]!.pos).toList();
    if (_geo) {
      if (!_mapReady) return;
      final pos = ref.read(positionProvider)?.point;
      final all = [...pts, ?pos].map((m) => latLngOf(g.geo!, m)).toList();
      _mc.fitCamera(CameraFit.bounds(
        bounds: LatLngBounds.fromPoints(all),
        padding: EdgeInsets.fromLTRB(40, 150, 40, _viewport.height * 0.42),
        maxZoom: 19,
      ));
      return;
    }
    if (_viewport.isEmpty) return;
    final minX = pts.map((p) => p.dx).reduce(math.min), maxX = pts.map((p) => p.dx).reduce(math.max);
    final minY = pts.map((p) => p.dy).reduce(math.min), maxY = pts.map((p) => p.dy).reduce(math.max);
    final w = (maxX - minX + 30) * kMapScale, h = (maxY - minY + 30) * kMapScale;
    final zoom = math.min(_viewport.width / w, (_viewport.height * 0.5) / h).clamp(0.4, 3.0);
    _focus(g, Offset((minX + maxX) / 2, (minY + maxY) / 2), zoom: zoom);
  }

  void _clearRoute() => setState(() {
        _destination = null;
        _alts = const [];
        _selected = null;
      });

  Future<void> _start(CampusGraph g) async {
    final route = _alts[_alt];
    final dest = _destination!;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => NavigationScreen(route: route, destination: dest)));
  }

  // ---- Intents from other screens --------------------------------------------------------------

  void _handleIntent(CampusGraph g, MapIntent intent) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(mapIntentProvider.notifier).clear();
      Poi? poi = intent.poiId == null ? null : g.poiById[intent.poiId];
      if (poi == null && intent.nodeId != null) {
        poi = g.poiByNode[intent.nodeId];
        final n = g.nodes[intent.nodeId];
        if (poi == null && n != null) {
          setState(() => _floor = n.floor);
          _focus(g, n.pos);
          return;
        }
      }
      if (poi == null) return;
      _select(g, poi);
      if (intent.startNavigation) _directions(g, poi);
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final campus = ref.watch(campusProvider);
    return Scaffold(
      body: AsyncView(
        campus,
        onRetry: () => ref.invalidate(campusProvider),
        loading: const PageLoader(label: 'Opening the campus map…'),
        builder: (g) => _body(context, g),
      ),
    );
  }

  Widget _body(BuildContext context, CampusGraph g) {
    final intent = ref.watch(mapIntentProvider);
    if (intent != null) _handleIntent(g, intent);
    final settings = ref.watch(settingsProvider);
    final pos = ref.watch(positionProvider);
    final reports = ref.watch(reportsProvider).valueOrNull ?? const <LiveReport>[];
    final crowd = _layers.heat ? (ref.watch(crowdProvider).valueOrNull ?? CrowdLevels.empty) : CrowdLevels.empty;
    final route = _alts.isEmpty ? null : _alts[_alt];
    final floors = g.allFloors;
    if (!floors.contains(_floor) && floors.isNotEmpty) _floor = floors.first;

    // Only once the Map tab is actually on screen (tabs are built ahead of time in the background).
    if (g.geo != null && !_gpsStarted && TickerMode.valuesOf(context).enabled) {
      _gpsStarted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(gpsProvider.notifier).start());
    }
    final geoMap = g.geo != null && !_show3d;

    return LayoutBuilder(builder: (context, c) {
      _viewport = c.biggest;
      WidgetsBinding.instance.addPostFrameCallback((_) => _measureCovers());
      if (!_fitted) {
        _fitted = true;
        WidgetsBinding.instance.addPostFrameCallback((_) => _fit(g, animate: false));
      }
      final top = MediaQuery.of(context).padding.top;
      return Stack(children: [
        Positioned.fill(
          child: AnimatedSwitcher(
            duration: motion(context, ref, 350),
            child: _show3d && has3D(g)
                ? Campus3DView(
                    key: const ValueKey('3d-campus'),
                    graph: g,
                    route: route,
                    position: positionPoint(g, pos),
                    destinationPoiId: _destination?.id,
                    selectedPoiId: _selected?.id,
                    onTapPoi: (p) => _select(g, p, focus: false),
                  )
                : _show3d
                ? Container(
                    key: const ValueKey('3d'),
                    color: context.tones.mapGround,
                    padding: EdgeInsets.fromLTRB(16, top + 120, 16, route != null ? 260 : 100),
                    child: FloorStackView(
                      graph: g,
                      floor: _floor,
                      route: route,
                      position: pos,
                      building: _selected?.building == 'Outdoor' ? null : _selected?.building,
                      onPickFloor: (f) => setState(() {
                        _floor = f;
                        _show3d = false;
                      }),
                    ),
                  )
                : geoMap
                    ? GeoCampusMap(
                        key: const ValueKey('geo'),
                        graph: g,
                        controller: _mc,
                        floor: _floor,
                        route: route,
                        destinationPoiId: _destination?.id,
                        selectedPoiId: _selected?.id,
                        position: pos,
                        reports: reports,
                        onReady: () {
                          _mapReady = true;
                          if (route != null) _fitRoute(g, route);
                        },
                        onTapPoi: (p) => _select(g, p, focus: false),
                        onTapEmpty: () => setState(() => _selected = _destination),
                        onLongPressNode: (n) => _nodeActions(g, n),
                      )
                    : CampusMapView(
                    key: const ValueKey('2d'),
                    graph: g,
                    floor: _floor,
                    controller: _tc,
                    route: route,
                    destinationPoiId: _destination?.id,
                    selectedPoiId: _selected?.id,
                    position: pos,
                    crowd: crowd,
                    reports: reports,
                    layers: _layers,
                    reduceMotion: settings.reduceMotion,
                    obscured: _covered,
                    onTapPoi: (p) => _select(g, p, focus: false),
                    onTapEmpty: () => setState(() => _selected = _destination),
                    onLongPressNode: (n) => _nodeActions(g, n),
                  ),
          ),
        ),

        // ---- Search & nearby ---------------------------------------------------------------------
        Positioned(
          left: 12,
          right: 12,
          top: top + 10,
          child: Column(key: _topKey, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Material(
              elevation: 3,
              shadowColor: Colors.black26,
              borderRadius: BorderRadius.circular(Radii.pill),
              color: context.colors.surface,
              child: InkWell(
                borderRadius: BorderRadius.circular(Radii.pill),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SearchScreen(placesOnly: true))),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(MediaQuery.sizeOf(context).width < 840 ? 4 : 16, 4, 16, 4),
                  child: Row(children: [
                    if (MediaQuery.sizeOf(context).width < 840) const ShellMenuButton(),
                    Padding(padding: const EdgeInsets.symmetric(vertical: 9), child: Icon(Icons.search, color: context.colors.onSurfaceVariant)),
                    const SizedBox(width: Space.md),
                    Expanded(
                      child: Text('Search rooms, buildings, places',
                          style: context.text.bodyLarge?.copyWith(color: context.colors.onSurfaceVariant)),
                    ),
                    if (settings.avoidStairs) StatusBadge('Step-free', tone: Tone.info, icon: Icons.accessible),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: Space.sm),
            SizedBox(
              height: 38,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                for (final cat in nearbyCategories)
                  Padding(
                    padding: const EdgeInsets.only(right: Space.sm),
                    child: ActionChip(
                      avatar: Icon(cat.$2, size: 18),
                      label: Text(cat.$1),
                      elevation: 1,
                      shadowColor: Colors.black26,
                      onPressed: () => _nearby(g, cat.$1, cat.$3),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(right: Space.sm),
                  child: ActionChip(
                    avatar: const Icon(Icons.event_seat_outlined, size: 18),
                    label: const Text('Empty rooms'),
                    elevation: 1,
                    onPressed: () => _freeRooms(g),
                  ),
                ),
              ]),
            ),
          ]),
        ),

        // ---- Floor selector ------------------------------------------------------------------------
        if (floors.length > 1)
          Positioned(
            left: 12,
            top: top + 120,
            child: _FloorSwitcher(floors: floors, floor: _floor, onChanged: (f) => setState(() => _floor = f)),
          ),

        // ---- Floating controls ---------------------------------------------------------------------
        Positioned(
          right: 12,
          top: top + 120,
          child: Column(children: [
            _MapButton(icon: Icons.add, tooltip: 'Zoom in', onTap: () => _zoomBy(1.5)),
            _MapButton(icon: Icons.remove, tooltip: 'Zoom out', onTap: () => _zoomBy(1 / 1.5)),
            const SizedBox(height: Space.sm),
            _MapButton(
              icon: _show3d ? Icons.map_outlined : (has3D(g) ? Icons.view_in_ar_outlined : Icons.layers_outlined),
              tooltip: _show3d ? 'Flat map' : (has3D(g) ? '3D campus' : '3D floors'),
              selected: _show3d,
              onTap: () => setState(() {
                _show3d = !_show3d;
                if (!_show3d) _mapReady = false;
              }),
            ),
            _MapButton(icon: Icons.tune, tooltip: 'Map layers & legend', onTap: () => _layersSheet()),
            _MapButton(icon: Icons.zoom_out_map, tooltip: 'Whole campus', onTap: () => _fit(g)),
            const SizedBox(height: Space.sm),
            _MapButton(
              icon: pos == null || pos.stale ? Icons.location_searching : Icons.my_location,
              tooltip: pos == null ? 'Find my location' : 'Centre on me',
              highlight: true,
              onTap: () async {
                final n = pos == null ? null : g.nodes[pos.nodeId];
                if (n != null && !pos!.stale) {
                  setState(() => _floor = n.outdoor ? _floor : n.floor);
                  _focus(g, pos.point ?? n.pos, zoom: 2.6);
                  return;
                }
                if (g.geo != null) {
                  await ref.read(gpsProvider.notifier).start();
                  final st = ref.read(gpsProvider).status;
                  if (!context.mounted) return;
                  if (st == GpsStatus.starting || st == GpsStatus.live) {
                    toast(context, 'Finding your location…');
                    return;
                  }
                }
                if (context.mounted) await showLocateSheet(context, ref);
              },
              onLongPress: () => showLocateSheet(context, ref),
            ),
          ]),
        ),

        // ---- Position chip -------------------------------------------------------------------------
        if (route == null && _selected == null)
          Positioned(
            left: 12,
            bottom: 16,
            child: _PositionChip(graph: g, onTap: () => showLocateSheet(context, ref)),
          ),

        // ---- Bottom sheets -----------------------------------------------------------------------
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Readable(
            key: _sheetKey,
            maxWidth: 640,
            child: AnimatedSwitcher(
              duration: motion(context, ref, 260),
              transitionBuilder: (child, a) => SlideTransition(
                position: Tween(begin: const Offset(0, 0.3), end: Offset.zero).animate(a),
                child: FadeTransition(opacity: a, child: child),
              ),
              child: route != null
                  ? _routeSheet(context, g, route)
                  : _selected != null
                      ? _placeSheet(context, g, _selected!)
                      : const SizedBox.shrink(),
            ),
          ),
        ),
      ]);
    });
  }

  // ---- Sheets --------------------------------------------------------------------------------

  Widget _sheet(BuildContext context, {required Widget child, Key? key}) => Container(
        key: key,
        margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        decoration: BoxDecoration(
          color: context.colors.surface,
          borderRadius: BorderRadius.circular(Radii.lg + 2),
          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 16, offset: Offset(0, 4))],
        ),
        child: child,
      );

  Widget _placeSheet(BuildContext context, CampusGraph g, Poi p) {
    final style = PoiStyle.of(p.category);
    final favs = ((ref.watch(myPlacesProvider).valueOrNull?['favorites'] as List?) ?? const []).cast<String>();
    final fav = favs.contains(p.id);
    final crowd = ref.watch(crowdProvider).valueOrNull?.places[p.id];
    return _sheet(
      context,
      key: ValueKey('place-${p.id}'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.sm, Space.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            IconTile(style.icon, color: style.color, size: 44),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name, style: context.text.titleLarge),
                const SizedBox(height: 2),
                Text(p.locationLine, style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant)),
              ]),
            ),
            IconButton(
              tooltip: fav ? 'Remove from saved' : 'Save place',
              icon: Icon(fav ? Icons.bookmark : Icons.bookmark_outline, color: fav ? context.tones.accent : null),
              onPressed: () => guard(context, () async {
                await ref.act((api) => api.put('/me/places/favorites/${p.id}', {'favorite': !fav}), refresh: ['/me/places']);
                ref.invalidate(myPlacesProvider);
              }),
            ),
            IconButton(tooltip: 'Close', icon: const Icon(Icons.close), onPressed: () => setState(() => _selected = null)),
          ]),
          const SizedBox(height: Space.sm),
          Wrap(spacing: 6, runSpacing: 6, children: [
            StatusBadge(style.label, tone: Tone.neutral),
            if (p.openingHours != null) StatusBadge(p.openingHours!, icon: Icons.schedule, tone: Tone.info),
            if (p.capacity != null) StatusBadge('${p.capacity} seats', tone: Tone.neutral),
            if (p.accessibleEntrance) const StatusBadge('Step-free entrance', icon: Icons.accessible, tone: Tone.success),
            if (p.accessibleRestroom) const StatusBadge('Accessible restroom', icon: Icons.accessible, tone: Tone.success),
            if (crowd != null && crowd > 0.6) const StatusBadge('Busy now', tone: Tone.warning),
            if (p.maintenanceNote != null) StatusBadge(p.maintenanceNote!, tone: Tone.warning),
          ]),
          if (p.description != null) ...[
            const SizedBox(height: Space.sm),
            Text(p.description!, style: context.text.bodyMedium),
          ],
          const SizedBox(height: Space.lg),
          Row(children: [
            Expanded(child: PrimaryButton(label: 'Directions', icon: Icons.directions_walk, onPressed: () async => _directions(g, p))),
            const SizedBox(width: Space.sm),
            PopupMenuButton<String>(
              tooltip: 'More',
              icon: const Icon(Icons.more_horiz),
              onSelected: (v) async {
                if (v == 'here' && p.nodeId != null) {
                  ref.read(positionProvider.notifier).set(p.nodeId!, PositionSource.manual);
                  toast(context, "Got it — you're at ${p.name}");
                } else if (v == 'crowded' || v == 'full') {
                  await guard(context, () => ref.read(reportsProvider.notifier).report(v, p.id),
                      success: 'Thanks — others will see this for the next 45 minutes.');
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'here', child: ListTile(leading: Icon(Icons.my_location), title: Text("I'm here"))),
                PopupMenuItem(value: 'crowded', child: ListTile(leading: Icon(Icons.groups_outlined), title: Text('Report: crowded'))),
                PopupMenuItem(value: 'full', child: ListTile(leading: Icon(Icons.do_not_disturb_on_outlined), title: Text('Report: full'))),
              ],
            ),
          ]),
        ]),
      ),
    );
  }

  Widget _routeSheet(BuildContext context, CampusGraph g, PlannedRoute r) {
    final dest = _destination!;
    final start = g.nodes[r.nodeIds.first]!;
    final pos = ref.watch(positionProvider);
    final eta = DateTime.now().add(Duration(seconds: r.seconds));
    return _sheet(
      context,
      key: const ValueKey('route'),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: _viewport.height * 0.62),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.sm, Space.lg),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('To ${dest.name}', style: context.text.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(
                    'From ${g.poiByNode[start.id]?.name ?? start.label}${pos == null ? ' (set your location for better routes)' : ''}',
                    style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ]),
              ),
              IconButton(
                tooltip: 'Change start',
                icon: const Icon(Icons.edit_location_alt_outlined),
                onPressed: () async {
                  await showLocateSheet(context, ref);
                  if (mounted) _directions(g, dest);
                },
              ),
              IconButton(tooltip: 'End', icon: const Icon(Icons.close), onPressed: _clearRoute),
            ]),
            const SizedBox(height: Space.sm),
            SizedBox(
              height: 84,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _alts.length,
                separatorBuilder: (_, _) => const SizedBox(width: Space.sm),
                itemBuilder: (_, i) {
                  final a = _alts[i];
                  final sel = i == _alt;
                  return InkWell(
                    borderRadius: BorderRadius.circular(Radii.md),
                    onTap: () {
                      haptic(ref);
                      setState(() => _alt = i);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: 150,
                      padding: const EdgeInsets.all(Space.md),
                      decoration: BoxDecoration(
                        color: sel ? context.colors.primary.withValues(alpha: context.isDark ? 0.22 : 0.08) : context.colors.surface,
                        borderRadius: BorderRadius.circular(Radii.md),
                        border: Border.all(color: sel ? context.colors.primary : context.colors.outlineVariant, width: sel ? 1.6 : 1),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(a.mode.label, style: context.text.labelMedium?.copyWith(color: context.colors.onSurfaceVariant)),
                        const SizedBox(height: 2),
                        Text('${a.minutes} min', style: context.text.titleLarge),
                        Text(
                          '${Fmt.meters(a.meters)} · ${a.floorChanges == 0 ? 'same floor' : '${a.floorChanges} floor${a.floorChanges == 1 ? '' : 's'}'}',
                          style: context.text.labelSmall?.copyWith(color: context.colors.onSurfaceVariant),
                        ),
                      ]),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: Space.md),
            Wrap(spacing: 6, runSpacing: 6, children: [
              StatusBadge('Arrive ${Fmt.time(eta)}', icon: Icons.schedule, tone: Tone.primary),
              if (r.stepFree)
                const StatusBadge('Step-free', icon: Icons.accessible, tone: Tone.success)
              else
                const StatusBadge('Uses stairs', icon: Icons.stairs_outlined, tone: Tone.neutral),
              StatusBadge(r.outdoorMeters == 0 ? 'Fully indoors' : '${Fmt.meters(r.outdoorMeters)} outside',
                  icon: r.outdoorMeters == 0 ? Icons.roofing : Icons.wb_cloudy_outlined, tone: Tone.neutral),
            ]),
            for (final w in r.warnings)
              Padding(
                padding: const EdgeInsets.only(top: Space.sm),
                child: Row(children: [
                  Icon(Icons.warning_amber_rounded, size: 18, color: context.tones.warning),
                  const SizedBox(width: Space.sm),
                  Expanded(child: Text(w, style: context.text.bodySmall)),
                ]),
              ),
            const SizedBox(height: Space.md),
            InkWell(
              onTap: () => setState(() => _sheetExpanded = !_sheetExpanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.xs),
                child: Row(children: [
                  Text('${r.steps.length} steps', style: context.text.labelLarge),
                  const Spacer(),
                  AnimatedRotation(
                    turns: _sheetExpanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(Icons.expand_more),
                  ),
                ]),
              ),
            ),
            AnimatedCrossFade(
              duration: motion(context, ref, 220),
              crossFadeState: _sheetExpanded ? CrossFadeState.showSecond : CrossFadeState.showFirst,
              firstChild: const SizedBox(width: double.infinity),
              secondChild: Column(children: [
                for (var i = 0; i < r.steps.length; i++)
                  Bleed(child: ListTile(
                    dense: true,
                    contentPadding: tileInset,
                    leading: Icon(stepIcon(r.steps[i].kind), color: context.colors.primary),
                    title: Text(r.steps[i].text),
                    subtitle: Text(floorName(r.steps[i].floor)),
                    onTap: () => setState(() => _floor = r.steps[i].floor),
                    trailing: r.steps[i].kind == StepKind.walk || r.steps[i].kind == StepKind.outside
                        ? IconButton(
                            tooltip: 'Report this path as blocked',
                            icon: const Icon(Icons.report_outlined, size: 20),
                            onPressed: () => _reportBlocked(r, i),
                          )
                        : null,
                  )),
              ]),
            ),
            const SizedBox(height: Space.md),
            Row(children: [
              Expanded(child: PrimaryButton(label: 'Start', icon: Icons.navigation_outlined, onPressed: () => _start(g))),
              const SizedBox(width: Space.sm),
              IconButton.outlined(
                tooltip: 'Save route',
                icon: const Icon(Icons.bookmark_add_outlined),
                onPressed: () => guard(context, () async {
                  await ref.act(
                      (api) => api.post('/me/routes', {
                            'name': 'To ${dest.name}',
                            'fromNodeId': r.nodeIds.first,
                            'toPoiId': dest.id,
                            'mode': r.mode.name,
                          }),
                      refresh: ['/me/places']);
                }, success: 'Route saved'),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  Future<void> _reportBlocked(PlannedRoute r, int stepIndex) async {
    final s = r.steps[stepIndex];
    final e = r.edges[s.startIndex.clamp(0, r.edges.length - 1)];
    final ok = await confirm(context,
        title: 'Report path as blocked?',
        message: 'Routes will avoid it once another person confirms. Reports expire after a few hours.',
        action: 'Report');
    if (!ok || !mounted) return;
    await guard(context, () => ref.read(reportsProvider.notifier).report('pathBlocked', '${e.fromId}|${e.toId}'),
        success: 'Reported. Thanks for helping everyone.');
  }

  void _nodeActions(CampusGraph g, NavNode n) {
    showAppSheet(context, builder: (ctx) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(g.poiByNode[n.id]?.name ?? n.label, style: ctx.text.titleMedium),
        Text('${n.building} · ${floorName(n.floor)}', style: ctx.text.bodySmall),
        const SizedBox(height: Space.md),
        ListTile(
          leading: const Icon(Icons.my_location),
          title: const Text("I'm here"),
          onTap: () {
            ref.read(positionProvider.notifier).set(n.id, PositionSource.manual);
            Navigator.pop(ctx);
          },
        ),
        if (n.kind == NodeKind.elevator)
          ListTile(
            leading: Icon(Icons.elevator_outlined, color: ctx.tones.danger),
            title: const Text('Report this lift as not working'),
            onTap: () async {
              Navigator.pop(ctx);
              await guard(context, () => ref.read(reportsProvider.notifier).report('elevatorBroken', n.id),
                  success: 'Reported. Step-free routes will avoid it once confirmed.');
            },
          ),
      ]);
    });
  }

  Future<void> _nearby(CampusGraph g, String title, List<PoiCategory> cats) async {
    final from = await _from(g);
    if (from == null || !mounted) return;
    final planner = RoutePlanner(g);
    final prefs = _prefs(g);
    final mode = ref.read(settingsProvider).avoidStairs ? RouteMode.accessible : RouteMode.fastest;
    final results = <(Poi, PlannedRoute)>[];
    for (final p in g.pois.where((p) => cats.contains(p.category) && p.nodeId != null)) {
      if (cats.contains(PoiCategory.restroom) && ref.read(settingsProvider).needsAccessibleRestroom && !p.accessibleRestroom) continue;
      final r = planner.planMulti(_starts(g, from), planner.goalsFor(p), mode, prefs);
      if (r != null) results.add((p, r));
    }
    results.sort((a, b) => a.$2.seconds.compareTo(b.$2.seconds));
    showAppSheet(context, builder: (ctx) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$title nearby', style: ctx.text.titleLarge),
        Text('Sorted by walking time from where you are.',
            style: ctx.text.bodySmall?.copyWith(color: ctx.colors.onSurfaceVariant)),
        const SizedBox(height: Space.md),
        if (results.isEmpty) const EmptyState(icon: Icons.search_off, title: 'Nothing found', compact: true),
        for (final (p, r) in results.take(12))
          Bleed(child: ListTile(
            contentPadding: tileInset,
            leading: IconTile(PoiStyle.of(p.category).icon, color: PoiStyle.of(p.category).color),
            title: Text(p.name),
            subtitle: Text('${p.locationLine}${p.openingHours != null ? ' · ${p.openingHours}' : ''}'),
            trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('${r.minutes} min', style: ctx.text.labelLarge),
              Text(Fmt.meters(r.meters), style: ctx.text.labelSmall),
            ]),
            onTap: () {
              Navigator.pop(ctx);
              _select(g, p);
              _directions(g, p);
            },
          )),
      ]);
    });
  }

  void _freeRooms(CampusGraph g) {
    showAppSheet(context, builder: (ctx) => Consumer(builder: (ctx, ref, _) {
          final rooms = ref.watch(getJson('/campus/free-rooms?minutes=60'));
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Empty rooms & study spaces', style: ctx.text.titleLarge),
            Text('No class scheduled here for at least the next hour.', style: ctx.text.bodySmall),
            const SizedBox(height: Space.md),
            AsyncView(rooms, compact: true, builder: (data) {
              final list = asJsonList(data);
              if (list.isEmpty) return const EmptyState(icon: Icons.event_busy, title: 'Every room is in use right now', compact: true);
              return Column(children: [
                for (final r in list.take(15))
                  Bleed(child: ListTile(
                    contentPadding: tileInset,
                    leading: IconTile(r.b('studySpace') ? Icons.menu_book_outlined : Icons.meeting_room_outlined),
                    title: Text(r.s('name')),
                    subtitle: Text('${r.s('building')} · ${floorName(r.i('floor'))}${r['capacity'] != null ? ' · ${r.i('capacity')} seats' : ''}'),
                    trailing: Text(r.so('freeUntil') == null ? 'Free all day' : 'Free until ${Fmt.hm(r.so('freeUntil'))}',
                        style: ctx.text.labelMedium),
                    onTap: () {
                      Navigator.pop(ctx);
                      final p = g.poiById[r.s('poiId')];
                      if (p != null) _select(g, p);
                    },
                  )),
              ]);
            }),
          ]);
        }));
  }

  void _layersSheet() {
    showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
          void set(MapLayers l) {
            setState(() => _layers = l);
            setSheet(() {});
          }

          final s = ref.read(settingsProvider);
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Map layers', style: ctx.text.titleLarge),
            Bleed(child: SwitchListTile(
              contentPadding: tileInset,
              title: const Text('How busy it is'),
              subtitle: const Text('Live from anonymous check-ins, reports and timetables'),
              value: _layers.heat,
              onChanged: (v) => set(_layers.copyWith(heat: v)),
            )),
            Bleed(child: SwitchListTile(
              contentPadding: tileInset,
              title: const Text('Place labels'),
              value: _layers.labels,
              onChanged: (v) => set(_layers.copyWith(labels: v)),
            )),
            Bleed(child: SwitchListTile(
              contentPadding: tileInset,
              title: const Text('Live reports'),
              subtitle: const Text('Blocked paths and lifts out of service'),
              value: _layers.reports,
              onChanged: (v) => set(_layers.copyWith(reports: v)),
            )),
            Bleed(child: SwitchListTile(
              contentPadding: tileInset,
              title: const Text('Step-free routes'),
              subtitle: const Text('Avoid stairs everywhere'),
              value: s.avoidStairs,
              onChanged: (v) {
                ref.read(settingsProvider.notifier).update((x) => x.copyWith(avoidStairs: v));
                setSheet(() {});
              },
            )),
            const SizedBox(height: Space.md),
            Text('Legend', style: ctx.text.titleSmall),
            const SizedBox(height: Space.sm),
            Wrap(spacing: 14, runSpacing: 10, children: [
              _legend(ctx, Icon(Icons.circle, size: 12, color: ctx.tones.info), 'You'),
              _legend(ctx, Icon(Icons.place, size: 16, color: ctx.tones.accent), 'Destination'),
              _legend(ctx, Container(width: 20, height: 5, color: ctx.colors.primary), 'Route'),
              _legend(ctx, Container(width: 20, height: 5, color: ctx.colors.primary.withValues(alpha: 0.3)), 'Route on another floor'),
              _legend(ctx, Icon(Icons.elevator_outlined, size: 16, color: ctx.colors.onSurfaceVariant), 'Lift'),
              _legend(ctx, Icon(Icons.stairs_outlined, size: 16, color: ctx.colors.onSurfaceVariant), 'Stairs'),
              _legend(ctx, Container(width: 20, height: 5, color: ctx.tones.warning.withValues(alpha: 0.5)), 'Steep slope'),
              _legend(ctx, Icon(Icons.block, size: 16, color: ctx.tones.danger), 'Blocked'),
            ]),
            const SizedBox(height: Space.lg),
            Text('Places', style: ctx.text.titleSmall),
            const SizedBox(height: Space.sm),
            Wrap(spacing: 14, runSpacing: 10, children: [
              for (final c in PoiCategory.values.where((c) => c != PoiCategory.block))
                _legend(ctx, Icon(PoiStyle.of(c).icon, size: 16, color: PoiStyle.of(c).color), PoiStyle.of(c).label),
            ]),
          ]);
        }));
  }

  Widget _legend(BuildContext ctx, Widget swatch, String label) =>
      Row(mainAxisSize: MainAxisSize.min, children: [swatch, const SizedBox(width: 6), Text(label, style: ctx.text.bodySmall)]);
}

IconData stepIcon(StepKind k) => switch (k) {
      StepKind.start => Icons.trip_origin,
      StepKind.walk => Icons.straight,
      StepKind.outside => Icons.park_outlined,
      StepKind.enter => Icons.login,
      StepKind.exit => Icons.logout,
      StepKind.elevator => Icons.elevator_outlined,
      StepKind.stairs => Icons.stairs_outlined,
      StepKind.ramp => Icons.accessible_forward,
      StepKind.arrive => Icons.flag_outlined,
    };

class _MapButton extends StatelessWidget {
  const _MapButton({required this.icon, required this.tooltip, required this.onTap, this.onLongPress, this.selected = false, this.highlight = false});

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selected, highlight;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: selected ? context.colors.primary : context.colors.surface,
          elevation: 2,
          shadowColor: Colors.black26,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md)),
          child: InkWell(
            borderRadius: BorderRadius.circular(Radii.md),
            onTap: onTap,
            onLongPress: onLongPress,
            child: SizedBox(
              width: 46,
              height: 46,
              child: Icon(icon,
                  color: selected ? context.colors.onPrimary : (highlight ? context.colors.primary : context.colors.onSurface)),
            ),
          ),
        ),
      ),
    );
  }
}

class _FloorSwitcher extends StatelessWidget {
  const _FloorSwitcher({required this.floors, required this.floor, required this.onChanged});

  final List<int> floors;
  final int floor;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.colors.surface,
      elevation: 2,
      shadowColor: Colors.black26,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md)),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Column(children: [
          for (final f in floors.reversed)
            Semantics(
              selected: f == floor,
              button: true,
              label: floorName(f),
              child: InkWell(
                borderRadius: BorderRadius.circular(Radii.sm),
                onTap: () => onChanged(f),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: f == floor ? context.colors.primary : Colors.transparent,
                    borderRadius: BorderRadius.circular(Radii.sm),
                  ),
                  child: Text(floorShort(f),
                      style: context.text.labelLarge?.copyWith(color: f == floor ? context.colors.onPrimary : context.colors.onSurface)),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

class _PositionChip extends ConsumerWidget {
  const _PositionChip({required this.graph, required this.onTap});

  final CampusGraph graph;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pos = ref.watch(positionProvider);
    final gps = ref.watch(gpsProvider);
    final name = pos == null ? null : (graph.poiByNode[pos.nodeId]?.name ?? graph.nodes[pos.nodeId]?.label);
    final tone = pos == null
        ? (gps.status == GpsStatus.starting ? Tone.info : Tone.neutral)
        : (pos.stale ? Tone.warning : (pos.source == PositionSource.gps && (pos.accuracy ?? 99) > 30 ? Tone.warning : Tone.success));
    final far = pos?.point != null && graph.nodes[pos!.nodeId] != null ? (graph.nodes[pos.nodeId]!.pos - pos.point!).distance : 0.0;
    final String text;
    if (pos == null) {
      text = graph.geo == null || gps.status == GpsStatus.off ? 'Location not set · tap to locate' : gps.message;
    } else if (pos.source == PositionSource.gps) {
      text = far > 300
          ? '${Fmt.meters(far)} from campus · ±${pos.accuracyMeters} m'
          : 'Live · near ${name ?? 'you'} · ±${pos.accuracyMeters} m';
    } else {
      text = '$name · ${pos.source.label.toLowerCase()} · ±${pos.accuracyMeters} m';
    }
    return Material(
      color: context.colors.surface,
      elevation: 2,
      shadowColor: Colors.black26,
      borderRadius: BorderRadius.circular(Radii.pill),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.pill),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(pos == null ? Icons.location_off_outlined : Icons.my_location, size: 18, color: tone.of(context)),
            const SizedBox(width: Space.sm),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 230),
              child: Text(
                text,
                style: context.text.labelLarge,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
