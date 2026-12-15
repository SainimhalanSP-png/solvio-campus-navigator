import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'session.dart';

/// Where the data on screen came from, in words people understand:
/// live from the server, a copy saved on this phone, or nothing yet.
enum DataSource { live, device, none }

class ServerStatus {
  final bool reachable;
  final DateTime? lastContact;
  const ServerStatus(this.reachable, this.lastContact);
}

/// Whether the server is answering right now. Updated by every API call. While it isn't, a tiny
/// health check runs every 10 seconds, so the app notices by itself when the connection is back
/// and screens that failed can load again without the person pulling to refresh.
class ServerStatusNotifier extends Notifier<ServerStatus> {
  Timer? _probe;

  @override
  ServerStatus build() {
    ref.onDispose(() => _probe?.cancel());
    ApiClient.onReachability = (ok) {
      final now = DateTime.now();
      // Only rebuild listeners when the answer changes (or to refresh "last contact" once a minute).
      if (ok != state.reachable || ok && (state.lastContact == null || now.difference(state.lastContact!).inSeconds > 60)) {
        Future.microtask(() {
          state = ServerStatus(ok, ok ? now : state.lastContact);
          _probe?.cancel();
          _probe = ok ? null : Timer.periodic(const Duration(seconds: 10), (_) => ref.read(apiProvider).get('/health').ignore());
        });
      }
    };
    return const ServerStatus(true, null);
  }
}

final serverStatusProvider = NotifierProvider<ServerStatusNotifier, ServerStatus>(ServerStatusNotifier.new);

/// Where the campus map currently shown came from, and when that copy was saved.
class CampusSource {
  final DataSource source;
  final DateTime? savedAt;
  const CampusSource(this.source, [this.savedAt]);
}

final campusSourceProvider = StateProvider<CampusSource>((_) => const CampusSource(DataSource.none));
