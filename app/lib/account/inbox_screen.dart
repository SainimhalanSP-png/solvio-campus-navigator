import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../academics/course_detail.dart';
import '../community/safety.dart';
import '../community/clubs_screen.dart';
import '../community/community_screen.dart';
import '../community/events_screen.dart';
import '../community/groups_screen.dart';
import '../community/lost_found_screen.dart';
import '../community/threads_screen.dart';
import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../shell/shell_state.dart';
import '../shell/reminders.dart';
import '../ui/components.dart';

IconData inboxIcon(String kind) => switch (kind) {
      'cancellation' || 'roomChange' || 'schedule' => Icons.event_busy,
      'attendance' => Icons.fact_check_outlined,
      'grade' => Icons.grade_outlined,
      'announcement' => Icons.campaign_outlined,
      'deadline' || 'coursework' => Icons.assignment_outlined,
      'lostFound' => Icons.manage_search,
      'message' => Icons.chat_outlined,
      'safety' => Icons.warning_amber_rounded,
      _ => Icons.notifications_outlined,
    };

/// The user's own notifications. Each one is addressed to one person by the server.
class InboxScreen extends ConsumerWidget {
  const InboxScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(getJson('/me/notifications'));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Inbox'),
        actions: [
          TextButton(
            onPressed: () => guard(context, () async {
              await ref.act((api) => api.post('/me/notifications/read-all'), refresh: ['/me/notifications']);
              ref.invalidate(unreadCountProvider);
            }),
            child: const Text('Mark all read'),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(getJson('/me/notifications')),
        child: AsyncView(n, onRetry: () => ref.invalidate(getJson('/me/notifications')), builder: (raw) {
          final list = asJsonList(raw);
          if (list.isEmpty) return const _EmptyInbox();
          return ListView.builder(itemCount: list.length, itemBuilder: (context, i) {
            final x = list[i];
            return Readable(
                child: ListTile(
                  leading: Stack(clipBehavior: Clip.none, children: [
                    IconTile(inboxIcon(x.s('kind')), color: x.s('kind') == 'safety' ? context.tones.danger : null),
                    if (x['readAt'] == null)
                      Positioned(right: -2, top: -2, child: Container(width: 10, height: 10, decoration: BoxDecoration(color: context.tones.accent, shape: BoxShape.circle))),
                  ]),
                  title: Text(x.s('title'), style: TextStyle(fontWeight: x['readAt'] == null ? FontWeight.w700 : FontWeight.w400)),
                  subtitle: Text('${x.s('body')}\n${Fmt.relative((x.t('createdAt') ?? DateTime.now()))}'),
                  isThreeLine: true,
                  onTap: () async {
                    if (x['readAt'] == null) {
                      ref.read(apiProvider).post('/me/notifications/${x.s('id')}/read').then((_) {
                        ref.invalidate(getJson('/me/notifications'));
                        ref.invalidate(unreadCountProvider);
                      }).catchError((_) {});
                    }
                    openInboxLink(context, ref, x.so('link'));
                  },
                ),
              );
          });
        }),
      ),
    );
  }

}

/// Opens what a notification points at. Links look like `course:ID`, `post:ID`, `thread:ID`,
/// `timetable:DATE`, `lostfound:ID`, `club:ID`, `event:ID` or `group:ID`; anything else opens the inbox.
void openInboxLink(BuildContext context, WidgetRef ref, String? link, {bool inboxFallback = false}) {
    // "New report to review" goes to moderators and opens the reports list.
    if (link == 'reports' && ((ref.read(sessionProvider)?.isTeacher ?? false) || (ref.read(sessionProvider)?.isAdmin ?? false))) {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ReportsReviewScreen()));
      return;
    }
    if (link == null || !link.contains(':')) {
      if (inboxFallback) Navigator.of(context).push(MaterialPageRoute(builder: (_) => const InboxScreen()));
      return;
    }
    final i = link.indexOf(':');
    final kind = link.substring(0, i), id = link.substring(i + 1);
    final s = ref.read(sessionProvider);
    Widget? page = switch (kind) {
      'course' when s?.isStudent ?? false => StudentCourseScreen(courseId: id),
      'post' => PostScreen(id: id),
      'thread' => ThreadScreen(id: id, title: 'Conversation'),
      'lostfound' => LostFoundItemScreen(id: id, listPath: '/community/lost-found'),
      'club' => ClubScreen(id: id),
      'event' => EventScreen(id: id),
      'group' => GroupChatScreen(groupId: id, name: 'Group'),
      _ => null,
    };
    if (page != null) {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
      return;
    }
    Navigator.of(context).popUntil((r) => r.isFirst);
    switch (kind) {
      case 'timetable':
        ref.read(shellTabProvider.notifier).go((s?.isPersonal ?? false) ? 2 : Tabs.planner);
      case 'attendance':
        ref.read(shellTabProvider.notifier).go(Tabs.third);
      case 'map':
        showOnMap(ref, poiId: id);
    }
}

/// Empty inbox that also says whether this phone is allowed to show alerts, and how to fix it.
class _EmptyInbox extends ConsumerWidget {
  const _EmptyInbox();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FutureBuilder<bool?>(
      future: ref.read(remindersProvider).enabled(),
      builder: (context, snap) {
        final off = snap.data == false;
        return EmptyState(
          icon: off ? Icons.notifications_off_outlined : Icons.notifications_none,
          title: "You're all caught up",
          message: off
              ? "Messages, class changes and safety alerts land here. Notifications are turned off for Solvio on this phone, so you'll only see them when you open the app."
              : 'Messages, class changes, safety alerts and reminders land here. You will also get a notification on this phone.',
          actionLabel: off ? 'Turn on notifications' : null,
          onAction: off
              ? () async {
                  final ok = await ref.read(remindersProvider).requestPermission();
                  if (context.mounted) {
                    toast(context, ok ? 'Notifications are on.' : 'Allow notifications for Solvio in your phone settings, under Apps.');
                  }
                }
              : null,
        );
      },
    );
  }
}
