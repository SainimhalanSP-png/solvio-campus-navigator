import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart' show Offset;

import '../core/api.dart';
import '../core/connectivity.dart';
import '../core/data.dart';
import '../core/session.dart';
import 'gps_filter.dart';
import 'graph.dart';

/// Campus map + places. Cached on the device (Settings → "Keep campus map offline") so navigation works
/// without a connection; the cache is replaced whenever the server answers.
final campusProvider = FutureProvider<CampusGraph>((ref) async {
  final session = ref.watch(sessionProvider);
  final api = ref.watch(apiProvider);
  final prefs = ref.read(prefsProvider);
  final key = 'campus_cache_${session?.institution['id'] ?? 'none'}';
  try {
    final results = await Future.wait([api.get('/campus/graph'), api.get('/campus/pois')]);
    final graph = (results[0] as Map).cast<String, dynamic>();
    final pois = asJsonList(results[1]);
    if (ref.read(settingsProvider).keepOfflineMap) {
      prefs.setString(key, jsonEncode({'graph': graph, 'pois': pois, 'savedAt': DateTime.now().toIso8601String()}));
    }
    Future.microtask(() => ref.read(campusSourceProvider.notifier).state = const CampusSource(DataSource.live));
    return CampusGraph(graph, pois.map(Poi.fromJson).toList());
  } on ApiException catch (e) {
    final cached = prefs.getString(key);
    if (cached == null || e.unauthorized) rethrow;
    final j = jsonDecode(cached) as Map<String, dynamic>;
    final saved = DateTime.tryParse(j['savedAt'] as String? ?? '');
    Future.microtask(() => ref.read(campusSourceProvider.notifier).state = CampusSource(DataSource.device, saved));
    return CampusGraph((j['graph'] as Map).cast<String, dynamic>(), asJsonList(j['pois']).map(Poi.fromJson).toList());
  }
});

// ---------------------------------------------------------------------------------------------
// Live community reports (blocked corridors, broken elevators, crowded places)
// ---------------------------------------------------------------------------------------------

class ReportsNotifier extends AsyncNotifier<List<LiveReport>> {
  StreamSubscription? _sub;

  @override
  Future<List<LiveReport>> build() async {
    final rt = ref.watch(realtimeProvider);
    _sub?.cancel();
    _sub = rt.events.listen((e) {
      final current = state.valueOrNull ?? const <LiveReport>[];
      if (e.type == 'UPSERT' && e.data['report'] is Map) {
        final r = LiveReport.fromJson((e.data['report'] as Map).cast<String, dynamic>());
        state = AsyncData([r, ...current.where((x) => x.id != r.id)]);
      } else if (e.type == 'REMOVE') {
        state = AsyncData(current.where((x) => x.id != e.data['reportId']).toList());
      } else if (e.type == 'MAP_CHANGED') {
        ref.invalidate(campusProvider);
      }
    });
    ref.onDispose(() => _sub?.cancel());
    final list = asJsonList(await ref.read(apiProvider).get('/campus/reports'));
    return list.map(LiveReport.fromJson).toList();
  }

  Future<void> report(String kind, String targetId, {String? note}) async {
    final res = await ref.read(apiProvider).post('/campus/reports', {'kind': kind, 'targetId': targetId, 'note': note}) as Json;
    final r = LiveReport.fromJson(res);
    state = AsyncData([r, ...(state.valueOrNull ?? const <LiveReport>[]).where((x) => x.id != r.id)]);
  }

  Future<void> confirm(String id) async {
    final res = await ref.read(apiProvider).post('/campus/reports/$id/confirm') as Json;
    final r = LiveReport.fromJson(res);
    state = AsyncData((state.valueOrNull ?? const <LiveReport>[]).map((x) => x.id == id ? r : x).toList());
  }

  Future<void> resolve(String id) async {
    await ref.read(apiProvider).post('/campus/reports/$id/resolve');
    state = AsyncData((state.valueOrNull ?? const <LiveReport>[]).where((x) => x.id != id).toList());
  }
}

final reportsProvider = AsyncNotifierProvider<ReportsNotifier, List<LiveReport>>(ReportsNotifier.new);

/// Crowd level per building (0..1) and per place, refreshed every two minutes while watched.
class CrowdLevels {
  final Map<String, double> buildings;
  final Map<String, double> places;
  final Map<String, int> checkIns;
  const CrowdLevels(this.buildings, this.places, this.checkIns);
  static const empty = CrowdLevels({}, {}, {});
}

final crowdProvider = StreamProvider.autoDispose<CrowdLevels>((ref) async* {
  final api = ref.watch(apiProvider);
  while (true) {
    try {
      final j = await api.get('/campus/heatmap') as Json;
      yield CrowdLevels(
        {for (final b in j.l('buildings')) b.s('building'): b.d('level')},
        {for (final p in j.l('places')) p.s('poiId'): p.d('level')},
        {for (final b in j.l('buildings')) b.s('building'): b.i('checkIns')},
      );
    } catch (_) {
      yield CrowdLevels.empty;
    }
    await Future<void>.delayed(const Duration(minutes: 2));
  }
});

// ---------------------------------------------------------------------------------------------
// "Where am I": live GPS outdoors, QR checkpoints indoors
// ---------------------------------------------------------------------------------------------

/// Where the current position came from. Outdoors it's the phone's live GPS. Inside buildings GPS can be
/// tens of metres off, so a scanned QR checkpoint (exact) or a place you picked yourself takes over.
/// Nothing is ever guessed: with none of these, the position is simply unknown.
enum PositionSource { gps, qr, manual }

extension PositionSourceX on PositionSource {
  String get label => switch (this) {
        PositionSource.gps => 'Live GPS',
        PositionSource.qr => 'Scanned checkpoint',
        PositionSource.manual => 'Set by you',
      };
}

class MyPosition {
  /// The walkable point nearest to you, used as the start of routes.
  final String nodeId;
  final PositionSource source;
  final DateTime at;

  /// GPS only: exactly where the phone is (plan metres), how sure it is, and which way it's moving.
  final Offset? point;
  final double? accuracy;
  final double? heading;

  const MyPosition(this.nodeId, this.source, this.at, {this.point, this.accuracy, this.heading});

  int get accuracyMeters => switch (source) {
        PositionSource.gps => (accuracy ?? 30).round(),
        PositionSource.qr => 3,
        PositionSource.manual => 10,
      };

  /// GPS is live (a fix every second or so); a scan or a manual pick goes stale as you walk on.
  bool get stale => DateTime.now().difference(at) > (source == PositionSource.gps ? const Duration(seconds: 30) : const Duration(minutes: 20));
}

class PositionNotifier extends Notifier<MyPosition?> {
  static const _key = 'my_position';

  @override
  MyPosition? build() {
    final raw = ref.read(prefsProvider).getString(_key);
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final source = PositionSource.values.byName(j['source'] as String);
      if (source == PositionSource.gps) return null;
      return MyPosition(j['nodeId'] as String, source, DateTime.parse(j['at'] as String));
    } catch (_) {
      return null;
    }
  }

  void set(String nodeId, PositionSource source) {
    state = MyPosition(nodeId, source, DateTime.now());
    ref.read(prefsProvider).setString(_key, jsonEncode({'nodeId': nodeId, 'source': source.name, 'at': state!.at.toIso8601String()}));
    if (source == PositionSource.manual && ref.read(settingsProvider).sharePresence) {
      ref.read(apiProvider).post('/campus/presence', {'nodeId': nodeId}).catchError((_) => null);
    }
  }

  /// A GPS fix. Never stored or sent anywhere: it lives only in memory on this device.
  void gps(String nodeId, Offset point, double accuracy, double? heading) {
    final cur = state;
    // A recent QR scan or manual pick beats a weak GPS fix (typically indoors).
    if (cur != null && cur.source != PositionSource.gps && !cur.stale && accuracy > 15) return;
    state = MyPosition(nodeId, PositionSource.gps, DateTime.now(), point: point, accuracy: accuracy, heading: heading);
  }

  /// Resolves a scanned QR payload ("solvio://checkpoint/CODE" or the printed code).
  Future<Json> scan(String code) async {
    final res = await ref.read(apiProvider).post('/campus/checkpoints/scan', {'code': code}) as Json;
    set(res.s('nodeId'), PositionSource.qr);
    return res;
  }

  void clear() {
    state = null;
    ref.read(prefsProvider).remove(_key);
  }
}

// ---------------------------------------------------------------------------------------------
// Live GPS
// ---------------------------------------------------------------------------------------------

enum GpsStatus { off, starting, live, denied, deniedForever, serviceOff, unavailable }

class GpsState {
  final GpsStatus status;
  final Position? fix;
  const GpsState(this.status, [this.fix]);

  String get message => switch (status) {
        GpsStatus.off => 'Location is off',
        GpsStatus.starting => 'Finding you…',
        GpsStatus.live => fix == null ? 'Finding you…' : 'Live · ±${fix!.accuracy.round()} m',
        GpsStatus.denied => 'Location permission not given',
        GpsStatus.deniedForever => 'Location is blocked for Solvio in your phone settings',
        GpsStatus.serviceOff => "Your phone's location is turned off",
        GpsStatus.unavailable => "Location isn't available on this device",
      };
}

/// Follows the device's real position (about once a second while moving) and keeps [positionProvider]
/// pointed at the nearest walkable spot on the campus map.
class GpsNotifier extends Notifier<GpsState> {
  StreamSubscription<Position>? _sub;
  final _filter = GpsFilter();

  @override
  GpsState build() {
    ref.onDispose(() => _sub?.cancel());
    return const GpsState(GpsStatus.off);
  }

  bool get running => _sub != null;

  Future<void> start() async {
    if (_sub != null) return;
    state = const GpsState(GpsStatus.starting);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        state = const GpsState(GpsStatus.serviceOff);
        return;
      }
      var p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
      if (p == LocationPermission.denied) {
        state = const GpsState(GpsStatus.denied);
        return;
      }
      if (p == LocationPermission.deniedForever) {
        state = const GpsState(GpsStatus.deniedForever);
        return;
      }
      final LocationSettings settings = !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? AndroidSettings(accuracy: LocationAccuracy.best, distanceFilter: 1, intervalDuration: const Duration(seconds: 1))
          : const LocationSettings(accuracy: LocationAccuracy.best, distanceFilter: 1);
      _sub = Geolocator.getPositionStream(locationSettings: settings).listen(_onFix, onError: (Object e) {
        _sub?.cancel();
        _sub = null;
        state = GpsState(e is PermissionDeniedException ? GpsStatus.denied : GpsStatus.unavailable);
      });
    } catch (_) {
      state = const GpsState(GpsStatus.unavailable);
    }
  }

  void stop() {
    _sub?.cancel();
    _sub = null;
    _filter.reset();
    state = const GpsState(GpsStatus.off);
  }

  Future<void> openSettings() async {
    if (state.status == GpsStatus.serviceOff) {
      await Geolocator.openLocationSettings();
    } else {
      await Geolocator.openAppSettings();
    }
  }

  void _onFix(Position p) {
    state = GpsState(GpsStatus.live, p);
    final g = ref.read(campusProvider).valueOrNull;
    final geo = g?.geo;
    if (g == null || geo == null) return;
    // Smooth the raw fix (Kalman filter, outlier rejection) before using it anywhere.
    final m = _filter.update(geo.toMeters(p.latitude, p.longitude), accuracy: p.accuracy, at: p.timestamp);
    final n = g.nearestNode(m, floor: 0);
    if (n == null) return;
    final heading = p.speed > 0.6 && p.heading >= 0 ? p.heading : _filter.heading;
    ref.read(positionProvider.notifier).gps(n.id, m, p.accuracy, heading);
  }
}

final gpsProvider = NotifierProvider<GpsNotifier, GpsState>(GpsNotifier.new);

final positionProvider = NotifierProvider<PositionNotifier, MyPosition?>(PositionNotifier.new);

/// Saved places: favourites, recents, saved routes, recent searches.
final myPlacesProvider = FutureProvider.autoDispose<Json>((ref) async {
  final j = await ref.watch(getJson('/me/places').future);
  return (j as Map).cast<String, dynamic>();
});

/// What the map should show next (set from anywhere: "Navigate to room", search results, notifications).
class MapIntent {
  final String? poiId;
  final String? nodeId;
  final bool startNavigation;
  final int nonce;
  const MapIntent({this.poiId, this.nodeId, this.startNavigation = false, this.nonce = 0});
}

class MapIntentNotifier extends Notifier<MapIntent?> {
  int _n = 0;
  @override
  MapIntent? build() => null;
  void show({String? poiId, String? nodeId, bool navigate = false}) =>
      state = MapIntent(poiId: poiId, nodeId: nodeId, startNavigation: navigate, nonce: ++_n);
  void clear() => state = null;
}

final mapIntentProvider = NotifierProvider<MapIntentNotifier, MapIntent?>(MapIntentNotifier.new);

/// Remember a destination (recents) — fire-and-forget.
void rememberPlace(ApiClient api, String poiId) {
  api.post('/me/places/recents/$poiId').catchError((_) => null);
}
