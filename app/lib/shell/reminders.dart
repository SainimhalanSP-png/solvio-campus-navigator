import 'dart:ui' show Color;
import '../core/format.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../core/api.dart';
import '../core/session.dart';

/// Local reminders for classes and deadlines, scheduled on the device from the user's own calendar.
/// Times are interpreted in the *institution's* time zone (from its settings), so a campus anywhere in
/// the world works without configuration. On the web, browsers can't schedule while closed, so the
/// in-app inbox and Today screen cover it instead.
class Reminders {
  Reminders(this.ref);
  final Ref ref;
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  Future<bool> _init() async {
    if (kIsWeb) return false;
    if (_ready) return true;
    tzdata.initializeTimeZones();
    await _plugin.initialize(const InitializationSettings(
      android: AndroidInitializationSettings('@drawable/ic_stat_solvio'),
      iOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
    ));
    _ready = true;
    return true;
  }

  /// Whether this phone lets Solvio show notifications (null when it can't tell, e.g. on the web).
  Future<bool?> enabled() async {
    if (!await _init()) return null;
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    return android?.areNotificationsEnabled();
  }

  /// Asks for permission (from the onboarding "why we ask" screen, never cold).
  Future<bool> requestPermission() async {
    if (!await _init()) return false;
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    final ios = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
    final a = await android?.requestNotificationsPermission();
    final i = await ios?.requestPermissions(alert: true, sound: true);
    return (a ?? true) && (i ?? true);
  }

  tz.Location _zone(Session s) {
    try {
      return tz.getLocation(s.timezone);
    } catch (_) {
      return tz.UTC;
    }
  }

  /// Rebuilds the next week of reminders. Safe to call often.
  Future<void> sync() async {
    final session = ref.read(sessionProvider);
    if (session == null || session.isAdmin || !await _init()) return;
    final settings = ref.read(settingsProvider);
    await _plugin.cancelAll();
    final api = ref.read(apiProvider);
    final loc = _zone(session);
    final now = tz.TZDateTime.now(loc);
    const details = NotificationDetails(
      android: AndroidNotificationDetails('reminders', 'Reminders', channelDescription: 'Classes and deadlines', importance: Importance.high, color: Color(0xFF1F4E5F)),
      iOS: DarwinNotificationDetails(),
    );
    var id = 1;
    try {
      if (settings.classReminders) {
        final today = DateTime.now();
        final from = '${today.year}-${_two(today.month)}-${_two(today.day)}';
        final end = today.add(const Duration(days: 7));
        final to = '${end.year}-${_two(end.month)}-${_two(end.day)}';
        final items = asJsonList(await api.get('/me/calendar', {'from': from, 'to': to}));
        for (final e in items.where((e) => e.s('kind') == 'class' && e.s('status') != 'cancelled')) {
          final start = parseDate(e.s('start'));
          final at = tz.TZDateTime(loc, start.year, start.month, start.day, start.hour, start.minute)
              .subtract(Duration(minutes: settings.reminderBufferMinutes));
          if (at.isBefore(now)) continue;
          await _plugin.zonedSchedule(id++, e.s('title'), '${e.s('location')} · starts in ${settings.reminderBufferMinutes} min',
              at, details, androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle);
          if (id > 40) break;
        }
      }
      if (settings.deadlineReminders) {
        final path = session.isStudent ? '/student/coursework' : null;
        final work = path == null ? const <Json>[] : asJsonList(await api.get(path));
        final tasks = asJsonList(await api.get('/me/tasks'));
        final due = [
          for (final w in work.where((w) => !w.b('done') && w['dueAt'] != null)) (w.s('title'), parseDate(w.s('dueAt'))),
          for (final t in tasks.where((t) => !t.b('done') && t['dueAt'] != null)) (t.s('title'), parseDate(t.s('dueAt'))),
        ];
        for (final (title, dueAt) in due) {
          final at = tz.TZDateTime.from(dueAt, loc).subtract(const Duration(hours: 24));
          if (at.isBefore(now)) continue;
          await _plugin.zonedSchedule(id++, 'Due tomorrow', title, at, details, androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle);
          if (id > 64) break;
        }
      }
    } catch (_) {
      // Reminders are best-effort: offline or a server hiccup shouldn't break the app.
    }
  }

  Future<void> clear() async {
    try {
      if (await _init()) await _plugin.cancelAll();
    } catch (e) {
      debugPrint('Could not clear reminders: $e');
    }
  }

  static String _two(int v) => v.toString().padLeft(2, '0');
}

final remindersProvider = Provider<Reminders>(Reminders.new);
