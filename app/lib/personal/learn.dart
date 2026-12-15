import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../home/home_widgets.dart' show TabPage;
import '../ui/components.dart';
import 'academic.dart';
import 'collections.dart';
import 'flashcards.dart';
import 'goals.dart';
import 'home.dart' show assessmentIcon, daysUntil;
import 'library.dart';
import 'personal_screens.dart';
import 'practice.dart';
import 'records.dart';

/// Learn: the academic command centre, then everything for studying.
class LearnScreen extends ConsumerWidget {
  const LearnScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overview = ref.watch(getJson(overviewPath));
    return TabPage(
      title: 'Learn',
      onRefresh: () async {
        refreshPersonal(ref);
        await ref.read(getJson(overviewPath).future);
      },
      children: [
        AsyncView(overview, onRetry: () => ref.invalidate(getJson(overviewPath)), builder: (raw) => CommandCentre(overview: (raw as Map).cast<String, dynamic>())),
        const SectionHeader('Grades and progress'),
        HubGrid(children: [
          HubTile(icon: Icons.school_outlined, label: 'Courses and marks', caption: 'Every semester', onTap: () => pushPage(context, const PersonalAcademicsScreen())),
          HubTile(icon: Icons.tune, label: 'What-if GPA', caption: 'Try out grades', onTap: () => pushPage(context, const WhatIfScreen())),
          HubTile(icon: Icons.timeline, label: 'Progress timeline', caption: 'Semester by semester', onTap: () => pushPage(context, const TimelineScreen())),
          HubTile(icon: Icons.checklist, label: 'Syllabus mastery', caption: 'Units and topics', onTap: () => pushPage(context, const SyllabusScreen())),
          HubTile(icon: Icons.assignment_turned_in_outlined, label: 'Assignments', caption: 'Handed in or not', onTap: () => pushPage(context, const AssignmentsScreen())),
          HubTile(icon: Icons.replay_circle_filled_outlined, label: 'Backlogs', caption: 'Subjects to clear', onTap: () => pushPage(context, const BacklogScreen())),
          HubTile(icon: Icons.flag_outlined, label: 'Academic goals', caption: 'GPA and more', onTap: () => pushPage(context, const GoalsScreen(category: 'academic'))),
        ]),
        const SectionHeader('Study'),
        HubGrid(children: [
          HubTile(icon: Icons.style_outlined, label: 'Flashcards', caption: 'Spaced repetition', onTap: () => pushPage(context, const DecksScreen())),
          HubTile(icon: Icons.quiz_outlined, label: 'Practice exams', caption: 'Timed quizzes', onTap: () => pushPage(context, const PracticeScreen())),
          HubTile(icon: Icons.event_repeat, label: 'Revision', caption: "What's due today", onTap: () => pushPage(context, const RevisionScreen())),
          HubTile(icon: Icons.local_library_outlined, label: 'Library', caption: 'Books, PDFs, courses', onTap: () => pushPage(context, const LibraryScreen())),
          for (final c in collections) HubTile(icon: c.icon, label: c.title, caption: c.caption, onTap: () => pushPage(context, CollectionScreen(spec: c))),
        ]),
      ],
    );
  }
}

/// Current semester, GPA, credits, exams, deadlines and progress, on one card stack.
class CommandCentre extends ConsumerWidget {
  const CommandCentre({super.key, required this.overview});
  final Json overview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final terms = overview.l('terms');
    if (terms.isEmpty) {
      return EmptyState(
        icon: Icons.school_outlined,
        title: 'Start with your courses',
        message: 'Add the subjects you take this semester, with credits. GPA, attendance, deadlines and every tool in Learn build on them.',
        actionLabel: 'Add a course',
        onAction: () => showCourseSheet(context, ref, overview),
      );
    }
    final current = terms.last;
    final degree = overview.m('settings').d('degreeCredits', 160);
    final earned = overview.d('earnedCredits');
    final max = overview.m('settings').d('maxGradePoints', 10);
    final todayIso = Fmt.isoDate(DateTime.now());
    final upcoming = <(Json, Json)>[
      for (final t in terms)
        for (final c in t.l('courses'))
          for (final a in c.l('assessments'))
            if (a['score'] == null && a.so('dueDate') != null && a.s('dueDate').compareTo(todayIso) >= 0 && !a.b('submitted')) (c, a),
    ]..sort((x, y) => x.$2.s('dueDate').compareTo(y.$2.s('dueDate')));
    final exams = upcoming.where((e) => e.$2.s('type') == 'exam' || e.$2.s('type') == 'quiz').toList();
    final work = upcoming.where((e) => e.$2.s('type') != 'exam' && e.$2.s('type') != 'quiz').toList();
    final sgpa = current['gpa'] as num?;
    final cgpa = overview['cgpa'] as num?;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(current.s('name').toUpperCase(), style: context.text.labelSmall?.copyWith(color: context.colors.onSurfaceVariant, letterSpacing: 1.1)),
      const SizedBox(height: Space.sm),
      Row(children: [
        Expanded(child: StatCard(label: 'This semester', value: sgpa == null ? '—' : sgpa.toStringAsFixed(2), caption: 'SGPA out of ${fmtNum(max)}', icon: Icons.trending_up)),
        const SizedBox(width: Space.sm),
        Expanded(child: StatCard(label: 'Overall', value: cgpa == null ? '—' : cgpa.toStringAsFixed(2), caption: 'CGPA', icon: Icons.school_outlined, tone: Tone.success)),
      ]),
      const SizedBox(height: Space.sm),
      AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('Credits towards your degree', style: context.text.titleSmall)),
            Text('${fmtNum(earned)} of ${fmtNum(degree)}', style: context.text.labelLarge),
          ]),
          const SizedBox(height: Space.sm),
          MeterBar(value: degree <= 0 ? 0 : (earned / degree).clamp(0, 1), color: context.tones.success),
          const SizedBox(height: Space.xs),
          Text(
            earned >= degree ? 'You have the credits for your degree.' : '${fmtNum(degree - earned)} credits to go · ${Fmt.pct(degree <= 0 ? 0 : earned / degree * 100, 0)} done',
            style: context.text.bodySmall,
          ),
        ]),
      ),
      const SizedBox(height: Space.sm),
      _List(title: 'Upcoming exams', empty: 'No exams with a date. Add one to a course as an exam or quiz.', items: exams),
      const SizedBox(height: Space.sm),
      _List(title: 'Coursework deadlines', empty: 'Nothing left to hand in.', items: work),
      const SizedBox(height: Space.sm),
      const GoalsWidget(category: 'academic', compact: true),
    ]);
  }
}

class _List extends StatelessWidget {
  const _List({required this.title, required this.empty, required this.items});
  final String title;
  final String empty;
  final List<(Json, Json)> items;

  @override
  Widget build(BuildContext context) => AppCard(
        padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.lg, Space.sm),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: context.text.titleSmall),
          if (items.isEmpty)
            Padding(padding: const EdgeInsets.symmetric(vertical: Space.sm), child: Text(empty, style: context.text.bodySmall))
          else
            for (final (c, a) in items.take(4))
              Bleed(child: ListTile(
                contentPadding: tileInset,
                dense: true,
                leading: Icon(assessmentIcon(a.s('type')), color: courseColor(context, c)),
                title: Text('${courseLabel(c)} · ${a.s('name')}'),
                subtitle: Text('${Fmt.day(parseDate(a.s('dueDate')))} · ${daysUntil(parseDate(a.s('dueDate')))}'),
                onTap: () => pushPage(context, PersonalCourseScreen(courseId: c.s('id'))),
              )),
        ]),
      );
}
