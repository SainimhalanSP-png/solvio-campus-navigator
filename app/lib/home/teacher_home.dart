import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../shell/shell_state.dart';
import '../teacher/attendance_sheet.dart';
import '../teacher/course_manage.dart';
import '../ui/components.dart';
import 'home_widgets.dart';

/// Teacher "Today": the teacher's own classes and the things only they can act on. No student-private
/// data is shown beyond what a teacher of that course is entitled to (attendance and marks summaries).
class TeacherHome extends ConsumerWidget {
  const TeacherHome({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dash = ref.watch(getJson('/teacher/dashboard'));
    return TabPage(
      title: 'Today',
      onRefresh: () async {
        ref.invalidate(getJson('/teacher/dashboard'));
        ref.invalidate(getJson('/campus/emergency'));
        await ref.read(getJson('/teacher/dashboard').future);
      },
      children: [
        AsyncView(dash,
            onRetry: () => ref.invalidate(getJson('/teacher/dashboard')),
            loading: const LoadingSkeleton(padding: EdgeInsets.zero),
            builder: (raw) => _content(context, ref, (raw as Map).cast<String, dynamic>())),
      ],
    );
  }

  Widget _content(BuildContext context, WidgetRef ref, Json d) {
    final today = d.l('today').where((o) => o.s('status') != 'cancelled').toList();
    final pending = d.l('pendingAttendance');
    final briefing = [
      today.isEmpty ? 'No classes today' : 'You teach ${today.length} class${today.length == 1 ? '' : 'es'} today',
      if (pending.isNotEmpty) '${pending.length} still need${pending.length == 1 ? 's' : ''} attendance',
      if (d.i('atRiskTotal') > 0) '${d.i('atRiskTotal')} student${d.i('atRiskTotal') == 1 ? '' : 's'} could use a check-in',
    ].join(', ');
    final next = d.mo('nextClass');

    void openAttendance(Json o) => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => AttendanceSheet(courseId: o.s('courseId'), slotId: o.s('slotId'), date: o.s('date'), title: '${o.s('code')} · ${o.s('subject')}')));

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TodayHeader(briefing: '$briefing.'),
      const SizedBox(height: Space.lg),
      const SafetyBanner(),
      NextClassCard(
        next: next,
        teacher: true,
        onTakeAttendance: next == null || occurrenceStart(next).isAfter(DateTime.now()) ? null : () => openAttendance(next),
      ),

      if (pending.isNotEmpty) ...[
        const SectionHeader('Attendance to take'),
        for (final o in pending)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.sm),
            child: AppCard(
              color: context.tones.warning.withValues(alpha: 0.08),
              padding: const EdgeInsets.all(Space.md),
              onTap: () => openAttendance(o),
              child: Row(children: [
                IconTile(Icons.fact_check_outlined, color: context.tones.warning),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${o.s('code')} · ${o.s('subject')}', style: context.text.titleSmall),
                    Text('${Fmt.hm(o.s('start'))}–${Fmt.hm(o.s('end'))} · ${o.s('room')}', style: context.text.bodySmall),
                  ]),
                ),
                const Icon(Icons.chevron_right),
              ]),
            ),
          ),
      ],

      const SectionHeader('Your day'),
      AppCard(
        padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.sm),
        child: DayTimeline(items: d.l('today'), onTap: (o) => _openCourse(context, o.s('courseId'))),
      ),

      SectionHeader('Your courses', actionLabel: 'All', onAction: () => ref.read(shellTabProvider.notifier).go(Tabs.third)),
      LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth > 600 ? 3 : 1;
        final courses = d.l('courses');
        return Wrap(spacing: Space.md, runSpacing: Space.md, children: [
          for (final course in courses)
            SizedBox(
              width: (c.maxWidth - Space.md * (cols - 1)) / cols,
              child: AppCard(
                onTap: () => _openCourse(context, course.s('id')),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text(course.s('code'), style: context.text.titleMedium)),
                    if (course.i('atRisk') > 0) StatusBadge('${course.i('atRisk')} at risk', tone: Tone.warning, dense: true),
                  ]),
                  Text(course.s('name'), style: context.text.bodyMedium),
                  const SizedBox(height: Space.md),
                  Row(children: [
                    Expanded(child: _mini(context, '${course.i('students')}', 'students')),
                    Expanded(child: _mini(context, Fmt.pct(course.d('averageAttendance'), 0), 'attendance')),
                  ]),
                ]),
              ),
            ),
        ]);
      }),

      const SectionHeader('Due from your students'),
      if (d.l('upcomingWork').isEmpty)
        const AppCard(child: EmptyState(icon: Icons.assignment_turned_in_outlined, title: 'Nothing due in the next two weeks', compact: true))
      else
        AppCard(
          padding: const EdgeInsets.symmetric(vertical: Space.xs),
          child: Column(children: [
            for (final w in d.l('upcomingWork'))
              ListTile(
                leading: const Icon(Icons.assignment_outlined),
                title: Text(w.s('title')),
                subtitle: Text('${w.s('code')} · due ${Fmt.day((w.t('dueAt') ?? DateTime.now()))} ${Fmt.time((w.t('dueAt') ?? DateTime.now()))}'),
                onTap: () => _openCourse(context, w.s('courseId')),
              ),
          ]),
        ),
    ]);
  }

  Widget _mini(BuildContext context, String v, String l) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(v, style: context.text.titleMedium),
        Text(l, style: context.text.labelSmall?.copyWith(color: context.colors.onSurfaceVariant)),
      ]);

  void _openCourse(BuildContext context, String id) {
    if (id.isEmpty) return;
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => CourseManageScreen(courseId: id)));
  }
}
