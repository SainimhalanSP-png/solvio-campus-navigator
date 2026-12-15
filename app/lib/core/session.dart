import '../shell/background_inbox.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

/// Overridden in main() once SharedPreferences has loaded.
final prefsProvider = Provider<SharedPreferences>((_) => throw UnimplementedError('prefsProvider not overridden'));

// ---------------------------------------------------------------------------------------------
// Server address — each institution runs its own Solvio backend, so the address is user-editable.
// ---------------------------------------------------------------------------------------------

const _definedServer = String.fromEnvironment('API_BASE_URL');

String defaultServerUrl() {
  if (_definedServer.isNotEmpty) return _definedServer;
  if (kIsWeb) {
    final host = Uri.base.host.isEmpty ? 'localhost' : Uri.base.host;
    return '${Uri.base.scheme == 'https' ? 'https' : 'http'}://$host:8080';
  }
  // A store build has no server built in: people enter their institution's address on the first
  // screen (or the publisher builds one in with --dart-define=API_BASE_URL=https://...).
  if (kReleaseMode) return '';
  // Development: the Android emulator reaches the host machine through 10.0.2.2.
  return defaultTargetPlatform == TargetPlatform.android ? 'http://10.0.2.2:8080' : 'http://localhost:8080';
}

/// True when the publisher built the server address into the app (--dart-define=API_BASE_URL=...).
/// Then nobody ever needs to see or change it.
bool get serverIsBuiltIn => _definedServer.isNotEmpty;

/// Release builds on phones only talk to https:// servers (Android and iOS enforce this too).
bool get requiresHttps => kReleaseMode && !kIsWeb;

class ServerUrl extends Notifier<String> {
  static const _key = 'server_url';
  @override
  // A built-in address always wins, even over one saved by an older install.
  String build() => serverIsBuiltIn ? _definedServer : (ref.read(prefsProvider).getString(_key) ?? defaultServerUrl());

  void set(String url) {
    var u = url.trim();
    if (!u.startsWith('http://') && !u.startsWith('https://')) u = '${requiresHttps ? 'https' : 'http'}://$u';
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    ref.read(prefsProvider).setString(_key, u);
    state = u;
  }
}

final serverUrlProvider = NotifierProvider<ServerUrl, String>(ServerUrl.new);

// ---------------------------------------------------------------------------------------------
// Session
// ---------------------------------------------------------------------------------------------

enum Role { student, teacher, admin, personal }

class Session {
  final String token;
  final Json user;
  const Session(this.token, this.user);

  Role get role => Role.values.firstWhere((r) => r.name == user['role'], orElse: () => Role.student);
  bool get isStudent => role == Role.student;
  bool get isTeacher => role == Role.teacher;
  bool get isAdmin => role == Role.admin;

  /// Personal accounts live in their own space: their own marks, timetable and tools, nothing from an institution.
  bool get isPersonal => role == Role.personal;
  bool get mustChangePassword => user.b('mustChangePassword');
  String get id => user.s('id');
  String get name => user.s('name');
  String get displayName => user.s('displayName', name);
  String get firstName => name.split(' ').first;
  Json get institution => user.m('institution');
  String get institutionName => institution.s('name');
  String get timezone => institution.s('timezone', 'UTC');
  double get attendanceTarget => institution.d('attendanceTarget', 75);
  Color get avatarColor => parseHex(user.so('avatarColor')) ?? const Color(0xFF1F4E5F);
  int get photoVersion => user.i('photoVersion');
  bool get emailVerified => user['emailVerified'] != false;

  Json toJson() => {'token': token, 'user': user};
}

Color? parseHex(String? hex) {
  if (hex == null || !RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(hex)) return null;
  return Color(int.parse('FF${hex.substring(1)}', radix: 16));
}

/// The other signed-in account: someone with both an institution account and a personal space keeps
/// both signed in on this phone and switches between them without typing a password again.
class OtherAccount extends Notifier<Session?> {
  static const _key = 'session_other_v1';

  @override
  Session? build() {
    final raw = ref.read(prefsProvider).getString(_key);
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return Session(j['token'] as String, (j['user'] as Map).cast<String, dynamic>());
    } catch (_) {
      return null;
    }
  }

  void set(Session? s) {
    final prefs = ref.read(prefsProvider);
    if (s == null) {
      prefs.remove(_key);
    } else {
      prefs.setString(_key, jsonEncode(s.toJson()));
    }
    state = s;
  }
}

final otherAccountProvider = NotifierProvider<OtherAccount, Session?>(OtherAccount.new);

/// While adding the other kind of account: 'personal' or 'institution' (which sign-in to open).
final addingSpaceProvider = StateProvider<String?>((_) => null);

class SessionNotifier extends Notifier<Session?> {
  static const _key = 'session_v2';

  @override
  Session? build() {
    ApiClient.onUnauthorized = () => Future.microtask(signOut);
    final raw = ref.read(prefsProvider).getString(_key);
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return Session(j['token'] as String, (j['user'] as Map).cast<String, dynamic>());
    } catch (_) {
      return null;
    }
  }

  ApiClient get _anon => ApiClient(baseUrl: ref.read(serverUrlProvider));

  /// Institution sign-in: [identifier] is the institution email, or the student/staff ID when the
  /// institution signs people in by ID.
  ///
  /// Administrators with 2-step sign-in on also need the current [code] from their authenticator app;
  /// without it this returns false (password accepted, code needed) and signs nothing in.
  Future<bool> login({required String institutionId, required String identifier, required String password, String? code}) async {
    final res = await _anon.post('/auth/login', {
      'institutionId': institutionId,
      'identifier': identifier.trim(),
      'password': password,
      if (code != null) 'code': code.trim(),
    }) as Json;
    if (res['twoFactorRequired'] == true) return false;
    _apply(res);
    return true;
  }

  /// Personal-space sign-in: any email, no institution.
  Future<void> loginPersonal({required String email, required String password}) async {
    final res = await _anon.post('/auth/login', {'space': 'personal', 'email': email.trim(), 'password': password});
    _apply(res as Json);
  }

  Future<void> registerPersonal(Json body) async {
    final res = await _anon.post('/auth/register/personal', body);
    _apply(res as Json);
  }

  Future<void> register(Json body) async {
    final res = await _anon.post('/auth/register', body);
    _apply(res as Json);
  }

  /// Used by "set up a new institution": the server returns the admin's token directly.
  Future<void> adoptToken(String token) async {
    final me = await ApiClient(baseUrl: ref.read(serverUrlProvider), token: token).get('/auth/me') as Json;
    _apply({'token': token, 'user': me});
  }

  void _apply(Json res) {
    final s = Session(res['token'] as String, (res['user'] as Map).cast<String, dynamic>());
    ref.read(prefsProvider).setString(_key, jsonEncode(s.toJson()));
    // One account of each kind: signing in to the same kind again replaces the one kept aside.
    final other = ref.read(otherAccountProvider);
    if (other != null && (other.isPersonal == s.isPersonal || other.id == s.id)) ref.read(otherAccountProvider.notifier).set(null);
    ref.read(addingSpaceProvider.notifier).state = null;
    state = s;
    final remotePrefs = s.user['preferences'];
    if (remotePrefs is Map) ref.read(settingsProvider.notifier).mergeRemote(remotePrefs.cast<String, dynamic>());
  }

  /// Re-reads the profile (after edits or on app start) without changing the token.
  Future<void> refresh() async {
    final s = state;
    if (s == null) return;
    final me = await ref.read(apiProvider).get('/auth/me') as Json;
    _apply({'token': s.token, 'user': me});
  }

  void replaceUser(Json user) {
    final s = state;
    if (s == null) return;
    _apply({'token': s.token, 'user': user});
  }

  void replaceSession(Json res) => _apply(res);

  /// Tells the server to stop waking this phone for this account. Bounded, so a slow or
  /// unreachable server never keeps someone from signing out.
  Future<void> stopBackground() async {
    try {
      await BackgroundInbox.stop().timeout(const Duration(seconds: 6));
    } catch (e) {
      debugPrint('Background inbox stop failed: $e');
    }
  }

  /// Forgets the session. Screens should use signOutWithLoader, which also stops reminders and
  /// background checks first, with a loader. If the other account is signed in too, it takes over.
  Future<void> signOut({bool backgroundStopped = false}) async {
    if (state == null) return;
    if (!backgroundStopped) unawaited(stopBackground());
    await ref.read(prefsProvider).remove(_key);
    final other = ref.read(otherAccountProvider);
    if (other != null) {
      ref.read(otherAccountProvider.notifier).set(null);
      _activate(other);
      return;
    }
    state = null;
  }

  void _activate(Session s) {
    ref.read(prefsProvider).setString(_key, jsonEncode(s.toJson()));
    state = s;
    final remotePrefs = s.user['preferences'];
    if (remotePrefs is Map) ref.read(settingsProvider.notifier).mergeRemote(remotePrefs.cast<String, dynamic>());
  }

  /// Swaps to the other signed-in account; the current one is kept aside, still signed in.
  void switchToOther() {
    final current = state, other = ref.read(otherAccountProvider);
    if (current == null || other == null) return;
    ref.read(otherAccountProvider.notifier).set(current);
    _activate(other);
  }

  /// Keeps the current account aside and opens sign-in for the other kind (institution or personal).
  void startAddingOther() {
    final current = state;
    if (current == null) return;
    ref.read(otherAccountProvider.notifier).set(current);
    ref.read(addingSpaceProvider.notifier).state = current.isPersonal ? 'institution' : 'personal';
    ref.read(prefsProvider).remove(_key);
    state = null;
  }

  /// Leaves the add-account sign-in and goes back to the account kept aside.
  void cancelAddingOther() {
    final other = ref.read(otherAccountProvider);
    ref.read(addingSpaceProvider.notifier).state = null;
    if (other == null) return;
    ref.read(otherAccountProvider.notifier).set(null);
    _activate(other);
  }
}

final sessionProvider = NotifierProvider<SessionNotifier, Session?>(SessionNotifier.new);

/// The API client for the signed-in user (or anonymous before sign-in).
final apiProvider = Provider<ApiClient>((ref) {
  final url = ref.watch(serverUrlProvider);
  final token = ref.watch(sessionProvider.select((s) => s?.token));
  return ApiClient(baseUrl: url, token: token);
});

// ---------------------------------------------------------------------------------------------
// Settings — stored on the device and synced to the account so they follow the user.
// ---------------------------------------------------------------------------------------------

enum RouteMode { fastest, shortest, accessible, indoor, fewerFloors, leastCrowded }

extension RouteModeLabel on RouteMode {
  String get label => switch (this) {
        RouteMode.fastest => 'Fastest',
        RouteMode.shortest => 'Shortest',
        RouteMode.accessible => 'Step-free',
        RouteMode.indoor => 'Indoors',
        RouteMode.fewerFloors => 'Fewer floor changes',
        RouteMode.leastCrowded => 'Least crowded',
      };
}

@immutable
class AppSettings {
  final ThemeMode themeMode;
  final double textScale;
  final bool highContrast;
  final bool largeTargets;
  final bool reduceMotion;
  final bool haptics;
  final int walkingMetersPerMinute;
  final RouteMode defaultRoute;
  final bool avoidStairs;
  final bool preferElevators;
  final bool avoidSteep;
  final bool needsAccessibleRestroom;
  final bool classReminders;
  final bool deadlineReminders;
  final bool attendanceAlerts;
  final bool communityAlerts;
  final int reminderBufferMinutes;
  final bool sharePresence;
  final bool dataSaver;
  final bool keepOfflineMap;
  final String? homeBuilding;
  final int defaultFloor;
  final bool onboarded;
  final bool tutorialSeen;

  const AppSettings({
    this.themeMode = ThemeMode.system,
    this.textScale = 1.0,
    this.highContrast = false,
    this.largeTargets = false,
    this.reduceMotion = false,
    this.haptics = true,
    this.walkingMetersPerMinute = 78,
    this.defaultRoute = RouteMode.fastest,
    this.avoidStairs = false,
    this.preferElevators = false,
    this.avoidSteep = false,
    this.needsAccessibleRestroom = false,
    this.classReminders = true,
    this.deadlineReminders = true,
    this.attendanceAlerts = true,
    this.communityAlerts = true,
    this.reminderBufferMinutes = 3,
    this.sharePresence = false,
    this.dataSaver = false,
    this.keepOfflineMap = true,
    this.homeBuilding,
    this.defaultFloor = 0,
    this.onboarded = false,
    this.tutorialSeen = false,
  });

  /// A step-free route is used whenever the person told us stairs are a problem.
  bool get stepFree => avoidStairs;

  AppSettings copyWith({
    ThemeMode? themeMode,
    double? textScale,
    bool? highContrast,
    bool? largeTargets,
    bool? reduceMotion,
    bool? haptics,
    int? walkingMetersPerMinute,
    RouteMode? defaultRoute,
    bool? avoidStairs,
    bool? preferElevators,
    bool? avoidSteep,
    bool? needsAccessibleRestroom,
    bool? classReminders,
    bool? deadlineReminders,
    bool? attendanceAlerts,
    bool? communityAlerts,
    int? reminderBufferMinutes,
    bool? sharePresence,
    bool? dataSaver,
    bool? keepOfflineMap,
    String? homeBuilding,
    int? defaultFloor,
    bool? onboarded,
    bool? tutorialSeen,
  }) =>
      AppSettings(
        themeMode: themeMode ?? this.themeMode,
        textScale: textScale ?? this.textScale,
        highContrast: highContrast ?? this.highContrast,
        largeTargets: largeTargets ?? this.largeTargets,
        reduceMotion: reduceMotion ?? this.reduceMotion,
        haptics: haptics ?? this.haptics,
        walkingMetersPerMinute: walkingMetersPerMinute ?? this.walkingMetersPerMinute,
        defaultRoute: defaultRoute ?? this.defaultRoute,
        avoidStairs: avoidStairs ?? this.avoidStairs,
        preferElevators: preferElevators ?? this.preferElevators,
        avoidSteep: avoidSteep ?? this.avoidSteep,
        needsAccessibleRestroom: needsAccessibleRestroom ?? this.needsAccessibleRestroom,
        classReminders: classReminders ?? this.classReminders,
        deadlineReminders: deadlineReminders ?? this.deadlineReminders,
        attendanceAlerts: attendanceAlerts ?? this.attendanceAlerts,
        communityAlerts: communityAlerts ?? this.communityAlerts,
        reminderBufferMinutes: reminderBufferMinutes ?? this.reminderBufferMinutes,
        sharePresence: sharePresence ?? this.sharePresence,
        dataSaver: dataSaver ?? this.dataSaver,
        keepOfflineMap: keepOfflineMap ?? this.keepOfflineMap,
        homeBuilding: homeBuilding ?? this.homeBuilding,
        defaultFloor: defaultFloor ?? this.defaultFloor,
        onboarded: onboarded ?? this.onboarded,
        tutorialSeen: tutorialSeen ?? this.tutorialSeen,
      );

  Json toJson() => {
        'themeMode': themeMode.name,
        'textScale': textScale,
        'highContrast': highContrast,
        'largeTargets': largeTargets,
        'reduceMotion': reduceMotion,
        'haptics': haptics,
        'walkingMetersPerMinute': walkingMetersPerMinute,
        'defaultRoute': defaultRoute.name,
        'avoidStairs': avoidStairs,
        'preferElevators': preferElevators,
        'avoidSteep': avoidSteep,
        'needsAccessibleRestroom': needsAccessibleRestroom,
        'classReminders': classReminders,
        'deadlineReminders': deadlineReminders,
        'attendanceAlerts': attendanceAlerts,
        'communityAlerts': communityAlerts,
        'reminderBufferMinutes': reminderBufferMinutes,
        'sharePresence': sharePresence,
        'dataSaver': dataSaver,
        'keepOfflineMap': keepOfflineMap,
        'homeBuilding': homeBuilding,
        'defaultFloor': defaultFloor,
        'onboarded': onboarded,
        'tutorialSeen': tutorialSeen,
      };

  factory AppSettings.fromJson(Json j) {
    const d = AppSettings();
    T pick<T>(String k, T fallback) => j[k] is T ? j[k] as T : fallback;
    return AppSettings(
      themeMode: ThemeMode.values.firstWhere((m) => m.name == j['themeMode'], orElse: () => d.themeMode),
      textScale: (j['textScale'] as num?)?.toDouble().clamp(0.85, 1.6) ?? d.textScale,
      highContrast: pick('highContrast', d.highContrast),
      largeTargets: pick('largeTargets', d.largeTargets),
      reduceMotion: pick('reduceMotion', d.reduceMotion),
      haptics: pick('haptics', d.haptics),
      walkingMetersPerMinute: (j['walkingMetersPerMinute'] as num?)?.toInt().clamp(40, 120) ?? d.walkingMetersPerMinute,
      defaultRoute: RouteMode.values.firstWhere((m) => m.name == j['defaultRoute'], orElse: () => d.defaultRoute),
      avoidStairs: pick('avoidStairs', d.avoidStairs),
      preferElevators: pick('preferElevators', d.preferElevators),
      avoidSteep: pick('avoidSteep', d.avoidSteep),
      needsAccessibleRestroom: pick('needsAccessibleRestroom', d.needsAccessibleRestroom),
      classReminders: pick('classReminders', d.classReminders),
      deadlineReminders: pick('deadlineReminders', d.deadlineReminders),
      attendanceAlerts: pick('attendanceAlerts', d.attendanceAlerts),
      communityAlerts: pick('communityAlerts', d.communityAlerts),
      reminderBufferMinutes: (j['reminderBufferMinutes'] as num?)?.toInt().clamp(0, 30) ?? d.reminderBufferMinutes,
      sharePresence: pick('sharePresence', d.sharePresence),
      dataSaver: pick('dataSaver', d.dataSaver),
      keepOfflineMap: pick('keepOfflineMap', d.keepOfflineMap),
      homeBuilding: j['homeBuilding'] as String?,
      defaultFloor: (j['defaultFloor'] as num?)?.toInt() ?? d.defaultFloor,
      onboarded: pick('onboarded', d.onboarded),
      tutorialSeen: pick('tutorialSeen', d.tutorialSeen),
    );
  }
}

class SettingsNotifier extends Notifier<AppSettings> {
  static const _key = 'settings_v2';
  Timer? _sync;

  @override
  AppSettings build() {
    final raw = ref.read(prefsProvider).getString(_key);
    if (raw == null) return const AppSettings();
    try {
      return AppSettings.fromJson(jsonDecode(raw) as Json);
    } catch (_) {
      return const AppSettings();
    }
  }

  void update(AppSettings Function(AppSettings) change) {
    state = change(state);
    ref.read(prefsProvider).setString(_key, jsonEncode(state.toJson()));
    // Debounced sync to the account so preferences follow the user to another device.
    _sync?.cancel();
    _sync = Timer(const Duration(seconds: 2), () async {
      if (ref.read(sessionProvider) == null) return;
      try {
        await ref.read(apiProvider).put('/auth/me/preferences', state.toJson());
      } catch (_) {/* stays local until next change */}
    });
  }

  /// Server copy wins for everything except device-only flags.
  void mergeRemote(Json remote) {
    final merged = AppSettings.fromJson({...remote, 'onboarded': state.onboarded || (remote['onboarded'] == true)});
    state = merged;
    ref.read(prefsProvider).setString(_key, jsonEncode(state.toJson()));
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);
