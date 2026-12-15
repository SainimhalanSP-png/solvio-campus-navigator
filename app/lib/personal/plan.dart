import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../home/home_widgets.dart' show TabPage;
import '../planner/planner_screen.dart';
import '../productivity/focus_screen.dart';
import '../ui/components.dart';
import 'goals.dart';
import 'insights.dart';
import 'life.dart';
import 'personal_screens.dart' show pushPage, openAttendance;
import 'records.dart';
import 'reschedule.dart';
import 'timeblock.dart';
import 'weekly_review.dart';

/// Plan: tasks and calendar, time blocks, habits, goals and the focus timer, plus life admin.
class PlanScreen extends ConsumerWidget {
  const PlanScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = Fmt.isoDate(DateTime.now());
    final blocks = (watchRecords(ref, 'timeblock').valueOrNull ?? const []).where((b) => b.data.s('date') == today && b.data.s('kind') != 'break').toList()
      ..sort((a, b) => a.data.s('start').compareTo(b.data.s('start')));
    final now = '${DateTime.now().hour.toString().padLeft(2, '0')}:${DateTime.now().minute.toString().padLeft(2, '0')}';
    final next = blocks.where((b) => b.data.s('end').compareTo(now) > 0 && !b.data.b('done')).firstOrNull;
    return TabPage(
      title: 'Plan',
      children: [
        AppCard(
          onTap: () => pushPage(context, const TimeBlockScreen()),
          child: Row(children: [
            IconTile(Icons.view_timeline_outlined, color: context.colors.secondary),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(next == null ? 'Plan your day' : 'Up next: ${next.s('title')}', style: context.text.titleSmall),
                Text(
                  next == null
                      ? 'Get a suggested schedule for study, assignments, revision and breaks around your classes.'
                      : '${Fmt.hm(next.data.s('start'))} – ${Fmt.hm(next.data.s('end'))} · ${blocks.where((b) => !b.data.b('done')).length} blocks left today',
                  style: context.text.bodySmall,
                ),
              ]),
            ),
            const Icon(Icons.chevron_right),
          ]),
        ),
        const SizedBox(height: Space.sm),
        const RescheduleBanner(),
        const SectionHeader('Organise'),
        HubGrid(children: [
          HubTile(icon: Icons.event_note_outlined, label: 'Tasks and calendar', caption: 'Day, week, month', onTap: () => pushPage(context, const PlannerScreen())),
          HubTile(icon: Icons.view_timeline_outlined, label: 'Time blocking', caption: 'Smart day plan', onTap: () => pushPage(context, const TimeBlockScreen())),
          HubTile(icon: Icons.timer_outlined, label: 'Focus timer', caption: 'Pomodoro', onTap: () => pushPage(context, const FocusScreen())),
          HubTile(icon: Icons.local_fire_department_outlined, label: 'Habits', caption: '7, 30, 90-day challenges', onTap: () => pushPage(context, const ChallengesScreen())),
          HubTile(icon: Icons.flag_outlined, label: 'Goals', caption: 'Short and long term', onTap: () => pushPage(context, const GoalsScreen())),
          HubTile(icon: Icons.rate_review_outlined, label: 'Weekly review', caption: 'Reflect and reset', onTap: () => pushPage(context, const WeeklyReviewScreen())),
          HubTile(icon: Icons.update, label: 'Catch up', caption: 'Reschedule what slipped', onTap: () => openReschedule(context, ref)),
          HubTile(icon: Icons.how_to_reg_outlined, label: 'Attendance', caption: 'Mark a day', onTap: () => openAttendance(context)),
        ]),
        const SectionHeader('Life'),
        HubGrid(children: [
          HubTile(icon: Icons.auto_stories_outlined, label: 'Journal', caption: 'Reflections and mood', onTap: () => pushPage(context, const JournalScreen())),
          HubTile(icon: Icons.account_balance_wallet_outlined, label: 'Expenses', caption: 'Budgets and reports', onTap: () => pushPage(context, const ExpensesScreen())),
          HubTile(icon: Icons.insights, label: 'Insights', caption: 'Your productivity', onTap: () => pushPage(context, const InsightsScreen())),
        ]),
        const GoalsWidget(),
      ],
    );
  }
}
