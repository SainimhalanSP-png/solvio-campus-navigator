import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../academics/academics_screen.dart';
import '../account/inbox_screen.dart';
import '../admin/admin_screens.dart';
import '../campus/emergency_screen.dart';
import '../community/community_screen.dart';
import '../community/groups_screen.dart';
import '../community/threads_screen.dart';
import '../core/api.dart';
import '../core/data.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../home/student_home.dart';
import '../home/teacher_home.dart';
import '../map/map_screen.dart';
import '../personal/home.dart';
import '../personal/learn.dart';
import '../personal/plan.dart';
import '../personal/workspace.dart';
import '../personal/profile.dart';
import '../planner/planner_screen.dart';
import '../search/search_screen.dart';
import '../personal/personal_search.dart';
import '../teacher/classes_screen.dart';
import '../ui/components.dart';
import '../ui/data_status.dart';
import 'destinations.dart';
import 'background_inbox.dart';
import 'reminders.dart';
import 'shell_chrome.dart';
import 'shell_state.dart';

class _Tab {
  final String label;
  final IconData icon, selectedIcon;
  final Widget page;
  const _Tab(this.label, this.icon, this.selectedIcon, this.page);
}

List<_Tab> _tabsFor(Session s) => switch (s.role) {
      Role.student => const [
          _Tab('Today', Icons.wb_sunny_outlined, Icons.wb_sunny, StudentHome()),
          _Tab('Map', Icons.map_outlined, Icons.map, MapScreen()),
          _Tab('Academics', Icons.insights_outlined, Icons.insights, AcademicsScreen()),
          _Tab('Planner', Icons.event_note_outlined, Icons.event_note, PlannerScreen()),
          _Tab('Community', Icons.forum_outlined, Icons.forum, CommunityScreen()),
        ],
      Role.teacher => const [
          _Tab('Today', Icons.wb_sunny_outlined, Icons.wb_sunny, TeacherHome()),
          _Tab('Map', Icons.map_outlined, Icons.map, MapScreen()),
          _Tab('Classes', Icons.co_present_outlined, Icons.co_present, ClassesScreen()),
          _Tab('Planner', Icons.event_note_outlined, Icons.event_note, PlannerScreen()),
          _Tab('Community', Icons.forum_outlined, Icons.forum, CommunityScreen()),
        ],
      // The personal space has no campus: no map, no community, nothing an institution publishes.
      Role.personal => const [
          _Tab('Home', Icons.home_outlined, Icons.home, PersonalHome()),
          _Tab('Learn', Icons.menu_book_outlined, Icons.menu_book, LearnScreen()),
          _Tab('Plan', Icons.calendar_month_outlined, Icons.calendar_month, PlanScreen()),
          _Tab('Workspace', Icons.workspaces_outline, Icons.workspaces, WorkspaceScreen()),
          _Tab('Profile', Icons.person_outline, Icons.person, PersonalProfileScreen()),
        ],
      Role.admin => const [
          _Tab('Overview', Icons.dashboard_outlined, Icons.dashboard, AdminHome()),
          _Tab('Map', Icons.map_outlined, Icons.map, MapScreen()),
          _Tab('Courses', Icons.groups_2_outlined, Icons.groups_2, AdminCoursesScreen()),
          _Tab('Alerts', Icons.campaign_outlined, Icons.campaign, AdminAlertsScreen()),
          _Tab('Community', Icons.forum_outlined, Icons.forum, CommunityScreen()),
        ],
    };

/// The signed-in app. Bottom bar on phones, a rail on tablets and desktop.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  StreamSubscription<RealtimeEvent>? _alerts, _notes;

  @override
  void initState() {
    super.initState();
    _alerts = ref.read(realtimeProvider).ofType('SAFETY_ALERT').listen((e) {
      if (!mounted) return;
      ref.invalidate(getJson('/campus/emergency'));
      final alert = e.data.m('alert');
      if (alert.s('title').isEmpty) return; // nothing to show
      _showAlert(alert);
    });
    // A notification that arrives while the app is open: refresh the inbox and slide a banner in.
    _notes = ref.read(realtimeProvider).ofType('NOTIFICATION').listen((e) {
      if (!mounted) return;
      ref.invalidate(getJson('/me/notifications'));
      final n = e.data.m('notification');
      if (n.s('title').isEmpty || n.s('kind') == 'safety') return; // safety alerts get their own dialog
      // Already reading that chat: the message appears there, so no banner on top of it.
      if ((openThreadId != null && n.so('link') == 'thread:$openThreadId') || (openGroupId != null && n.so('link') == 'group:$openGroupId')) {
        ref.read(apiProvider).post('/me/notifications/${n.s('id')}/read').catchError((_) => null);
        return;
      }
      showNoticeBanner(
        context,
        icon: inboxIcon(n.s('kind')),
        title: n.s('title'),
        body: n.so('body'),
        onOpen: () {
          if (n.so('id') != null) {
            ref.read(apiProvider).post('/me/notifications/${n.s('id')}/read').then((_) {
              ref.invalidate(getJson('/me/notifications'));
              ref.invalidate(unreadCountProvider);
            }).catchError((_) {});
          }
          if (mounted) openInboxLink(context, ref, n.so('link'), inboxFallback: true);
        },
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Neither may ever break the app: a phone without these services just skips them.
      ref.read(remindersProvider).sync().catchError((Object e) => debugPrint('Reminders unavailable: $e'));
      // Notifications while the app is closed: background check + instant push where available.
      BackgroundInbox.start().catchError((Object e) => debugPrint('Background inbox unavailable: $e'));
    });
  }

  @override
  void dispose() {
    _alerts?.cancel();
    _notes?.cancel();
    super.dispose();
  }

  void _showAlert(Json a) {
    final critical = a.s('severity') == 'critical';
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(critical ? Icons.warning_rounded : Icons.info_outline, color: critical ? ctx.tones.danger : ctx.tones.info, size: 36),
        title: Text(a.s('title')),
        content: a.s('body').isEmpty ? null : Text(a.s('body')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Dismiss')),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EmergencyScreen()));
            },
            child: const Text('Safety centre'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    // Signing out: this screen is still fading away for a moment with no account.
    if (session == null) return const SizedBox.shrink();
    final tabs = _tabsFor(session);
    final index = ref.watch(shellTabProvider).clamp(0, tabs.length - 1);
    final wide = MediaQuery.sizeOf(context).width >= 840;
    // All tabs stay alive (they keep their scroll position and data), but only the visible one may
    // animate: hidden tabs' tickers (map pulse, loaders, timers' animations) are paused.
    final body = IndexedStack(index: index, children: [
      for (var i = 0; i < tabs.length; i++) TickerMode(enabled: i == index, child: tabs[i].page),
    ]);
    void go(int i) {
      haptic(ref);
      ref.read(shellTabProvider.notifier).go(i);
    }

    void openSearch() {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => session.isPersonal ? const PersonalSearchScreen() : const SearchScreen()));
    }

    // Keyboard: Ctrl+K (Cmd+K) for search, Alt+1…5 for the tabs. Tab / Shift+Tab move between controls,
    // Enter or Space activates them (Flutter's focus system, kept in reading order per screen).
    final shortcuts = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.keyK, control: true): openSearch,
      const SingleActivator(LogicalKeyboardKey.keyK, meta: true): openSearch,
      for (var i = 0; i < tabs.length && i < 9; i++)
        SingleActivator(LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i), alt: true): () => go(i),
    };

    // Android back button: from another tab, go Home first; from Home, leave the app.
    Widget withBack(Widget child) => ShellScaffold(scaffoldKey: _scaffoldKey, child: CallbackShortcuts(
          bindings: shortcuts,
          child: Focus(
            autofocus: true,
            child: PopScope(
              canPop: index == 0,
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop) ref.read(shellTabProvider.notifier).go(0);
              },
              child: FocusTraversalGroup(policy: ReadingOrderTraversalPolicy(), child: child),
            ),
          ),
        ));

    if (wide) {
      return withBack(Scaffold(
        key: _scaffoldKey,
        drawer: const AppDrawer(),
        body: Row(children: [
          NavigationRail(
            selectedIndex: index,
            onDestinationSelected: go,
            labelType: NavigationRailLabelType.all,
            leading: Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.md),
              child: Column(children: [
                IconButton(tooltip: 'Menu', icon: const Icon(Icons.menu_rounded), onPressed: () => _scaffoldKey.currentState?.openDrawer()),
                const SizedBox(height: Space.sm),
                const BrandMark(size: 36),
                const SizedBox(height: Space.lg),
                IconButton(
                  tooltip: 'Search',
                  icon: const Icon(Icons.search),
                  onPressed: openSearch,
                ),
              ]),
            ),
            trailing: Expanded(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: Space.lg),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    if (session.isStudent) const ChatsButton(),
                    const BellButton(),
                    IconButton(
                      tooltip: 'Your profile',
                      icon: Avatar(name: session.name, seed: session.id, color: session.avatarColor, size: 32, photoVersion: session.photoVersion),
                      onPressed: () => openOwnProfile(context, ref, session),
                    ),
                  ]),
                ),
              ),
            ),
            destinations: [
              for (final t in tabs) NavigationRailDestination(icon: Icon(t.icon), selectedIcon: Icon(t.selectedIcon), label: Text(t.label)),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: Column(children: [Expanded(child: body), const DataSourceBar()])),
        ]),
      ));
    }
    return withBack(Scaffold(
      key: _scaffoldKey,
      drawer: const AppDrawer(),
      body: body,
      bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
        const DataSourceBar(),
        NavigationBar(
        selectedIndex: index,
        onDestinationSelected: go,
        destinations: [
          for (final t in tabs) NavigationDestination(icon: Icon(t.icon), selectedIcon: Icon(t.selectedIcon), label: t.label),
        ],
      ),
      ])
    ));
  }
}

/// The avatar at the top right: your profile (the Profile tab in the personal space).
void openOwnProfile(BuildContext context, WidgetRef ref, Session session) {
  if (session.isPersonal) {
    ref.read(shellTabProvider.notifier).go(4);
    return;
  }
  Navigator.of(context).push(MaterialPageRoute(builder: appDestinations(session).firstWhere((d) => d.label == 'Profile').builder));
}

/// Shared app-bar actions for the top-level tabs: search, inbox, your profile. Everything else is in
/// the ☰ side menu on the left.
class ShellActions extends ConsumerWidget {
  const ShellActions({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final wide = MediaQuery.sizeOf(context).width >= 840;
    if (session == null || wide) return const SizedBox.shrink();
    return Row(mainAxisSize: MainAxisSize.min, children: [
      // Campus search for institution accounts; a search over your own items in the personal space.
      IconButton(
        tooltip: 'Search',
        icon: const Icon(Icons.search),
        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => session.isPersonal ? const PersonalSearchScreen() : const SearchScreen())),
      ),
      if (session.isStudent) const ChatsButton(),
      const BellButton(),
      Padding(
        padding: const EdgeInsets.only(right: Space.xs),
        child: IconButton(
          tooltip: 'Your profile',
          icon: Avatar(name: session.name, seed: session.id, color: session.avatarColor, size: 32, photoVersion: session.photoVersion),
          onPressed: () => openOwnProfile(context, ref, session),
        ),
      ),
    ]);
  }
}

/// The app's mark: a rounded quad with a path running through it.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 40});
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(width: size, height: size, child: CustomPaint(painter: _BrandPainter(context.colors.primary, context.tones.accent)));
  }
}

class _BrandPainter extends CustomPainter {
  _BrandPainter(this.ink, this.accent);
  final Color ink, accent;

  @override
  void paint(Canvas canvas, Size s) {
    final r = RRect.fromRectAndRadius(Offset.zero & s, Radius.circular(s.width * 0.28));
    canvas.drawRRect(r, Paint()..color = ink);
    final p = Path()
      ..moveTo(s.width * 0.22, s.height * 0.74)
      ..lineTo(s.width * 0.22, s.height * 0.42)
      ..lineTo(s.width * 0.58, s.height * 0.42)
      ..lineTo(s.width * 0.58, s.height * 0.26);
    canvas.drawPath(p, Paint()
      ..color = Colors.white.withValues(alpha: 0.9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = s.width * 0.08
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round);
    canvas.drawCircle(Offset(s.width * 0.72, s.height * 0.70), s.width * 0.11, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(_BrandPainter old) => old.ink != ink;
}
