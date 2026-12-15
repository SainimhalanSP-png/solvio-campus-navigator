import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'api.dart';
import 'connectivity.dart';
import 'session.dart';

/// Generic cached GET: `ref.watch(getJson('/student/dashboard'))`. Screens invalidate it after a change,
/// and realtime events invalidate the affected paths automatically.
final getJson = FutureProvider.autoDispose.family<dynamic, String>((ref, path) async {
  ref.watch(sessionProvider.select((s) => s?.token));
  final link = ref.keepAlive();
  // Keep results briefly so tab switches feel instant, then let them go.
  final timer = Timer(const Duration(minutes: 3), link.close);
  ref.onDispose(timer.cancel);
  try {
    return await ref.watch(apiProvider).get(path);
  } catch (_) {
    // If it failed because the server couldn't be reached, load again by itself as soon as it
    // answers. (Other errors leave "reachable" alone, so this never fires for them.)
    ref.listen<bool>(serverStatusProvider.select((s) => s.reachable), (was, now) {
      if (now && was == false) ref.invalidateSelf();
    });
    rethrow;
  }
});

/// Small helper for screens: run a mutation, refresh affected paths, surface errors as [ApiException].
Future<T> mutate<T>(WidgetRefLike ref, Future<T> Function(ApiClient api) action, {List<String> refresh = const []}) async {
  final result = await action(ref.read(apiProvider));
  for (final p in refresh) {
    ref.invalidate(getJson(p));
  }
  return result;
}

/// Lets [mutate] accept both WidgetRef and Ref.
abstract class WidgetRefLike {
  T read<T>(ProviderListenable<T> provider);
  void invalidate(ProviderOrFamily provider);
}

class _WidgetRefAdapter implements WidgetRefLike {
  final WidgetRef ref;
  _WidgetRefAdapter(this.ref);
  @override
  T read<T>(ProviderListenable<T> provider) => ref.read(provider);
  @override
  void invalidate(ProviderOrFamily provider) => ref.invalidate(provider);
}

extension MutateX on WidgetRef {
  Future<T> act<T>(Future<T> Function(ApiClient api) action, {List<String> refresh = const []}) =>
      mutate(_WidgetRefAdapter(this), action, refresh: refresh);
}

// ---------------------------------------------------------------------------------------------
// Realtime: one authenticated socket per app (reports, inbox, group chat, safety alerts).
// ---------------------------------------------------------------------------------------------

class RealtimeEvent {
  final String type;
  final Json data;
  const RealtimeEvent(this.type, this.data);
}

class Realtime {
  Realtime(this.ref);
  final Ref ref;
  final _events = StreamController<RealtimeEvent>.broadcast();
  WebSocketChannel? _channel;
  StreamSubscription? _sub;
  Timer? _retry;
  int _attempt = 0;
  bool _closed = false;

  Stream<RealtimeEvent> get events => _events.stream;
  Stream<RealtimeEvent> ofType(String type) => events.where((e) => e.type == type);

  void connect() {
    if (_closed || ref.read(sessionProvider) == null) return;
    // Close the previous socket before opening a new one, so reconnects never pile up open lines.
    _sub?.cancel();
    _channel?.sink.close().catchError((_) {});
    try {
      _channel = WebSocketChannel.connect(ref.read(apiProvider).socketUri);
      // Tell listeners the line is (back) up, so anything missed while it was down gets reloaded.
      _channel!.ready.then((_) {
        if (!_closed) _events.add(const RealtimeEvent('CONNECTED', {}));
      }).catchError((_) {});
      _sub = _channel!.stream.listen((msg) {
        _attempt = 0;
        try {
          final j = (jsonDecode(msg as String) as Map).cast<String, dynamic>();
          _events.add(RealtimeEvent(j['type'] as String? ?? '', j));
        } catch (_) {}
      }, onDone: _scheduleReconnect, onError: (_) => _scheduleReconnect(), cancelOnError: true);
    } catch (_) {
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    _sub?.cancel();
    if (_closed) return;
    // Back off 2s, 4s, 8s … up to a minute so a dead server isn't hammered.
    final delay = Duration(seconds: (2 << _attempt.clamp(0, 5)).clamp(2, 60));
    _attempt++;
    _retry?.cancel();
    _retry = Timer(delay, connect);
  }

  void dispose() {
    _closed = true;
    _retry?.cancel();
    _sub?.cancel();
    _channel?.sink.close();
    _events.close();
  }
}

final realtimeProvider = Provider<Realtime>((ref) {
  ref.watch(sessionProvider.select((s) => s?.token));
  final rt = Realtime(ref);
  rt.connect();
  ref.onDispose(rt.dispose);
  return rt;
});

/// Unread inbox count for the bell. Reloaded when a notification arrives, when the live connection
/// comes back (anything sent while it was down), when the app returns to the foreground, and once a
/// minute as a safety net.
final unreadCountProvider = StreamProvider.autoDispose<int>((ref) {
  final api = ref.watch(apiProvider);
  final rt = ref.watch(realtimeProvider);
  final out = StreamController<int>();
  var last = -1;
  var loading = false;
  Future<void> load() async {
    if (loading) return;
    loading = true;
    try {
      final j = await api.get('/me/notifications/unread-count');
      final c = ((j as Map)['count'] as num?)?.toInt() ?? 0;
      if (c != last && !out.isClosed) out.add(last = c);
    } catch (_) {
      // Offline: keep showing the last known count.
    } finally {
      loading = false;
    }
  }

  load();
  final sub = rt.events.where((e) => e.type == 'NOTIFICATION' || e.type == 'CONNECTED').listen((_) => load());
  final timer = Timer.periodic(const Duration(minutes: 1), (_) => load());
  final life = AppLifecycleListener(onResume: load);
  ref.onDispose(() {
    sub.cancel();
    timer.cancel();
    life.dispose();
    out.close();
  });
  return out.stream;
});
