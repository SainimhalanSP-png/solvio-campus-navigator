import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../shell/app_shell.dart';
import '../ui/charts.dart';
import '../ui/components.dart';
import 'course_detail.dart';
import '../shell/shell_chrome.dart';

/// Student-only academics: everything here is computed from the student's own records on the server.
class AcademicsScreen extends ConsumerWidget {
  const AcademicsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          leading: shellLeading(context),
          title: const Text('Academics'),
          actions: const [ShellActions()],
          bottom: const TabBar(isScrollable: true, tabAlignment: TabAlignment.center, tabs: [
            Tab(text: 'Overview'),
            Tab(text: 'Courses'),
            Tab(text: 'Attendance'),
            Tab(text: 'Grade planner'),
          ]),
        ),
        body: const TabBarView(children: [_Overview(), _Courses(), AttendancePlanner(), GradePlanner()]),
      ),
    );
  }
}

Widget _page(List<Widget> children) => ListView(padding: Space.page, children: [Readable(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children))]);

// ---- Overview -------------------------------------------------------------------------------

class _Overview extends ConsumerWidget {
  const _Overview();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.watch(getJson('/student/academics'));
    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(getJson('/student/academics')),
      child: AsyncView(a, onRetry: () => ref.invalidate(getJson('/student/academics')), builder: (raw) {
        final d = (raw as Map).cast<String, dynamic>();
        final max = d.d('maxPoints', 10);
        final sems = d.l('semesters');
        final dist = (d['gradeDistribution'] as Map? ?? const {}).cast<String, dynamic>();
        final scale = d.l('scale');
        final palette = [context.colors.primary, context.tones.success, context.tones.info, context.tones.accent, context.tones.warning,
          context.tones.muted, context.tones.danger, context.colors.secondary];
        final earned = d.d('creditsEarned'), inProg = d.d('creditsInProgress'), req = d.d('creditsRequired');
        return _page([
          Row(children: [
            Expanded(
              child: StatCard(
                label: 'CGPA',
                value: d.dn('cgpa')?.toStringAsFixed(2) ?? '—',
                caption: 'out of ${max.toStringAsFixed(0)}',
                icon: Icons.workspace_premium_outlined,
              ),
            ),
            const SizedBox(width: Space.md),
            Expanded(
              child: StatCard(
                label: 'Projected',
                value: d.dn('projectedCgpa')?.toStringAsFixed(2) ?? '—',
                caption: 'with ${d.s('term')} so far',
                icon: Icons.trending_up,
                tone: Tone.accent,
              ),
            ),
          ]),
          const SizedBox(height: Space.md),
          AppCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text('Credits', style: context.text.titleMedium),
                const Spacer(),
                Text('${earned.round()} of ${req.round()}', style: context.text.titleSmall),
              ]),
              const SizedBox(height: Space.md),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  height: 12,
                  child: Row(children: [
                    Expanded(flex: math.max(1, earned.round()), child: Container(color: context.colors.primary)),
                    Expanded(flex: math.max(0, inProg.round()), child: Container(color: context.colors.primary.withValues(alpha: 0.35))),
                    Expanded(flex: math.max(1, (req - earned - inProg).round()), child: Container(color: context.colors.surfaceContainerHighest)),
                  ]),
                ),
              ),
              const SizedBox(height: Space.sm),
              Text('${inProg.round()} in progress this term · ${math.max(0, req - earned - inProg).round()} still to take',
                  style: context.text.bodySmall),
            ]),
          ),
          const SectionHeader('Semester by semester'),
          AppCard(
            child: sems.isEmpty
                ? const EmptyState(icon: Icons.show_chart, title: 'No grades yet', compact: true)
                : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    BarChart(
                      maxValue: max,
                      valueLabel: (v) => v.toStringAsFixed(2),
                      semanticLabel: 'SGPA by semester',
                      data: [
                        for (final s in sems) BarDatum('S${s.i('number')}', s.d('sgpa'), highlight: s.b('estimated'), hatched: s.b('estimated')),
                      ],
                    ),
                    const SizedBox(height: Space.sm),
                    Text('Striped bar: this term, estimated from marks so far.', style: context.text.bodySmall),
                  ]),
          ),
          const SectionHeader('Grades so far'),
          AppCard(
            child: dist.values.every((v) => v == 0)
                ? const EmptyState(icon: Icons.pie_chart_outline, title: 'No final grades yet', compact: true)
                : DonutChart(
                    slices: [
                      for (var i = 0; i < scale.length; i++)
                        if ((dist[scale[i].s('letter')] as num? ?? 0) > 0)
                          (scale[i].s('letter'), (dist[scale[i].s('letter')] as num).toDouble(), palette[i % palette.length]),
                    ],
                    center: Text('${dist.values.fold<num>(0, (a, b) => a + (b as num))}\ncourses', textAlign: TextAlign.center, style: context.text.labelMedium),
                  ),
          ),
          const SectionHeader('Grading scale'),
          AppCard(
            padding: const EdgeInsets.all(Space.md),
            child: Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
              for (final b in scale) StatusBadge('${b.s('letter')} ≥ ${b.d('minPercent').round()}% · ${b.d('points').toStringAsFixed(0)}'),
            ]),
          ),
        ]);
      }),
    );
  }
}

// ---- Courses --------------------------------------------------------------------------------

class _Courses extends ConsumerWidget {
  const _Courses();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.watch(getJson('/student/academics'));
    return AsyncView(a, builder: (raw) {
      final courses = (raw as Map).cast<String, dynamic>().l('courses');
      if (courses.isEmpty) return const EmptyState(icon: Icons.menu_book_outlined, title: 'No courses this term');
      return _page([
        for (final c in courses)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.md),
            child: AppCard(
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StudentCourseScreen(courseId: c.s('courseId')))),
              child: Row(children: [
                ProgressRing(
                  value: (c.dn('currentPercent') ?? 0) / 100,
                  size: 60,
                  center: Text(c.so('projectedGrade') ?? '—', style: context.text.titleMedium),
                ),
                const SizedBox(width: Space.lg),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${c.s('code')} · ${c.s('name')}', style: context.text.titleSmall),
                    const SizedBox(height: 2),
                    Text(
                      c.dn('currentPercent') == null
                          ? 'No marks yet · ${c.d('credits').round()} credits'
                          : '${Fmt.pct(c.d('currentPercent'))} so far · ${c.d('gradedWeight').round()}% of the course graded',
                      style: context.text.bodySmall,
                    ),
                    const SizedBox(height: Space.sm),
                    MeterBar(value: c.m('attendance').d('percent') / 100, target: c.m('attendance').d('target') / 100,
                        color: c.m('attendance').s('status') == 'critical' ? context.tones.danger : context.tones.success, height: 6),
                    const SizedBox(height: 2),
                    Text('Attendance ${Fmt.pct(c.m('attendance').d('percent'))}', style: context.text.labelSmall),
                  ]),
                ),
                const Icon(Icons.chevron_right),
              ]),
            ),
          ),
      ]);
    });
  }
}

// ---- Attendance what-if -----------------------------------------------------------------------

class AttendancePlanner extends ConsumerStatefulWidget {
  const AttendancePlanner({super.key});

  @override
  ConsumerState<AttendancePlanner> createState() => _AttendancePlannerState();
}

class _AttendancePlannerState extends ConsumerState<AttendancePlanner> {
  String? _course;
  int _ahead = 10;
  int _attend = 10;

  @override
  Widget build(BuildContext context) {
    final a = ref.watch(getJson('/student/attendance'));
    return AsyncView(a, onRetry: () => ref.invalidate(getJson('/student/attendance')), builder: (raw) {
      final d = (raw as Map).cast<String, dynamic>();
      final courses = d.l('courses');
      if (courses.isEmpty) {
        return const EmptyState(
            icon: Icons.fact_check_outlined,
            title: 'No attendance yet',
            message: 'Attendance appears after your teachers take it in class, by code, QR or roll call. '
                'If you have had classes and still see nothing, check with your admin that you are enrolled in your courses.');
      }
      final target = d.d('target');
      final c = courses.firstWhere((x) => x.s('courseId') == _course, orElse: () => courses.first);
      final remaining = c.i('remainingThisTerm');
      final maxAhead = math.max(1, remaining == 0 ? 20 : remaining);
      final ahead = _ahead.clamp(1, maxAhead);
      final attend = _attend.clamp(0, ahead);
      final attended = c.i('attended'), total = c.i('total');
      final result = (attended + attend) * 100 / math.max(1, total + ahead);
      final needAll = (target / 100 * (total + remaining) - attended).ceil();
      final history = c.l('history');

      return _page([
        AppCard(
          child: Row(children: [
            ProgressRing(
              value: d.d('percent') / 100,
              size: 76,
              color: d.d('percent') < target ? context.tones.danger : context.tones.success,
              center: Text(Fmt.pct(d.d('percent'), 0), style: context.text.titleMedium),
            ),
            const SizedBox(width: Space.lg),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Overall attendance', style: context.text.titleMedium),
                Text('${d.i('attended')} of ${d.i('total')} classes · target ${target.round()}%', style: context.text.bodySmall),
              ]),
            ),
          ]),
        ),
        const SectionHeader('By course'),
        for (final x in courses)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.sm),
            child: AppCard(
              padding: const EdgeInsets.all(Space.md),
              border: x.s('courseId') == c.s('courseId') ? context.colors.primary : null,
              onTap: () => setState(() => _course = x.s('courseId')),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text('${x.s('code')} · ${x.s('name')}', style: context.text.titleSmall)),
                  StatusBadge(
                    switch (x.s('status')) {
                      'critical' => 'Below target',
                      'doNotMiss' => "Don't miss",
                      'tight' => 'Can miss ${x.i('canMiss')}',
                      _ => 'Can miss ${x.i('canMiss')}',
                    },
                    tone: switch (x.s('status')) { 'critical' => Tone.danger, 'doNotMiss' || 'tight' => Tone.warning, _ => Tone.success },
                    dense: true,
                  ),
                ]),
                const SizedBox(height: Space.sm),
                MeterBar(value: x.d('percent') / 100, target: target / 100, color: x.s('status') == 'critical' ? context.tones.danger : context.colors.primary),
                const SizedBox(height: 4),
                Text('${x.i('attended')}/${x.i('total')} · ${Fmt.pct(x.d('percent'))} · ${x.i('remainingThisTerm')} classes left this term',
                    style: context.text.labelSmall),
              ]),
            ),
          ),
        SectionHeader('What if? · ${c.s('code')}', subtitle: 'Tap a course above to switch'),
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Of the next $ahead class${ahead == 1 ? '' : 'es'}, I attend $attend', style: context.text.titleSmall),
            Slider(
              value: ahead.toDouble(),
              min: 1,
              max: maxAhead.toDouble(),
              divisions: math.max(1, maxAhead - 1),
              label: '$ahead classes',
              onChanged: (v) => setState(() {
                _ahead = v.round();
                _attend = math.min(_attend, _ahead);
              }),
            ),
            Slider(
              value: attend.toDouble(),
              min: 0,
              max: ahead.toDouble(),
              divisions: math.max(1, ahead),
              label: 'attend $attend',
              onChanged: (v) => setState(() => _attend = v.round()),
            ),
            const SizedBox(height: Space.sm),
            Row(children: [
              Text('You\'d be at ', style: context.text.bodyLarge),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: Text(Fmt.pct(result), key: ValueKey(result.toStringAsFixed(1)),
                    style: context.text.headlineSmall?.copyWith(color: result < target ? context.tones.danger : context.tones.success)),
              ),
            ]),
            const SizedBox(height: Space.sm),
            MeterBar(value: result / 100, target: target / 100, color: result < target ? context.tones.danger : context.tones.success),
            const Divider(height: Space.xl),
            Text(
              remaining == 0
                  ? 'No more scheduled classes this term.'
                  : needAll <= 0
                      ? "You'll finish above ${target.round()}% even if you miss every remaining class — but you'd miss the classes."
                      : needAll > remaining
                          ? "Even attending all $remaining remaining classes won't reach ${target.round()}%. Talk to your teacher about options."
                          : 'To finish the term at ${target.round()}%, attend at least $needAll of the $remaining remaining classes.',
              style: context.text.bodyMedium,
            ),
          ]),
        ),
        if (history.isNotEmpty) ...[
          const SectionHeader('History'),
          AppCard(
            child: DayGrid(
              days: [
                for (final h in history)
                  (parseDate(h.s('date')), 1.0, h.b('present') ? context.tones.success : context.tones.danger),
              ],
              legend: Text('Green: present · red: absent', style: context.text.labelSmall),
            ),
          ),
        ],
      ]);
    });
  }
}

// ---- Grade planner ------------------------------------------------------------------------------

class GradePlanner extends ConsumerStatefulWidget {
  const GradePlanner({super.key, this.courseId});
  final String? courseId;

  @override
  ConsumerState<GradePlanner> createState() => _GradePlannerState();
}

class _GradePlannerState extends ConsumerState<GradePlanner> {
  String? _course;
  final Map<String, double> _expect = {};

  @override
  Widget build(BuildContext context) {
    final a = ref.watch(getJson('/student/academics'));
    return AsyncView(a, builder: (raw) {
      final d = (raw as Map).cast<String, dynamic>();
      final courses = d.l('courses');
      final scale = d.l('scale');
      if (courses.isEmpty) return const EmptyState(icon: Icons.calculate_outlined, title: 'No courses this term');
      final c = courses.firstWhere((x) => x.s('courseId') == (_course ?? widget.courseId), orElse: () => courses.first);
      final id = c.s('courseId');
      final earned = c.d('earnedWeighted'), graded = c.d('gradedWeight'), total = math.max(1.0, c.d('totalWeight'));
      final left = total - graded;
      final expect = _expect[id] ?? (c.dn('currentPercent') ?? 70);
      final finalPct = (earned + expect / 100 * left) / total * 100;
      Json band(double pct) => scale.firstWhere((b) => pct >= b.d('minPercent'), orElse: () => scale.last);
      final grade = band(finalPct);

      // Projected CGPA if every course ends as predicted (this course at the slider value).
      double? cgpa;
      final semesters = d.l('semesters').where((s) => !s.b('estimated'));
      var num = 0.0, den = 0.0;
      for (final s in semesters) {
        num += s.d('sgpa') * s.d('credits');
        den += s.d('credits');
      }
      for (final x in courses) {
        final pts = x.s('courseId') == id ? grade.d('points') : x.dn('projectedPoints');
        if (pts == null) continue;
        num += pts * x.d('credits');
        den += x.d('credits');
      }
      if (den > 0) cgpa = num / den;

      final pages = <Widget>[
        if (widget.courseId == null)
          SizedBox(
            height: 44,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final x in courses)
                Padding(
                  padding: const EdgeInsets.only(right: Space.sm),
                  child: ChoiceChip(label: Text(x.s('code')), selected: x.s('courseId') == id, onSelected: (_) => setState(() => _course = x.s('courseId'))),
                ),
            ]),
          ),
        const SizedBox(height: Space.md),
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${c.s('code')} · ${c.s('name')}', style: context.text.titleMedium),
            const SizedBox(height: 2),
            Text('${graded.round()}% of the course is graded. You\'ve earned ${earned.toStringAsFixed(1)} of those ${graded.round()} points.',
                style: context.text.bodySmall),
            const SizedBox(height: Space.lg),
            if (left <= 0)
              Text('Everything is graded — your result is ${Fmt.pct(earned / total * 100)} (${band(earned / total * 100).s('letter')}).')
            else ...[
              Text('If I average ${expect.round()}% on the remaining ${left.round()}%…', style: context.text.titleSmall),
              Slider(value: expect, min: 0, max: 100, divisions: 100, label: '${expect.round()}%', onChanged: (v) => setState(() => _expect[id] = v)),
              Row(children: [
                Expanded(child: StatCard(label: 'Final score', value: Fmt.pct(finalPct), icon: Icons.percent)),
                const SizedBox(width: Space.md),
                Expanded(child: StatCard(label: 'Grade', value: grade.s('letter'), caption: '${grade.d('points').toStringAsFixed(0)} points', icon: Icons.grade_outlined, tone: Tone.accent)),
              ]),
              if (cgpa != null) ...[
                const SizedBox(height: Space.md),
                Text('Your CGPA would be about ${cgpa.toStringAsFixed(2)} if your other courses finish as they\'re going now.', style: context.text.bodySmall),
              ],
            ],
          ]),
        ),
        if (left > 0) ...[
          const SectionHeader('What each grade takes', subtitle: 'Average you need on everything still to come'),
          AppCard(
            padding: const EdgeInsets.symmetric(vertical: Space.xs),
            child: Column(children: [
              for (final b in scale)
                Builder(builder: (context) {
                  final need = (b.d('minPercent') / 100 * total - earned) / left * 100;
                  final (text, tone) = need <= 0
                      ? ('Already secured', Tone.success)
                      : need > 100
                          ? ('Out of reach', Tone.neutral)
                          : ('${need.ceil()}% average', need > 85 ? Tone.warning : Tone.primary);
                  return ListTile(
                    dense: true,
                    leading: SizedBox(width: 36, child: Text(b.s('letter'), style: context.text.titleMedium)),
                    title: Text('≥ ${b.d('minPercent').round()}% overall'),
                    trailing: StatusBadge(text, tone: tone, dense: true),
                  );
                }),
            ]),
          ),
        ],
        const SectionHeader('Components'),
        AppCard(
          padding: const EdgeInsets.symmetric(vertical: Space.xs),
          child: Column(children: [
            for (final comp in c.l('components'))
              ListTile(
                dense: true,
                title: Text(comp.s('name')),
                subtitle: Text('${comp.d('weight').round()}% · ${comp.s('kind')}${comp.so('date') != null ? ' · ${Fmt.day(parseDate(comp.s('date')))}' : ''}'),
                trailing: comp['score'] == null
                    ? const StatusBadge('Upcoming', dense: true)
                    : Text('${comp.d('score').toStringAsFixed(comp.d('score') % 1 == 0 ? 0 : 1)}/${comp.d('maxMarks').round()}', style: context.text.titleSmall),
              ),
          ]),
        ),
      ];
      return _page(pages);
    });
  }
}
