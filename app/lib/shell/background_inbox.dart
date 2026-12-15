import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unifiedpush/unifiedpush.dart';

import '../core/session.dart' show defaultServerUrl, serverIsBuiltIn;

/// Real notifications while the app is closed, with no Firebase or other push company:
///
/// * **Android, always:** a background job (WorkManager, in plain Android code: InboxWorker.kt) asks our own
///   server every ~15 minutes whether anything new arrived, and shows it as a normal phone notification.
///   Android decides the exact timing to save battery, so it can be a little later than 15 minutes. It
///   doesn't start Flutter: a second Flutter engine starting while the app was open blanked the screen.
/// * **Android, instant (optional):** if the phone has a UnifiedPush app such as ntfy, our server sends it a
///   content-free "check your inbox" signal the moment something arrives; the phone then fetches it from our
///   server. Nothing personal passes through the push app.
/// * **iPhone:** Apple only lets its own push service wake an iPhone. Our server sends to Apple directly with
///   the institution's own Apple key; iOS shows the notification itself.
class BackgroundInbox {
  static const _lastShown = 'inbox_last_shown_ms';
  static const _shownIds = 'inbox_shown_ids';
  static const _pushEndpoint = 'push_endpoint';
  static const _inbox = MethodChannel('solvio/inbox');
  static const _apns = MethodChannel('solvio/apns');

  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static bool get _ios => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// Called from main(), before runApp, in the normal app and in the background engines.
  static Future<void> init() async {
    if (_android) {
      await UnifiedPush.initialize(
        onNewEndpoint: (endpoint, _) => _registerEndpoint('unifiedpush', endpoint.url),
        onUnregistered: (_) => _forgetEndpoint(),
        onMessage: (_, _) => checkNow(),
      );
    }
    if (_ios) {
      _apns.setMethodCallHandler((call) async {
        if (call.method == 'token' && call.arguments is String) await _registerEndpoint('apns', call.arguments as String);
      });
    }
  }

  /// After signing in: start the periodic check and (re)connect whichever push route this phone has.
  static Future<void> start() async {
    if (_android) {
      final prefs = await SharedPreferences.getInstance();
      final saved = serverIsBuiltIn ? null : prefs.getString('server_url');
      await _inbox.invokeMethod('start', {'server': (saved ?? defaultServerUrl()).replaceAll(RegExp(r'/+$'), '')});
      if (await UnifiedPush.tryUseCurrentOrDefaultDistributor()) await UnifiedPush.register();
    }
    if (_ios) {
      try {
        await _apns.invokeMethod('register');
      } catch (_) {}
    }
  }

  /// On sign-out: stop checking and tell the server to stop waking this phone for that account.
  static Future<void> stop() async {
    if (_android) {
      await _inbox.invokeMethod('stop');
      await _forgetEndpoint();
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_lastShown);
    await prefs.remove(_shownIds);
  }

  // ---- Instant alerts on Android (UnifiedPush) -----------------------------------------------

  static Future<List<String>> distributors() async => _android ? await UnifiedPush.getDistributors() : const [];

  static Future<String?> currentDistributor() async => _android ? await UnifiedPush.getDistributor() : null;

  static Future<void> useDistributor(String id) async {
    await UnifiedPush.saveDistributor(id);
    await UnifiedPush.register();
  }

  static Future<void> turnOffInstant() async {
    await UnifiedPush.unregister();
    await _forgetEndpoint();
  }

  // ---- The check itself (for instant alerts; the periodic check is InboxWorker.kt) ---------------------

  static Future<({String server, String token})?> _auth() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final raw = prefs.getString('session_v2');
    if (raw == null) return null;
    try {
      final token = (jsonDecode(raw) as Map)['token'] as String;
      // A server built into the app is never saved in settings, so fall back to it here too.
      final saved = serverIsBuiltIn ? null : prefs.getString('server_url');
      final server = (saved ?? defaultServerUrl()).replaceAll(RegExp(r'/+$'), '');
      if (server.isEmpty) return null;
      return (server: server, token: token);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _registerEndpoint(String kind, String endpoint) async {
    final a = await _auth();
    if (a == null) return;
    try {
      final r = await http.post(Uri.parse('${a.server}/api/v1/me/push'),
          headers: {'Authorization': 'Bearer ${a.token}', 'Content-Type': 'application/json'},
          body: jsonEncode({'kind': kind, 'endpoint': endpoint}));
      if (r.statusCode == 200) (await SharedPreferences.getInstance()).setString(_pushEndpoint, endpoint);
    } catch (_) {}
  }

  static Future<void> _forgetEndpoint() async {
    final prefs = await SharedPreferences.getInstance();
    final endpoint = prefs.getString(_pushEndpoint);
    if (endpoint == null) return;
    final a = await _auth();
    if (a != null) {
      try {
        await http.post(Uri.parse('${a.server}/api/v1/me/push/remove'),
            headers: {'Authorization': 'Bearer ${a.token}', 'Content-Type': 'application/json'}, body: jsonEncode({'endpoint': endpoint}));
      } catch (_) {}
    }
    await prefs.remove(_pushEndpoint);
  }

  /// Fetches anything new from our server and shows each as a phone notification (once).
  static Future<bool> checkNow() async {
    final a = await _auth();
    if (a == null) return true;
    final prefs = await SharedPreferences.getInstance();
    final after = prefs.getInt(_lastShown) ?? DateTime.now().subtract(const Duration(hours: 6)).millisecondsSinceEpoch;
    final List<dynamic> items;
    try {
      final r = await http
          .get(Uri.parse('${a.server}/api/v1/me/notifications/new?after=$after'), headers: {'Authorization': 'Bearer ${a.token}'})
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) return r.statusCode == 401; // signed out elsewhere: nothing to retry
      items = jsonDecode(r.body) as List<dynamic>;
    } catch (_) {
      return false; // offline: WorkManager retries later
    }
    if (items.isEmpty) return true;
    final shown = prefs.getStringList(_shownIds) ?? <String>[];
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(const InitializationSettings(
      android: AndroidInitializationSettings('@drawable/ic_stat_solvio'),
      iOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
    ));
    var newest = after;
    for (final raw in items.reversed) {
      final n = (raw as Map).cast<String, dynamic>();
      final id = '${n['id']}';
      final at = DateTime.tryParse('${n['createdAt']}')?.millisecondsSinceEpoch ?? after;
      if (at > newest) newest = at;
      if (shown.contains(id)) continue;
      shown.add(id);
      await plugin.show(
        id.hashCode & 0x7fffffff,
        '${n['title'] ?? 'Solvio'}',
        '${n['body'] ?? ''}',
        const NotificationDetails(
          android: AndroidNotificationDetails('inbox', 'Updates', channelDescription: 'Announcements, messages and changes from your institution',
              importance: Importance.high, priority: Priority.high, category: AndroidNotificationCategory.message),
          iOS: DarwinNotificationDetails(),
        ),
        payload: '${n['link'] ?? ''}',
      );
    }
    await prefs.setInt(_lastShown, newest);
    await prefs.setStringList(_shownIds, shown.length > 200 ? shown.sublist(shown.length - 200) : shown);
    return true;
  }
}
