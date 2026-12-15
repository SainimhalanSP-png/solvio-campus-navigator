import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../account/inbox_screen.dart';
import '../core/data.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../ui/components.dart';
import 'destinations.dart';
import 'sign_out.dart';

/// Hands the signed-in shell's scaffold to the menu buttons inside it, so any tab can open the side
/// menu. Each shell has its own key: two shells exist for a moment while switching between the
/// institution and personal spaces, and one shared key made Flutter stop drawing (a white screen).
class ShellScaffold extends InheritedWidget {
  const ShellScaffold({super.key, required this.scaffoldKey, required super.child});
  final GlobalKey<ScaffoldState> scaffoldKey;

  static void openDrawer(BuildContext context) {
    final shell = context.getInheritedWidgetOfExactType<ShellScaffold>();
    (shell?.scaffoldKey.currentState ?? Scaffold.maybeOf(context))?.openDrawer();
  }

  @override
  bool updateShouldNotify(ShellScaffold oldWidget) => oldWidget.scaffoldKey != scaffoldKey;
}

bool _wide(BuildContext context) => MediaQuery.sizeOf(context).width >= 840;

/// The ☰ button at the left of every main tab. On wide screens the rail carries it instead.
class ShellMenuButton extends StatelessWidget {
  const ShellMenuButton({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'Menu',
        icon: const Icon(Icons.menu_rounded),
        onPressed: () => ShellScaffold.openDrawer(context),
      );
}

/// What a main tab puts at the left of its app bar: the menu button on phones, the back arrow on a
/// pushed page, nothing on wide screens (the rail has the menu).
Widget? shellLeading(BuildContext context) {
  if (ModalRoute.of(context)?.canPop ?? false) return null;
  return _wide(context) ? null : const ShellMenuButton();
}

/// Bell with the unread count. Large counts read "99+" so the badge never grows past the icon.
class BellButton extends ConsumerWidget {
  const BellButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadCountProvider).valueOrNull ?? 0;
    return IconButton(
      tooltip: unread > 0 ? '$unread unread' : 'Inbox',
      icon: Badge(
        isLabelVisible: unread > 0,
        label: Text(unread > 99 ? '99+' : '$unread'),
        child: Icon(unread > 0 ? Icons.notifications_active_outlined : Icons.notifications_outlined),
      ),
      onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const InboxScreen())),
    );
  }
}

// ---- Side menu ---------------------------------------------------------------------------------

/// The left side menu: who you are, every screen that is not a bottom tab, and sign out.
class AppDrawer extends ConsumerWidget {
  const AppDrawer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    if (s == null) return const SizedBox.shrink();
    final groups = <String, List<AppDestination>>{};
    for (final d in appDestinations(s)) {
      groups.putIfAbsent(d.group, () => []).add(d);
    }
    final unread = ref.watch(unreadCountProvider).valueOrNull ?? 0;
    final subtitle = s.isPersonal ? 'Personal space · only you can see it' : '${_roleName(s.role)} · ${s.institutionName}';

    void open(WidgetBuilder page) {
      Navigator.of(context).pop();
      Navigator.of(context).push(MaterialPageRoute(builder: page));
    }

    return Drawer(
      width: 304,
      backgroundColor: context.colors.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.horizontal(right: Radius.circular(Radii.lg + 4))),
      child: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.xs, Space.sm),
            child: Row(children: [
              Text('Solvio', style: context.text.titleLarge?.copyWith(color: context.colors.primary)),
              const Spacer(),
              IconButton(tooltip: 'Close menu', icon: const Icon(Icons.close), onPressed: () => Navigator.of(context).pop()),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.md),
            child: Material(
              color: context.colors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(Radii.lg),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => open((_) => appDestinations(s).firstWhere((d) => d.label == 'Profile').builder(context)),
                child: Padding(
                  padding: const EdgeInsets.all(Space.md),
                  child: Row(children: [
                    Avatar(name: s.name, seed: s.id, color: s.avatarColor, size: 48, photoVersion: s.photoVersion),
                    const SizedBox(width: Space.md),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(s.displayName, style: context.text.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                        const SizedBox(height: 2),
                        Text(subtitle, style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant), maxLines: 2, overflow: TextOverflow.ellipsis),
                      ]),
                    ),
                  ]),
                ),
              ),
            ),
          ),
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.md, Space.md), children: [
              const Card(margin: EdgeInsets.only(top: Space.xs), child: AccountSwitchTile(dense: true)),
              for (final g in groups.entries) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.xs),
                  child: Text(g.key.toUpperCase(), style: context.text.labelSmall?.copyWith(letterSpacing: 1.2, color: context.colors.onSurfaceVariant)),
                ),
                for (final d in g.value)
                  _MenuItem(
                    icon: d.icon,
                    label: d.label,
                    count: d.label == 'Inbox' ? unread : 0,
                    onTap: () => open(d.builder),
                  ),
              ],
            ]),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.md, Space.xs, Space.md, Space.md),
            child: _MenuItem(
              icon: Icons.logout,
              label: 'Sign out',
              danger: true,
              onTap: () async {
                if (!await confirm(context, title: 'Sign out?', message: 'You can sign back in any time.', action: 'Sign out')) return;
                if (context.mounted) await signOutWithLoader(context, ref);
              },
            ),
          ),
        ]),
      ),
    );
  }

  static String _roleName(Role r) => switch (r) {
        Role.student => 'Student',
        Role.teacher => 'Teacher',
        Role.admin => 'Admin',
        Role.personal => 'Personal',
      };
}

/// One row of the side menu: a soft rounded highlight on hover and press, never a hard grey block.
class _MenuItem extends StatelessWidget {
  const _MenuItem({required this.icon, required this.label, required this.onTap, this.count = 0, this.danger = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final int count;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final color = danger ? context.tones.danger : context.colors.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.md),
          hoverColor: context.colors.primary.withValues(alpha: 0.07),
          splashColor: context.colors.primary.withValues(alpha: 0.10),
          highlightColor: Colors.transparent,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 11),
            child: Row(children: [
              Icon(icon, size: 22, color: danger ? color : context.colors.onSurfaceVariant),
              const SizedBox(width: Space.lg),
              Expanded(child: Text(label, style: context.text.bodyLarge?.copyWith(color: color, fontWeight: FontWeight.w500))),
              if (count > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: context.colors.error, borderRadius: BorderRadius.circular(Radii.pill)),
                  child: Text(count > 99 ? '99+' : '$count', style: context.text.labelSmall?.copyWith(color: context.colors.onError)),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

// ---- "Just arrived" banner ---------------------------------------------------------------------

OverlayEntry? _banner;

/// Slides a notification in from the top while the app is open. Tap opens it; × or an upward swipe
/// closes it, and it leaves by itself after six seconds. Only one shows at a time.
void showNoticeBanner(BuildContext context, {required IconData icon, required String title, String? body, Color? tint, required VoidCallback onOpen}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  _banner?.remove();
  late final OverlayEntry entry;
  void close() {
    if (_banner == entry) _banner = null;
    if (entry.mounted) entry.remove();
  }

  entry = OverlayEntry(
    builder: (_) => _NoticeBanner(
      icon: icon,
      title: title,
      body: body,
      tint: tint,
      onClose: close,
      onOpen: () {
        close();
        onOpen();
      },
    ),
  );
  _banner = entry;
  overlay.insert(entry);
}

class _NoticeBanner extends StatefulWidget {
  const _NoticeBanner({required this.icon, required this.title, required this.body, required this.tint, required this.onClose, required this.onOpen});
  final IconData icon;
  final String title;
  final String? body;
  final Color? tint;
  final VoidCallback onClose, onOpen;

  @override
  State<_NoticeBanner> createState() => _NoticeBannerState();
}

class _NoticeBannerState extends State<_NoticeBanner> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 320), reverseDuration: const Duration(milliseconds: 220))..forward();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 6), _leave);
  }

  Future<void> _leave() async {
    _timer?.cancel();
    if (!mounted) return;
    await _c.reverse();
    widget.onClose();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tint = widget.tint ?? context.colors.primary;
    final slide = Tween(begin: const Offset(0, -1.2), end: Offset.zero).animate(CurvedAnimation(parent: _c, curve: Curves.easeOutBack, reverseCurve: Curves.easeIn));
    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.md, 0),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SlideTransition(
              position: slide,
              child: FadeTransition(
                opacity: _c,
                child: Dismissible(
                  key: const ValueKey('notice'),
                  direction: DismissDirection.up,
                  onDismissed: (_) {
                    _timer?.cancel();
                    widget.onClose();
                  },
                  child: Material(
                    elevation: 8,
                    shadowColor: Colors.black45,
                    color: context.colors.surface,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.lg), side: BorderSide(color: tint.withValues(alpha: 0.35))),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: widget.onOpen,
                      hoverColor: tint.withValues(alpha: 0.05),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.xs, Space.md),
                        child: Row(children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(color: tint.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(Radii.md)),
                            child: Icon(widget.icon, color: tint),
                          ),
                          const SizedBox(width: Space.md),
                          Expanded(
                            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(widget.title, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                              if ((widget.body ?? '').isNotEmpty)
                                Text(widget.body!, style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant), maxLines: 2, overflow: TextOverflow.ellipsis),
                            ]),
                          ),
                          IconButton(tooltip: 'Close', icon: const Icon(Icons.close, size: 20), onPressed: _leave),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
