import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../shell/shell_state.dart';
import '../ui/charts.dart';
import '../ui/components.dart';
import 'academics_screen.dart';

/// A course from the student's side: teacher & office, weekly schedule, their own marks and
/// attendance, and course announcements. Other students' data is never included.
class StudentCourseScreen extends ConsumerWidget {
  const StudentCourseScreen({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '/student/courses/$courseId';
    final c = ref.watch(getJson(path));
    return Scaffold(
      appBar: AppBar(title: Text(c.valueOrNull is Map ? (c.value as Map)['code'] as String? ?? 'Course' : 'Course')),
      body: AsyncView(c, onRetry: () => ref.invalidate(getJson(path)), builder: (raw) {
        final d = (raw as Map).cast<String, dynamic>();
        final p = d.m('progress');
        final att = d.m('attendance');
        final teacher = d.mo('teacher');
        final graded = p.l('components').where((x) => x['score'] != null).toList();
        return ListView(padding: Space.page, children: [
          Readable(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(d.s('name'), style: context.text.headlineSmall),
              const SizedBox(height: 4),
              Text('${d.d('credits').round()} credits${d.so('department') != null ? ' · ${d.s('department')}' : ''}', style: context.text.bodyMedium),
              if (d.so('description') != null) ...[
                const SizedBox(height: Space.sm),
                Text(d.s('description'), style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant)),
              ],
              const SizedBox(height: Space.lg),
              Row(children: [
                Expanded(
                  child: StatCard(
                    label: 'So far',
                    value: p.dn('currentPercent') == null ? '—' : Fmt.pct(p.d('currentPercent')),
                    caption: p.so('projectedGrade') == null ? 'No marks yet' : 'On track for ${p.s('projectedGrade')}',
                    icon: Icons.grade_outlined,
                  ),
                ),
                const SizedBox(width: Space.md),
                Expanded(
                  child: StatCard(
                    label: 'Attendance',
                    value: Fmt.pct(att.d('percent')),
                    caption: '${att.i('attended')}/${att.i('total')} classes',
                    icon: Icons.fact_check_outlined,
                    tone: att.s('status') == 'critical' ? Tone.danger : Tone.success,
                  ),
                ),
              ]),
              if (teacher != null) ...[
                const SectionHeader('Teacher'),
                AppCard(
                  padding: const EdgeInsets.all(Space.md),
                  child: Row(children: [
                    Avatar(name: teacher.s('name')),
                    const SizedBox(width: Space.md),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(teacher.s('name'), style: context.text.titleSmall),
                        Text(teacher.so('office') == null ? (teacher.so('department') ?? '') : 'Office: ${teacher.s('office')}', style: context.text.bodySmall),
                      ]),
                    ),
                  ]),
                ),
              ],
              const SectionHeader('Every week'),
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: Space.xs),
                child: Column(children: [
                  for (final s in d.l('slots'))
                    ListTile(
                      leading: SizedBox(width: 40, child: Text(Fmt.weekdayShort(s.i('weekday')), style: context.text.titleSmall)),
                      title: Text('${Fmt.hm(s.s('start'))}–${Fmt.hm(s.s('end'))} · ${s.s('kind')}'),
                      subtitle: Text(s.s('room')),
                      trailing: s.so('poiId') == null
                          ? null
                          : IconButton(
                              tooltip: 'Show on map',
                              icon: const Icon(Icons.directions_walk),
                              onPressed: () {
                                Navigator.of(context).popUntil((r) => r.isFirst);
                                showOnMap(ref, poiId: s.s('poiId'), navigate: true);
                              },
                            ),
                    ),
                ]),
              ),
              if (graded.isNotEmpty) ...[
                const SectionHeader('Your marks'),
                AppCard(
                  child: BarChart(
                    maxValue: 100,
                    valueLabel: (v) => '${v.round()}%',
                    semanticLabel: 'Score per assessment',
                    data: [for (final g in graded) BarDatum(g.s('name'), g.d('score') / g.d('maxMarks') * 100)],
                  ),
                ),
              ],
              const SectionHeader('Grade planner'),
              SizedBox(height: 640, child: GradePlanner(courseId: courseId)),
              if (d.l('announcements').isNotEmpty) ...[
                const SectionHeader('Announcements'),
                for (final a in d.l('announcements'))
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.sm),
                    child: AppCard(
                      padding: const EdgeInsets.all(Space.md),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(a.s('title'), style: context.text.titleSmall),
                        const SizedBox(height: 4),
                        Text(a.s('body')),
                        const SizedBox(height: 4),
                        Text(Fmt.relative((a.t('createdAt') ?? DateTime.now())), style: context.text.labelSmall),
                      ]),
                    ),
                  ),
              ],
            ]),
          ),
        ]);
      }),
    );
  }
}
