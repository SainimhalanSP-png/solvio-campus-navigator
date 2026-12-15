import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../productivity/files_screen.dart';
import '../productivity/notes_screen.dart';
import '../shell/shell_state.dart';
import '../ui/components.dart';
import 'goals.dart';
import 'insights.dart';
import 'flashcards.dart' show CardsDueWidget;
import 'life.dart';
import 'personal_screens.dart';
import 'records.dart';
import '../shell/shell_chrome.dart';

/// Home for the personal space: a daily briefing, today's priorities, a shortcut grid and widgets the
/// person picks and orders themselves.

const _tasks = '/me/tasks';
const _focus = '/me/study-sessions/stats';

/// Widgets the home screen can show, in their default order.
const homeWidgets = <(String, String, IconData)>[
  ('classes', 'Classes today', Icons.schedule),
  ('deadlines', 'Coming up', Icons.assignment_outlined),
  ('attendance', 'Attendance to watch', Icons.how_to_reg_outlined),
  ('goals', 'Goals in progress', Icons.flag_outlined),
  ('cards', 'Flashcards due', Icons.style_outlined),
  ('habits', 'Habit streaks', Icons.local_fire_department_outlined),
  ('spending', 'Spending this month', Icons.account_balance_wallet_outlined),
  ('week', 'Focus this week', Icons.bar_chart),
  ('clock', 'Date and time', Icons.access_time),
];
const _defaultOn = ['classes', 'deadlines', 'attendance', 'goals', 'cards', 'week'];

class PersonalHome extends ConsumerWidget {
  const PersonalHome({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    // Signing out: this screen is still fading away for a moment with no account.
    if (s == null) return const SizedBox.shrink();
    final layout = watchRecords(ref, 'layout').valueOrNull?.where((r) => r.s('title') == 'home').firstOrNull;
    final widgets = layout == null ? _defaultOn : layout.data.l('widgets').map((e) => e.s('id')).toList();
    final now = DateTime.now();
    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () async {
          refreshPersonal(ref);
          for (final p in [_tasks, _focus, recordsPath('goal'), recordsPath('card'), recordsPath('expense'), '/me/habits']) {
            ref.invalidate(getJson(p));
          }
          await ref.read(getJson(overviewPath).future);
        },
        child: ListView(padding: Space.page.copyWith(top: MediaQuery.paddingOf(context).top + Space.md, bottom: 96), children: [
          Readable(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (MediaQuery.sizeOf(context).width < 840) ...[
                  Transform.translate(offset: const Offset(-8, -4), child: const ShellMenuButton()),
                  const SizedBox(width: Space.xxs),
                ],
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${Fmt.greeting()}, ${s.firstName}!', style: context.text.titleLarge),
                    const SizedBox(height: 2),
                    Text('${DateFormat('EEEE').format(now).toUpperCase()} · YOUR PERSONAL SPACE',
                        style: context.text.labelSmall?.copyWith(color: context.colors.onSurfaceVariant, letterSpacing: 1.1)),
                  ]),
                ),
                IconButton(tooltip: 'Customise home', icon: const Icon(Icons.tune), onPressed: () => _customise(context, ref, widgets, layout)),
                if (MediaQuery.sizeOf(context).width < 840) const BellButton(),
              ]),
              const SizedBox(height: Space.xs),
              Text('Make today count.', style: context.text.headlineMedium),
              const SizedBox(height: Space.lg),
              const _TodayTiles(),
              const SizedBox(height: Space.lg),
              const _Priorities(),
              const SectionHeader('Your workspace'),
              HubGrid(children: [
                HubTile(icon: Icons.menu_book_outlined, label: 'Learn', onTap: () => ref.read(shellTabProvider.notifier).go(PersonalTabs.learn)),
                HubTile(icon: Icons.calendar_month_outlined, label: 'Plan', onTap: () => ref.read(shellTabProvider.notifier).go(PersonalTabs.plan)),
                HubTile(icon: Icons.edit_note, label: 'Notes', onTap: () => _push(context, const NotesScreen())),
                HubTile(icon: Icons.track_changes, label: 'Goals', onTap: () => _push(context, const GoalsScreen())),
                HubTile(icon: Icons.insights, label: 'Insights', onTap: () => _push(context, const InsightsScreen())),
                HubTile(icon: Icons.folder_outlined, label: 'Files', onTap: () => _push(context, const FilesScreen())),
              ]),
              for (final w in widgets) _widget(context, ref, w),
              const SizedBox(height: Space.md),
              Center(
                child: TextButton.icon(onPressed: () => _customise(context, ref, widgets, layout), icon: const Icon(Icons.dashboard_customize_outlined), label: const Text('Choose what Home shows')),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _widget(BuildContext context, WidgetRef ref, String id) => switch (id) {
        'classes' => const _ClassesToday(),
        'deadlines' => const _Deadlines(),
        'attendance' => const _AttendanceWatch(),
        'goals' => const GoalsWidget(),
        'cards' => const CardsDueWidget(),
        'habits' => const _HabitStreaks(),
        'spending' => const SpendingWidget(),
        'week' => const FocusWeekWidget(),
        'clock' => const _Clock(),
        _ => const SizedBox.shrink(),
      };

  Future<void> _customise(BuildContext context, WidgetRef ref, List<String> current, Json? layout) async {
    // A saved layout may name a widget that no longer exists: drop it instead of failing.
    final known = {for (final w in homeWidgets) w.$1};
    final kept = current.where(known.contains).toList();
    final order = [...kept, for (final w in homeWidgets) if (!kept.contains(w.$1)) w.$1];
    final on = {...kept};
    await showAppSheet(context, scroll: false, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('Choose what Home shows', style: ctx.text.titleLarge),
                Text('Switch widgets on or off, and drag to reorder.', style: ctx.text.bodySmall),
                const SizedBox(height: Space.sm),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.55),
                  child: ReorderableListView(
                    shrinkWrap: true,
                    buildDefaultDragHandles: false,
                    onReorderItem: (a, b) => setState(() => order.insert(b, order.removeAt(a))),
                    children: [
                      for (var i = 0; i < order.length; i++)
                        Builder(key: ValueKey(order[i]), builder: (_) {
                          final w = homeWidgets.firstWhere((x) => x.$1 == order[i]);
                          return Bleed(child: SwitchListTile(
                            contentPadding: tileInset,
                            secondary: ReorderableDragStartListener(index: i, child: Icon(Icons.drag_indicator, semanticLabel: 'Drag to reorder ${w.$2}')),
                            title: Row(children: [Icon(w.$3, size: 20), const SizedBox(width: Space.sm), Expanded(child: Text(w.$2))]),
                            value: on.contains(w.$1),
                            onChanged: (v) => setState(() => v ? on.add(w.$1) : on.remove(w.$1)),
                          ));
                        }),
                    ],
                  ),
                ),
                const SizedBox(height: Space.md),
                PrimaryButton(
                  label: 'Save',
                  onPressed: () async {
                    final ok = await guard(
                      ctx,
                      () => saveRecord(ref, id: layout?.s('id'), kind: 'layout', title: 'home', data: {
                        'widgets': [for (final id in order) if (on.contains(id)) {'id': id}],
                      }),
                    );
                    if (ok && ctx.mounted) Navigator.pop(ctx);
                  },
                ),
              ]),
            ),
          );
        }));
  }
}

void _push(BuildContext context, Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// Today's priorities: tasks due today (or overdue) plus anything finished today.
List<Json> todaysPriorities(List<Json> tasks) {
  final now = DateTime.now();
  final endOfToday = DateTime(now.year, now.month, now.day, 23, 59, 59);
  return tasks.where((t) {
    final due = t.t('dueAt');
    final doneAt = t.t('doneAt');
    if (t.b('done')) return doneAt != null && _sameDay(doneAt, now);
    return due != null && !due.isAfter(endOfToday);
  }).toList()
    ..sort((a, b) {
      if (a.b('done') != b.b('done')) return a.b('done') ? 1 : -1;
      return (a.t('dueAt') ?? now).compareTo(b.t('dueAt') ?? now);
    });
}

class _TodayTiles extends ConsumerWidget {
  const _TodayTiles();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = asJsonList(ref.watch(getJson(_tasks)).valueOrNull);
    final focus = (ref.watch(getJson(_focus)).valueOrNull as Map?)?.cast<String, dynamic>();
    final p = todaysPriorities(tasks);
    final done = p.where((t) => t.b('done')).length;
    final minutes = focus?.i('today') ?? 0;
    final dark = context.isDark;
    Widget tile(IconData icon, String value, String label, Color bg, Color accent, VoidCallback onTap) => Expanded(
          child: Semantics(
            button: true,
            label: '$label: $value',
            excludeSemantics: true,
            child: Material(
              color: bg,
              borderRadius: BorderRadius.circular(Radii.md),
              child: InkWell(
                borderRadius: BorderRadius.circular(Radii.md),
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.all(Space.md),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(icon, color: accent),
                    const SizedBox(height: Space.md),
                    Text(value, style: context.text.headlineSmall?.copyWith(color: Colors.white)),
                    Text(label, style: context.text.bodySmall?.copyWith(color: Colors.white.withValues(alpha: 0.85))),
                  ]),
                ),
              ),
            ),
          ),
        );
    return Row(children: [
      tile(Icons.track_changes, p.isEmpty ? '0' : '$done/${p.length}', p.isEmpty ? 'Priorities today' : 'Daily goals done',
          dark ? const Color(0xFF26375C) : Palette.navy, const Color(0xFFA9BDF0), () => ref.read(shellTabProvider.notifier).go(PersonalTabs.plan)),
      const SizedBox(width: Space.sm),
      tile(Icons.timer_outlined, minutes >= 60 ? '${(minutes / 60).toStringAsFixed(1)}h' : '${minutes}m', 'Focus time today',
          dark ? const Color(0xFF225443) : Palette.forest, const Color(0xFF8FE0C0), () => _push(context, const InsightsScreen())),
    ]);
  }
}

class _Priorities extends ConsumerStatefulWidget {
  const _Priorities();

  @override
  ConsumerState<_Priorities> createState() => _PrioritiesState();
}

class _PrioritiesState extends ConsumerState<_Priorities> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final title = _c.text.trim();
    if (title.isEmpty) return;
    final now = DateTime.now();
    final ok = await guard(
      context,
      () => ref.act((api) => api.post(_tasks, {'title': title, 'priority': 'high', 'dueAt': DateTime(now.year, now.month, now.day, 23, 0).toUtc().toIso8601String()}), refresh: [_tasks]),
    );
    if (ok && mounted) _c.clear();
  }

  @override
  Widget build(BuildContext context) {
    final tasks = ref.watch(getJson(_tasks));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text("Today's priorities", style: context.text.titleMedium),
      const SizedBox(height: Space.sm),
      AppCard(
        padding: const EdgeInsets.symmetric(vertical: Space.xs),
        child: AsyncView(tasks, compact: true, builder: (raw) {
          final p = todaysPriorities(asJsonList(raw));
          return Column(children: [
            if (p.isEmpty)
              Padding(
                padding: const EdgeInsets.all(Space.md),
                child: Text('Nothing due today. Add the few things that would make today a good day.', style: context.text.bodySmall),
              ),
            for (final t in p)
              CheckboxListTile(
                controlAffinity: ListTileControlAffinity.leading,
                value: t.b('done'),
                onChanged: (v) {
                  haptic(ref);
                  guard(context, () => ref.act((api) => api.put('$_tasks/${t.s('id')}', {'done': v}), refresh: [_tasks]));
                },
                title: Text(
                  t.s('title'),
                  style: t.b('done') ? TextStyle(decoration: TextDecoration.lineThrough, color: context.colors.onSurfaceVariant) : null,
                ),
                subtitle: !t.b('done') && (t.t('dueAt')?.isBefore(DateTime.now().subtract(const Duration(hours: 12))) ?? false)
                    ? Row(children: [Icon(Icons.history, size: 14, color: context.tones.warning), const SizedBox(width: 4), const Text('Overdue')])
                    : null,
              ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.md, 0, Space.xs, 0),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _c,
                    decoration: const InputDecoration(hintText: 'Add a priority for today', border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, filled: false),
                    textCapitalization: TextCapitalization.sentences,
                    onSubmitted: (_) => _add(),
                  ),
                ),
                IconButton(tooltip: 'Add priority', icon: const Icon(Icons.add_circle_outline), onPressed: _add),
              ]),
            ),
          ]);
        }),
      ),
    ]);
  }
}

class _ClassesToday extends ConsumerWidget {
  const _ClassesToday();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(getJson(timetableToday()));
    final list = asJsonList(today.valueOrNull);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader('Classes today', actionLabel: 'Mark attendance', onAction: () => openAttendance(context)),
      AsyncView(today, compact: true, builder: (_) {
        if (list.isEmpty) {
          return EmptyState(
            icon: Icons.event_available,
            title: 'No classes today',
            message: 'Add weekly class times to a course in Learn and they show up here.',
            compact: true,
            actionLabel: 'Mark attendance for another day',
            onAction: () => openAttendance(context),
          );
        }
        final now = DateTime.now();
        return AppCard(
          padding: const EdgeInsets.symmetric(vertical: Space.sm, horizontal: Space.md),
          child: Column(children: [
            for (var i = 0; i < list.length; i++)
              TimelineTile(
                time: Fmt.hm(list[i].s('start')),
                endTime: Fmt.hm(list[i].s('end')),
                title: list[i].s('code') == list[i].s('subject') || list[i].s('code').isEmpty ? list[i].s('subject') : '${list[i].s('code')} · ${list[i].s('subject')}',
                subtitle: [list[i].so('room'), list[i].so('kind')].whereType<String>().where((x) => x.isNotEmpty).join(' · '),
                isFirst: i == 0,
                isLast: i == list.length - 1,
                dimmed: Fmt.at(list[i].s('date'), list[i].s('end')).isBefore(now),
              ),
            const SizedBox(height: Space.sm),
            PrimaryButton(label: "Mark today's attendance", icon: Icons.how_to_reg_outlined, tonal: true, onPressed: () => openAttendance(context)),
            const SizedBox(height: Space.xs),
          ]),
        );
      }),
    ]);
  }
}

class _Deadlines extends ConsumerWidget {
  const _Deadlines();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final o = (ref.watch(getJson(overviewPath)).valueOrNull as Map?)?.cast<String, dynamic>();
    final todayIso = Fmt.isoDate(DateTime.now());
    final items = <(Json, Json)>[
      if (o != null)
        for (final t in o.l('terms'))
          for (final c in t.l('courses'))
            for (final a in c.l('assessments'))
              if (a['score'] == null && !a.b('submitted') && a.so('dueDate') != null && a.s('dueDate').compareTo(todayIso) >= 0) (c, a),
    ]..sort((x, y) => x.$2.s('dueDate').compareTo(y.$2.s('dueDate')));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionHeader('Coming up'),
      if (items.isEmpty)
        const EmptyState(icon: Icons.assignment_outlined, title: 'No exams or deadlines', message: 'Give an assessment a date in Learn to see it here.', compact: true)
      else
        AppCard(
          padding: const EdgeInsets.symmetric(vertical: Space.xs),
          child: Column(children: [
            for (final (c, a) in items.take(5))
              ListTile(
                leading: Icon(assessmentIcon(a.s('type')), color: courseColor(context, c)),
                title: Text(a.s('name')),
                subtitle: Text('${courseLabel(c)} · ${daysUntil(parseDate(a.s('dueDate')))}'),
                trailing: Text(Fmt.day(parseDate(a.s('dueDate'))), style: context.text.labelMedium),
                onTap: () => _push(context, PersonalCourseScreen(courseId: c.s('id'))),
              ),
          ]),
        ),
    ]);
  }
}

IconData assessmentIcon(String type) => switch (type) {
      'exam' => Icons.edit_document,
      'quiz' => Icons.quiz_outlined,
      'assignment' => Icons.assignment_outlined,
      'project' => Icons.rocket_launch_outlined,
      'lab' => Icons.science_outlined,
      _ => Icons.event_note_outlined,
    };

String daysUntil(DateTime d) {
  final now = DateTime.now();
  final days = DateTime(d.year, d.month, d.day).difference(DateTime(now.year, now.month, now.day)).inDays;
  if (days < 0) return '${-days} day${days == -1 ? '' : 's'} ago';
  if (days == 0) return 'today';
  if (days == 1) return 'tomorrow';
  return 'in $days days';
}

class _AttendanceWatch extends ConsumerWidget {
  const _AttendanceWatch();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final o = (ref.watch(getJson(overviewPath)).valueOrNull as Map?)?.cast<String, dynamic>();
    if (o == null || o.l('terms').isEmpty) return const SizedBox.shrink();
    final low = o.l('terms').last.l('courses').where((c) {
      final a = c.m('attendance');
      return a.i('held') > 0 && a.d('percent') < a.d('target');
    }).toList();
    final tracked = o.l('terms').last.l('courses').any((c) => c.m('attendance').i('held') > 0);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionHeader('Attendance to watch'),
      if (!tracked)
        EmptyState(
          icon: Icons.how_to_reg_outlined,
          title: 'Attendance not tracked yet',
          message: 'Mark a day: pick the date, then how many classes each subject had and how many you went to.',
          compact: true,
          actionLabel: 'Mark attendance',
          onAction: () => openAttendance(context),
        )
      else if (low.isEmpty)
        AppCard(
          child: Row(children: [
            Icon(Icons.check_circle_outline, color: context.tones.success),
            const SizedBox(width: Space.md),
            const Expanded(child: Text('Every subject is at or above your target.')),
          ]),
        )
      else
        for (final c in low)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.sm),
            child: AppCard(
              onTap: () => _push(context, PersonalCourseScreen(courseId: c.s('id'))),
              child: Row(children: [
                IconTile(Icons.warning_amber_rounded, color: context.tones.warning),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${courseLabel(c)} is at ${Fmt.pct(c.m('attendance').d('percent'))}', style: context.text.titleSmall),
                    Text(attendanceRecovery(c.m('attendance')), style: context.text.bodySmall),
                  ]),
                ),
              ]),
            ),
          ),
    ]);
  }
}

class _HabitStreaks extends ConsumerWidget {
  const _HabitStreaks();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final habits = asJsonList(ref.watch(getJson('/me/habits')).valueOrNull);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader('Habit streaks', actionLabel: 'Open', onAction: () => _push(context, const ChallengesScreen())),
      if (habits.isEmpty)
        EmptyState(icon: Icons.local_fire_department_outlined, title: 'No habits yet', message: 'Small daily routines, with streaks and challenges.', compact: true,
            actionLabel: 'Start a habit', onAction: () => _push(context, const ChallengesScreen()))
      else
        AppCard(
          padding: const EdgeInsets.symmetric(vertical: Space.xs),
          child: Column(children: [
            for (final h in habits.take(5))
              ListTile(
                leading: const Icon(Icons.local_fire_department_outlined),
                title: Text(h.s('name')),
                trailing: Text('${habitStreak(h)} day streak', style: context.text.labelLarge),
              ),
          ]),
        ),
    ]);
  }
}

class _Clock extends StatelessWidget {
  const _Clock();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: Space.lg),
      child: StreamBuilder<DateTime>(
        stream: Stream.periodic(const Duration(seconds: 20), (_) => DateTime.now()),
        initialData: DateTime.now(),
        builder: (context, snap) {
          final t = snap.data ?? DateTime.now();
          return AppCard(
            child: Row(children: [
              Text(DateFormat.jm().format(t), style: context.text.headlineMedium),
              const Spacer(),
              Text(DateFormat('EEE d MMMM').format(t), style: context.text.titleSmall),
            ]),
          );
        },
      ),
    );
  }
}
