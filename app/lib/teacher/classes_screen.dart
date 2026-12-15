import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../home/home_widgets.dart';
import '../ui/components.dart';
import 'course_manage.dart';

/// Teacher-only list of the courses they teach this term.
class ClassesScreen extends ConsumerWidget {
  const ClassesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final courses = ref.watch(getJson('/teacher/courses'));
    return TabPage(
      title: 'Classes',
      onRefresh: () async => ref.invalidate(getJson('/teacher/courses')),
      children: [
        AsyncView(courses, onRetry: () => ref.invalidate(getJson('/teacher/courses')), builder: (raw) {
          final list = asJsonList(raw);
          if (list.isEmpty) {
            return const EmptyState(icon: Icons.co_present_outlined, title: 'No courses yet', message: 'Your administrator assigns courses to you.');
          }
          return Column(children: [
            for (final c in list)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.md),
                child: AppCard(
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CourseManageScreen(courseId: c.s('id')))),
                  child: Row(children: [
                    ProgressRing(
                      value: c.d('averageAttendance') / 100,
                      size: 58,
                      center: Text(Fmt.pct(c.d('averageAttendance'), 0), style: context.text.labelMedium),
                    ),
                    const SizedBox(width: Space.lg),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${c.s('code')} · ${c.s('name')}', style: context.text.titleSmall),
                        const SizedBox(height: 2),
                        Text('${c.i('students')} students · ${c.d('credits').round()} credits${c.b('lab') ? ' · lab' : ''}', style: context.text.bodySmall),
                        if (c.i('atRisk') > 0) ...[
                          const SizedBox(height: Space.xs),
                          StatusBadge('${c.i('atRisk')} need attention', tone: Tone.warning, dense: true),
                        ],
                      ]),
                    ),
                    const Icon(Icons.chevron_right),
                  ]),
                ),
              ),
          ]);
        }),
      ],
    );
  }
}
