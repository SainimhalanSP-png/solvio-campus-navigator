import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../academics/course_detail.dart';
import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../productivity/focus_screen.dart';
import '../shell/shell_state.dart';
import '../ui/components.dart';
import 'home_widgets.dart';

/// Student "Today": a daily briefing built from the student's own data only.
class StudentHome extends ConsumerWidget {
  const StudentHome({super.key});

  static const _paths = ['/student/dashboard', '/student/academics', '/campus/emergency', '/me/habits'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dash = ref.watch(getJson('/student/dashboard'));
    return TabPage(
      title: 'Today',
      onRefresh: () async {
        for (final p in _paths) {
          ref.invalidate(getJson(p));
        }
        await ref.read(getJson('/student/dashboard').future);
      },
      children: [
        AsyncView(
          dash,
          onRetry: () => ref.invalidate(getJson('/student/dashboard')),
          loading: const LoadingSkeleton(padding: EdgeInsets.zero),
          builder: (raw) => _content(context, ref, (raw as Map).cast<String, dynamic>()),
        ),
      ],
    );
  }

  String _briefing(Json d) {
    final today = d.l('today').where((o) => o.s('status') != 'cancelled').toList();
    final dueSoon = d.l('deadlines').where((x) => (x.t('dueAt') ?? DateTime(2100)).difference(DateTime.now()).inHours < 48).length;
    final parts = <String>[
      if (today.isEmpty) 'No classes today' else '${today.length} class${today.length == 1 ? '' : 'es'} today',
      if (dueSoon > 0) '$dueSoon thing${dueSoon == 1 ? '' : 's'} due in the next two days',
      if (d.m('attendance').l('atRisk').any((c) => c.s('status') == 'critical')) 'one course needs attendance attention',
    ];
    final s = parts.join(', ');
    return '${s[0].toUpperCase()}${s.substring(1)}.';
  }

  Widget _content(BuildContext context, WidgetRef ref, Json d) {
    final att = d.m('attendance');
    final atRisk = att.l('atRisk');
    final changes = [
      ...d.l('today'),
      if (d.mo('nextClass') != null) d.m('nextClass'),
    ].where((o) => o.s('status') == 'cancelled' || o.s('status') == 'roomChanged').toList();

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TodayHeader(briefing: _briefing(d)),
      const SizedBox(height: Space.lg),
      const SafetyBanner(),
      NextClassCard(next: d.mo('nextClass')),
      const SizedBox(height: Space.lg),

      // ---- At a glance -----------------------------------------------------------------------
      Row(children: [
        Expanded(
          child: StatCard(
            label: 'Attendance',
            value: Fmt.pct(att.d('percent')),
            caption: 'Target ${att.d('target').round()}%',
            icon: Icons.fact_check_outlined,
            tone: att.d('percent') < att.d('target') ? Tone.danger : Tone.success,
            onTap: () => ref.read(shellTabProvider.notifier).go(Tabs.third),
          ),
        ),
        const SizedBox(width: Space.md),
        Expanded(child: _ExamCountdown()),
      ]),

      if (changes.isNotEmpty) ...[
        const SectionHeader('Changes to your timetable'),
        for (final c in changes)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.sm),
            child: AppCard(
              padding: const EdgeInsets.all(Space.md),
              child: Row(children: [
                IconTile(c.s('status') == 'cancelled' ? Icons.event_busy : Icons.swap_horiz,
                    color: c.s('status') == 'cancelled' ? context.tones.danger : context.tones.warning),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${c.s('code')} ${c.s('status') == 'cancelled' ? 'cancelled' : 'moved to ${c.s('room')}'}', style: context.text.titleSmall),
                    Text('${Fmt.day(parseDate(c.s('date')))} · ${Fmt.hm(c.s('start'))}${c.so('note') != null ? ' · ${c.s('note')}' : ''}',
                        style: context.text.bodySmall),
                  ]),
                ),
              ]),
            ),
          ),
      ],

      SectionHeader('Today', subtitle: d.l('freePeriods').isEmpty ? null : 'Free periods are shown in green'),
      AppCard(
        padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.sm),
        child: DayTimeline(items: d.l('today'), free: d.l('freePeriods'), onTap: (o) => _openCourse(context, o.s('courseId'))),
      ),

      if (atRisk.isNotEmpty) ...[
        SectionHeader('Attendance to watch', actionLabel: 'Plan', onAction: () => ref.read(shellTabProvider.notifier).go(Tabs.third)),
        for (final c in atRisk)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.sm),
            child: AppCard(
              onTap: () => _openCourse(context, c.s('courseId')),
              padding: const EdgeInsets.all(Space.md),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text('${c.s('code')} · ${c.s('name')}', style: context.text.titleSmall)),
                  Text(Fmt.pct(c.d('percent')), style: context.text.titleSmall),
                ]),
                const SizedBox(height: Space.sm),
                MeterBar(value: c.d('percent') / 100, target: c.d('target') / 100,
                    color: c.s('status') == 'critical' ? context.tones.danger : context.tones.warning),
                const SizedBox(height: Space.sm),
                Text(
                  c.s('status') == 'critical'
                      ? 'Attend the next ${c.i('needed')} class${c.i('needed') == 1 ? '' : 'es'} in a row to get back to ${c.d('target').round()}%.'
                      : c.i('canMiss') == 0
                          ? "You can't miss the next class without dropping below ${c.d('target').round()}%."
                          : 'You can miss ${c.i('canMiss')} more — no more than that.',
                  style: context.text.bodySmall,
                ),
              ]),
            ),
          ),
      ],

      SectionHeader('Coming up', actionLabel: 'Planner', onAction: () => ref.read(shellTabProvider.notifier).go(Tabs.planner)),
      if (d.l('deadlines').isEmpty)
        const AppCard(child: EmptyState(icon: Icons.task_alt, title: 'Nothing due soon', compact: true))
      else
        AppCard(
          padding: const EdgeInsets.symmetric(vertical: Space.xs),
          child: Column(children: [
            for (final x in d.l('deadlines')) _DeadlineRow(x),
          ]),
        ),

      const SectionHeader('Habits'),
      const _HabitStrip(),

      if (d.l('announcements').isNotEmpty) ...[
        const SectionHeader('From your teachers'),
        for (final a in d.l('announcements'))
          Padding(
            padding: const EdgeInsets.only(bottom: Space.sm),
            child: AppCard(
              padding: const EdgeInsets.all(Space.md),
              onTap: a.so('courseId') == null ? null : () => _openCourse(context, a.s('courseId')),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  if (a.b('pinned')) Padding(padding: const EdgeInsets.only(right: 6), child: Icon(Icons.push_pin, size: 16, color: context.tones.accent)),
                  Expanded(child: Text(a.s('title'), style: context.text.titleSmall)),
                  if (a.so('courseCode') != null) StatusBadge(a.s('courseCode'), dense: true),
                ]),
                const SizedBox(height: 4),
                Text(a.s('body'), style: context.text.bodyMedium, maxLines: 3, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 4),
                Text('${a.s('author')} · ${Fmt.relative((a.t('createdAt') ?? DateTime.now()))}', style: context.text.labelSmall?.copyWith(color: context.colors.onSurfaceVariant)),
              ]),
            ),
          ),
      ],

      const SizedBox(height: Space.lg),
      AppCard(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FocusScreen())),
        child: Row(children: [
          IconTile(Icons.timer_outlined, color: context.tones.accent),
          const SizedBox(width: Space.md),
          const Expanded(child: Text('Start a focus session')),
          const Icon(Icons.chevron_right),
        ]),
      ),
    ]);
  }

  void _openCourse(BuildContext context, String id) {
    if (id.isEmpty) return;
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => StudentCourseScreen(courseId: id)));
  }
}

class _DeadlineRow extends ConsumerWidget {
  const _DeadlineRow(this.x);
  final Json x;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final due = (x.t('dueAt') ?? DateTime.now());
    final hours = due.difference(DateTime.now()).inHours;
    final tone = hours < 24 ? Tone.danger : (hours < 72 ? Tone.warning : Tone.neutral);
    final personal = x.s('source') == 'personal';
    return ListTile(
      leading: Icon(
          personal
              ? Icons.check_box_outline_blank
              : switch (x.s('type')) {
                  'exam' => Icons.edit_note,
                  'quiz' => Icons.quiz_outlined,
                  'project' => Icons.workspaces_outline,
                  _ => Icons.assignment_outlined,
                },
          color: tone.of(context)),
      title: Text(x.s('title'), maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(personal ? 'Your task' : '${x.s('code')} · ${x.s('type')}'),
      trailing: StatusBadge(hours < 24 ? 'in ${Fmt.countdown(due.difference(DateTime.now()))}' : Fmt.day(due), tone: tone, dense: true),
    );
  }
}

/// Counts down to the next dated, ungraded assessment across the student's courses.
class _ExamCountdown extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.watch(getJson('/student/academics')).valueOrNull;
    (String, String, DateTime)? next;
    if (a is Map) {
      for (final c in asJsonList(a['courses'])) {
        for (final comp in c.l('components')) {
          final date = comp.so('date') == null ? null : DateTime.tryParse(comp.s('date'));
          if (date == null || comp['score'] != null || date.isBefore(DateTime.now().subtract(const Duration(days: 1)))) continue;
          if (next == null || date.isBefore(next.$3)) next = (c.s('code'), comp.s('name'), date);
        }
      }
    }
    final days = next == null ? null : DateTime(next.$3.year, next.$3.month, next.$3.day).difference(DateUtils.dateOnly(DateTime.now())).inDays;
    return StatCard(
      label: next == null ? 'Next assessment' : '${next.$1} ${next.$2}',
      value: days == null ? '—' : (days <= 0 ? 'Today' : '$days day${days == 1 ? '' : 's'}'),
      caption: next == null ? 'Nothing scheduled' : Fmt.day(next.$3),
      icon: Icons.hourglass_bottom,
      tone: days != null && days <= 3 ? Tone.warning : Tone.accent,
      onTap: () => ref.read(shellTabProvider.notifier).go(Tabs.planner),
    );
  }
}

class _HabitStrip extends ConsumerWidget {
  const _HabitStrip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = ref.watch(getJson('/me/habits'));
    final today = Fmt.isoDate(DateTime.now());
    return AsyncView(h, compact: true, builder: (raw) {
      final list = asJsonList(raw);
      if (list.isEmpty) return const Text('Add habits from More → Habits.');
      return Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
        for (final x in list)
          FilterChip(
            label: Text(x.s('name')),
            selected: ((x['days'] as List?) ?? const []).contains(today),
            onSelected: (_) => guard(context, () => ref.act((api) => api.post('/me/habits/${x.s('id')}/toggle', {'day': today}), refresh: ['/me/habits'])),
          ),
      ]);
    });
  }
}
