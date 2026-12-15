import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../ui/components.dart';
import 'flashcards.dart' show cardsDue, ReviewScreen;
import 'home.dart' show assessmentIcon, daysUntil;
import 'personal_screens.dart';
import 'records.dart';

/// Academic tools for the personal side: what-if GPA, progress timeline, syllabus mastery, revision,
/// assignments and backlogs. All of it is worked out from the person's own courses and marks.

typedef Band = ({String letter, double min, double points});

List<Band> scaleOf(Json overview) {
  final bands = [for (final b in overview.l('scale')) (letter: b.s('letter'), min: b.d('minPercent'), points: b.d('points'))];
  bands.sort((a, b) => b.min.compareTo(a.min));
  return bands;
}

Band? bandFor(List<Band> scale, double percent) {
  for (final b in scale) {
    if (percent >= b.min) return b;
  }
  return scale.isEmpty ? null : scale.last;
}

/// Courses with a final or current grade, before [termIndex].
({double points, double credits}) gradedBefore(Json overview, int termIndex) {
  var p = 0.0, c = 0.0;
  final terms = overview.l('terms');
  for (var i = 0; i < termIndex && i < terms.length; i++) {
    for (final course in terms[i].l('courses')) {
      if (course['points'] != null) {
        p += course.d('points') * course.d('credits');
        c += course.d('credits');
      }
    }
  }
  return (points: p, credits: c);
}

Widget _page(BuildContext context, WidgetRef ref, String title, Widget Function(Json overview) body, {Widget? fab}) {
  final o = ref.watch(getJson(overviewPath));
  return Scaffold(
    appBar: AppBar(title: Text(title)),
    floatingActionButton: fab,
    body: AsyncView(o, onRetry: () => ref.invalidate(getJson(overviewPath)), builder: (raw) {
      final overview = (raw as Map).cast<String, dynamic>();
      if (overview.l('terms').isEmpty) {
        return EmptyState(
          icon: Icons.school_outlined,
          title: 'No courses yet',
          message: 'Add your courses with their credits first. This page works everything out from them.',
          actionLabel: 'Add a course',
          onAction: () => showCourseSheet(context, ref, overview),
        );
      }
      return ListView(padding: Space.page.copyWith(bottom: 96), children: [Readable(child: body(overview))]);
    }),
  );
}

// =============================================================================================
// What-if GPA
// =============================================================================================

class WhatIfScreen extends ConsumerStatefulWidget {
  const WhatIfScreen({super.key});

  @override
  ConsumerState<WhatIfScreen> createState() => _WhatIfState();
}

class _WhatIfState extends ConsumerState<WhatIfScreen> {
  /// Per course: chosen letter, or expected % on what's left, and credits.
  final _letter = <String, String>{};
  final _expected = <String, double>{};
  final _credits = <String, double>{};
  final _extra = <({String name, double credits, String letter})>[];
  double? _targetCgpa;

  @override
  Widget build(BuildContext context) => _page(context, ref, 'What-if GPA', (o) {
        final scale = scaleOf(o);
        final terms = o.l('terms');
        final current = terms.last;
        final before = gradedBefore(o, terms.length - 1);
        final max = o.m('settings').d('maxGradePoints', 10);
        var pts = 0.0, cr = 0.0;
        final rows = <Widget>[];
        for (final c in current.l('courses')) {
          final id = c.s('id');
          final credits = _credits[id] ?? c.d('credits');
          final graded = c.d('gradedWeight');
          final total = c.d('totalWeight');
          final earned = c['percent'] == null ? 0.0 : c.d('percent') * graded / 100;
          final left = math.max(0.0, total - graded);
          final expected = _expected[id] ?? (c['percent'] == null ? 75.0 : c.d('percent'));
          final projected = total > 0 ? (earned + left * expected / 100) / total * 100 : null;
          final locked = c.so('finalGrade') != null;
          final letter = _letter[id] ?? (locked ? c.s('finalGrade') : (projected == null ? c.so('letter') : bandFor(scale, projected)?.letter)) ?? (scale.isEmpty ? '' : scale.first.letter);
          final band = scale.where((b) => b.letter == letter).firstOrNull;
          if (band != null) {
            pts += band.points * credits;
            cr += credits;
          }
          rows.add(Padding(
            padding: const EdgeInsets.only(bottom: Space.sm),
            child: AppCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Container(width: 10, height: 10, decoration: BoxDecoration(color: courseColor(context, c), shape: BoxShape.circle)),
                  const SizedBox(width: Space.sm),
                  Expanded(child: Text(c.s('name'), style: context.text.titleSmall)),
                  InkWell(
                    borderRadius: BorderRadius.circular(Radii.sm),
                    onTap: () => _editCredits(id, credits),
                    child: Padding(padding: const EdgeInsets.all(6), child: Text('${fmtNum(credits)} cr ✎', style: context.text.labelMedium)),
                  ),
                ]),
                if (c['percent'] != null) Text('Now ${Fmt.pct(c.d('percent'))} on ${fmtNum(graded)}% of the grade', style: context.text.bodySmall),
                if (left > 0 && !locked && _letter[id] == null) ...[
                  const SizedBox(height: Space.sm),
                  Text('Expected on the remaining ${fmtNum(left)}%: ${expected.round()}%', style: context.text.labelMedium),
                  Slider(
                    value: expected.clamp(0, 100),
                    max: 100,
                    divisions: 20,
                    label: '${expected.round()}%',
                    semanticFormatterCallback: (v) => '${v.round()} percent expected',
                    onChanged: (v) => setState(() => _expected[id] = v),
                  ),
                  if (projected != null) Text('Course total would be ${Fmt.pct(projected)}', style: context.text.bodySmall),
                ],
                const SizedBox(height: Space.sm),
                Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
                  for (final b in scale)
                    ChoiceChip(
                      label: Text(b.letter),
                      tooltip: '${fmtNum(b.points)} points, from ${fmtNum(b.min)}%',
                      selected: letter == b.letter,
                      onSelected: (_) => setState(() => _letter[id] == b.letter ? _letter.remove(id) : _letter[id] = b.letter),
                    ),
                ]),
              ]),
            ),
          ));
        }
        for (var i = 0; i < _extra.length; i++) {
          final e = _extra[i];
          final band = scale.where((b) => b.letter == e.letter).firstOrNull;
          if (band != null) {
            pts += band.points * e.credits;
            cr += e.credits;
          }
          rows.add(Padding(
            padding: const EdgeInsets.only(bottom: Space.sm),
            child: AppCard(
              child: Row(children: [
                Expanded(child: Text('${e.name} · ${fmtNum(e.credits)} cr · ${e.letter}', style: context.text.titleSmall)),
                IconButton(tooltip: 'Remove ${e.name}', icon: const Icon(Icons.close), onPressed: () => setState(() => _extra.removeAt(i))),
              ]),
            ),
          ));
        }
        final sgpa = cr == 0 ? null : pts / cr;
        final cgpa = (before.credits + cr) == 0 ? null : (before.points + pts) / (before.credits + cr);
        // What this semester needs for a target CGPA.
        final need = _targetCgpa == null || cr == 0 ? null : (_targetCgpa! * (before.credits + cr) - before.points) / cr;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Change expected grades, credits or marks on what is left. Nothing here is saved; your real marks stay as they are.', style: context.text.bodySmall),
          const SizedBox(height: Space.md),
          Row(children: [
            Expanded(child: StatCard(label: '${current.s('name')} SGPA', value: sgpa == null ? '—' : sgpa.toStringAsFixed(2), caption: current['gpa'] == null ? 'out of ${fmtNum(max)}' : 'now ${current.d('gpa').toStringAsFixed(2)}')),
            const SizedBox(width: Space.sm),
            Expanded(child: StatCard(label: 'CGPA', value: cgpa == null ? '—' : cgpa.toStringAsFixed(2), caption: o['cgpa'] == null ? 'out of ${fmtNum(max)}' : 'now ${o.d('cgpa').toStringAsFixed(2)}', tone: Tone.success)),
          ]),
          const SizedBox(height: Space.sm),
          AppCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Aim for a CGPA', style: context.text.titleSmall),
              Slider(
                value: (_targetCgpa ?? (o['cgpa'] == null ? max * 0.8 : o.d('cgpa'))).clamp(0, max),
                max: max,
                divisions: (max * 20).round(),
                label: (_targetCgpa ?? 0).toStringAsFixed(2),
                onChanged: (v) => setState(() => _targetCgpa = v),
              ),
              Text(
                need == null
                    ? 'Move the slider to see what this semester needs.'
                    : need > max
                        ? 'A ${_targetCgpa!.toStringAsFixed(2)} CGPA is out of reach this semester (it would need ${need.toStringAsFixed(2)}).'
                        : need <= 0
                            ? "You're already above ${_targetCgpa!.toStringAsFixed(2)} whatever happens this semester."
                            : 'For ${_targetCgpa!.toStringAsFixed(2)}, this semester needs an SGPA of ${need.toStringAsFixed(2)}.',
                style: context.text.bodyMedium,
              ),
            ]),
          ),
          SectionHeader('Courses this semester', actionLabel: 'Add a course to try', onAction: () => _addExtra(scale)),
          ...rows,
          if (_letter.isNotEmpty || _expected.isNotEmpty || _credits.isNotEmpty || _extra.isNotEmpty)
            TextButton.icon(
              onPressed: () => setState(() {
                _letter.clear();
                _expected.clear();
                _credits.clear();
                _extra.clear();
              }),
              icon: const Icon(Icons.restart_alt),
              label: const Text('Reset to my real marks'),
            ),
        ]);
      });

  Future<void> _editCredits(String id, double now) async {
    final c = TextEditingController(text: fmtNum(now));
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Credits'),
        content: numberField(c, 'Credits'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, double.tryParse(c.text.trim())), child: const Text('Use')),
        ],
      ),
    );
    if (v != null && v >= 0) setState(() => _credits[id] = v);
  }

  Future<void> _addExtra(List<Band> scale) async {
    if (scale.isEmpty) return;
    final name = TextEditingController(text: 'Elective');
    final credits = TextEditingController(text: '3');
    var letter = scale.first.letter;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        return AlertDialog(
          title: const Text('Add a course to try'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
            numberField(credits, 'Credits'),
            const SizedBox(height: Space.sm),
            Wrap(spacing: 4, children: [for (final b in scale) ChoiceChip(label: Text(b.letter), selected: letter == b.letter, onSelected: (_) => set(() => letter = b.letter))]),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add')),
          ],
        );
      }),
    );
    if (ok == true) setState(() => _extra.add((name: name.text.trim().isEmpty ? 'Course' : name.text.trim(), credits: double.tryParse(credits.text) ?? 3, letter: letter)));
  }
}

// =============================================================================================
// Progress timeline and semester comparison
// =============================================================================================

class TimelineScreen extends ConsumerWidget {
  const TimelineScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final targets = watchRecords(ref, 'target').valueOrNull ?? const <Json>[];
    return _page(context, ref, 'Progress timeline', (o) {
      final terms = o.l('terms');
      final max = o.m('settings').d('maxGradePoints', 10);
      final scale = scaleOf(o);
      final targetFor = {for (final t in targets) t.s('refId'): t};
      final attention = <(Json, String)>[];
      for (final c in terms.last.l('courses')) {
        final a = c.m('attendance');
        final t = targetFor[c.s('id')];
        final tb = t == null ? null : scale.where((b) => b.letter == t.data.s('letter')).firstOrNull;
        if (tb != null && c['points'] != null && c.d('points') < tb.points) attention.add((c, 'Below your target ${tb.letter} (now ${c.s('letter')})'));
        if (a.i('held') > 0 && a.d('percent') < a.d('target')) attention.add((c, 'Attendance ${Fmt.pct(a.d('percent'))}, under ${fmtNum(a.d('target'))}%'));
        if (c['points'] != null && scale.isNotEmpty && c.d('points') <= scale.last.points) attention.add((c, 'At risk of failing (${c.s('letter')})'));
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SectionHeader('GPA by semester'),
        AppCard(child: SizedBox(height: 180, child: _GpaChart(terms: terms, max: max, cgpa: o['cgpa'] as num?))),
        const SectionHeader('Needs attention'),
        if (attention.isEmpty)
          AppCard(
            child: Row(children: [
              Icon(Icons.check_circle_outline, color: context.tones.success),
              const SizedBox(width: Space.md),
              const Expanded(child: Text('Nothing stands out this semester. Set target grades below to compare against them.')),
            ]),
          )
        else
          AppCard(
            padding: const EdgeInsets.symmetric(vertical: Space.xs),
            child: Column(children: [
              for (final (c, why) in attention)
                ListTile(
                  leading: Icon(Icons.priority_high, color: context.tones.warning),
                  title: Text(c.s('name')),
                  subtitle: Text(why),
                  onTap: () => pushPage(context, PersonalCourseScreen(courseId: c.s('id'))),
                ),
            ]),
          ),
        const SectionHeader('Semester comparison'),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            columnSpacing: Space.lg,
            columns: const [
              DataColumn(label: Text('Semester')),
              DataColumn(label: Text('GPA'), numeric: true),
              DataColumn(label: Text('Credits'), numeric: true),
              DataColumn(label: Text('Courses'), numeric: true),
              DataColumn(label: Text('Attendance'), numeric: true),
              DataColumn(label: Text('Best')),
            ],
            rows: [
              for (final t in terms)
                () {
                  final cs = t.l('courses');
                  var held = 0, att = 0;
                  Json? best;
                  for (final c in cs) {
                    held += c.m('attendance').i('held');
                    att += c.m('attendance').i('attended');
                    if (c['points'] != null && (best == null || c.d('points') > best.d('points'))) best = c;
                  }
                  return DataRow(cells: [
                    DataCell(Text(t.s('name'))),
                    DataCell(Text(t['gpa'] == null ? '—' : t.d('gpa').toStringAsFixed(2))),
                    DataCell(Text(fmtNum(cs.fold(0.0, (s, c) => s + c.d('credits'))))),
                    DataCell(Text('${cs.length}')),
                    DataCell(Text(held == 0 ? '—' : Fmt.pct(att / held * 100, 0))),
                    DataCell(Text(best == null ? '—' : '${courseLabel(best)} (${best.s('letter')})')),
                  ]);
                }(),
            ],
          ),
        ),
        const SectionHeader('Actual against target', subtitle: 'Tap a course to set the grade you are aiming for.'),
        for (final t in terms.reversed)
          for (final c in t.l('courses'))
            Builder(builder: (context) {
              final target = targetFor[c.s('id')];
              final tl = target?.data.s('letter');
              final tb = tl == null ? null : scale.where((b) => b.letter == tl).firstOrNull;
              final met = tb != null && c['points'] != null && c.d('points') >= tb.points;
              return Bleed(child: ListTile(
                contentPadding: tileInset,
                title: Text(c.s('name')),
                subtitle: Text(t.s('name')),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(c.so('letter') ?? '—', style: context.text.titleMedium),
                  const SizedBox(width: Space.sm),
                  if (tb != null) StatusBadge(met ? 'Target ${tb.letter} met' : 'Target ${tb.letter}', icon: met ? Icons.check : Icons.flag_outlined, tone: met ? Tone.success : Tone.neutral, dense: true),
                ]),
                onTap: () => _setTarget(context, ref, c, target, scale),
              ));
            }),
      ]);
    });
  }

  Future<void> _setTarget(BuildContext context, WidgetRef ref, Json c, Json? existing, List<Band> scale) async {
    final picked = await showAppSheet<String>(context, scroll: false, builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Target grade for ${c.s('name')}', style: ctx.text.titleMedium),
            const SizedBox(height: Space.md),
            Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
              for (final b in scale) ChoiceChip(label: Text(b.letter), selected: existing?.data.s('letter') == b.letter, onSelected: (_) => Navigator.pop(ctx, b.letter)),
              if (existing != null) ActionChip(label: const Text('No target'), onPressed: () => Navigator.pop(ctx, '')),
            ]),
          ]),
        ),
      ),
    );
    if (picked == null || !context.mounted) return;
    if (picked.isEmpty && existing != null) {
      await guard(context, () => deleteRecord(ref, existing));
    } else if (picked.isNotEmpty) {
      await guard(context, () => saveRecord(ref, id: existing?.s('id'), kind: 'target', title: c.s('name'), refId: c.s('id'), data: {'letter': picked}));
    }
  }
}

class _GpaChart extends StatelessWidget {
  const _GpaChart({required this.terms, required this.max, this.cgpa});
  final List<Json> terms;
  final double max;
  final num? cgpa;

  @override
  Widget build(BuildContext context) {
    final values = [for (final t in terms) t['gpa'] == null ? null : t.d('gpa')];
    if (values.every((v) => v == null)) {
      return const Center(child: Text('Grades show here once a course has marks or a final grade.'));
    }
    return Semantics(
      label: 'GPA by semester: ${[for (var i = 0; i < terms.length; i++) '${terms[i].s('name')} ${values[i]?.toStringAsFixed(2) ?? 'no grade'}'].join(', ')}',
      child: LayoutBuilder(builder: (context, box) {
        final n = terms.length;
        final w = box.maxWidth / n;
        return Stack(children: [
          if (cgpa != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 22 + (box.maxHeight - 44) * (cgpa! / max),
              child: Row(children: [
                Expanded(child: Container(height: 1, color: context.colors.secondary)),
                Text(' CGPA ${cgpa!.toStringAsFixed(2)}', style: context.text.labelSmall?.copyWith(color: context.colors.secondary)),
              ]),
            ),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var i = 0; i < n; i++)
              SizedBox(
                width: w,
                child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                  Text(values[i]?.toStringAsFixed(2) ?? '—', style: context.text.labelSmall),
                  Container(
                    height: values[i] == null ? 2 : math.max(2, (box.maxHeight - 44) * values[i]! / max),
                    margin: EdgeInsets.symmetric(horizontal: math.min(18, w * 0.2)),
                    decoration: BoxDecoration(color: context.colors.primary, borderRadius: const BorderRadius.vertical(top: Radius.circular(4))),
                  ),
                  SizedBox(height: 22, child: Text(terms[i].s('name'), maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.labelSmall)),
                ]),
              ),
          ]),
        ]);
      }),
    );
  }
}

// =============================================================================================
// Syllabus mastery
// =============================================================================================

const masteryLevels = <(String, String, IconData)>[
  ('not_started', 'Not started', Icons.radio_button_unchecked),
  ('learning', 'Learning', Icons.menu_book_outlined),
  ('practising', 'Practising', Icons.fitness_center),
  ('mastered', 'Mastered', Icons.verified_outlined),
];

double masteryOf(List<Json> units) {
  var total = 0, score = 0;
  for (final u in units) {
    for (final t in u.data.l('topics')) {
      total += 3;
      score += masteryLevels.indexWhere((m) => m.$1 == t.s('status', 'not_started')).clamp(0, 3);
    }
  }
  return total == 0 ? 0 : score / total;
}

/// Spaced gaps for revising a mastered topic: 2 days, then a week, two weeks, a month.
DateTime nextRevision(int reviews) => DateTime.now().add(Duration(days: const [2, 7, 14, 30, 60][reviews.clamp(0, 4)]));

class SyllabusScreen extends ConsumerWidget {
  const SyllabusScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final units = watchRecords(ref, 'unit').valueOrNull ?? const <Json>[];
    return _page(context, ref, 'Syllabus mastery', (o) {
      final courses = [for (final t in o.l('terms').reversed) ...t.l('courses').where((c) => c.so('finalGrade') == null)];
      if (courses.isEmpty) return const EmptyState(icon: Icons.checklist, title: 'No running courses', message: 'Courses with a final grade are finished, so they are not shown here.');
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Break each subject into units and topics, then move every topic from Not started to Mastered.', style: context.text.bodySmall),
        const SizedBox(height: Space.md),
        for (final c in courses)
          Builder(builder: (context) {
            final mine = units.where((u) => u.s('refId') == c.s('id')).toList();
            final m = masteryOf(mine);
            final topics = mine.fold(0, (n, u) => n + u.data.l('topics').length);
            return Padding(
              padding: const EdgeInsets.only(bottom: Space.sm),
              child: AppCard(
                onTap: () => pushPage(context, CourseSyllabusScreen(course: c)),
                child: Row(children: [
                  ProgressRing(value: m, size: 52, stroke: 6, color: courseColor(context, c), center: Text('${(m * 100).round()}%', style: context.text.labelMedium)),
                  const SizedBox(width: Space.md),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(c.s('name'), style: context.text.titleSmall),
                      Text(mine.isEmpty ? 'No units yet' : '${mine.length} unit${mine.length == 1 ? '' : 's'} · $topics topic${topics == 1 ? '' : 's'}', style: context.text.bodySmall),
                    ]),
                  ),
                  const Icon(Icons.chevron_right),
                ]),
              ),
            );
          }),
      ]);
    });
  }
}

class CourseSyllabusScreen extends ConsumerWidget {
  const CourseSyllabusScreen({super.key, required this.course});
  final Json course;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final units = (watchRecords(ref, 'unit').valueOrNull ?? const <Json>[]).where((u) => u.s('refId') == course.s('id')).toList()
      ..sort((a, b) => a.data.i('order').compareTo(b.data.i('order')));
    return Scaffold(
      appBar: AppBar(title: Text(course.s('name'))),
      floatingActionButton: FloatingActionButton.extended(heroTag: null, onPressed: () => _editUnit(context, ref, null, units.length), icon: const Icon(Icons.add), label: const Text('Unit')),
      body: ListView(padding: Space.page.copyWith(bottom: 96), children: [
        Readable(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (units.isEmpty)
              EmptyState(
                icon: Icons.checklist,
                title: 'No units yet',
                message: 'Add a unit (for example "Unit 1: Limits"), then its topics, one per line.',
                actionLabel: 'Add a unit',
                onAction: () => _editUnit(context, ref, null, 0),
              )
            else ...[
              Row(children: [
                for (final m in masteryLevels)
                  Expanded(
                    child: Column(children: [
                      Icon(m.$3, size: 20, color: _levelColor(context, m.$1)),
                      Text('${units.fold(0, (n, u) => n + u.data.l('topics').where((t) => t.s('status', 'not_started') == m.$1).length)}', style: context.text.titleMedium),
                      Text(m.$2, style: context.text.labelSmall, textAlign: TextAlign.center),
                    ]),
                  ),
              ]),
              const SizedBox(height: Space.md),
            ],
            for (final u in units)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.sm),
                child: AppCard(
                  padding: const EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.xs, Space.sm),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      Expanded(child: Text(u.s('title'), style: context.text.titleSmall)),
                      Text('${(masteryOf([u]) * 100).round()}%', style: context.text.labelLarge),
                      IconButton(tooltip: 'Edit unit', icon: const Icon(Icons.edit_outlined), onPressed: () => _editUnit(context, ref, u, units.length)),
                    ]),
                    for (final (i, t) in u.data.l('topics').indexed)
                      Bleed(child: ListTile(
                        contentPadding: tileInset,
                        dense: true,
                        leading: Icon(masteryLevels.firstWhere((m) => m.$1 == t.s('status', 'not_started'), orElse: () => masteryLevels.first).$3, color: _levelColor(context, t.s('status', 'not_started'))),
                        title: Text(t.s('name')),
                        subtitle: Text(masteryLevels.firstWhere((m) => m.$1 == t.s('status', 'not_started'), orElse: () => masteryLevels.first).$2),
                        trailing: PopupMenuButton<String>(
                          tooltip: 'Change status of ${t.s('name')}',
                          onSelected: (v) => _setStatus(context, ref, u, i, v),
                          itemBuilder: (_) => [for (final m in masteryLevels) PopupMenuItem(value: m.$1, child: Row(children: [Icon(m.$3, size: 18), const SizedBox(width: 8), Text(m.$2)]))],
                        ),
                        onTap: () {
                          final at = masteryLevels.indexWhere((m) => m.$1 == t.s('status', 'not_started'));
                          _setStatus(context, ref, u, i, masteryLevels[(at + 1) % masteryLevels.length].$1);
                        },
                      )),
                  ]),
                ),
              ),
          ]),
        ),
      ]),
    );
  }

  Color _levelColor(BuildContext context, String s) => switch (s) {
        'mastered' => context.tones.success,
        'practising' => context.tones.info,
        'learning' => context.tones.warning,
        _ => context.colors.onSurfaceVariant,
      };

  Future<void> _setStatus(BuildContext context, WidgetRef ref, Json unit, int index, String status) async {
    haptic(ref);
    final topics = [for (final t in unit.data.l('topics')) Map<String, dynamic>.from(t)];
    final t = topics[index];
    final was = t['status'];
    t['status'] = status;
    if (status == 'mastered' && was != 'mastered') {
      t['reviews'] = 0;
      t['nextReview'] = Fmt.isoDate(nextRevision(0));
    } else if (status != 'mastered') {
      t.remove('nextReview');
    }
    await guard(context, () => saveRecord(ref, id: unit.s('id'), kind: 'unit', refId: course.s('id'), data: {...unit.data, 'topics': topics}));
  }

  Future<void> _editUnit(BuildContext context, WidgetRef ref, Json? unit, int count) async {
    final title = TextEditingController(text: unit?.s('title') ?? 'Unit ${count + 1}');
    final old = unit?.data.l('topics') ?? const <Json>[];
    final topics = TextEditingController(text: old.map((t) => t.s('name')).join('\n'));
    await showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(unit == null ? 'New unit' : 'Edit unit', style: ctx.text.titleLarge),
          const SizedBox(height: Space.md),
          TextField(controller: title, decoration: const InputDecoration(labelText: 'Unit name')),
          const SizedBox(height: Space.md),
          TextField(controller: topics, decoration: const InputDecoration(labelText: 'Topics', helperText: 'One per line'), minLines: 4, maxLines: 10),
          const SizedBox(height: Space.md),
          PrimaryButton(
            label: 'Save',
            onPressed: () async {
              if (title.text.trim().isEmpty) return toast(ctx, 'Give the unit a name.');
              final names = topics.text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
              final kept = {for (final t in old) t.s('name'): t};
              final ok = await guard(
                ctx,
                () => saveRecord(ref, id: unit?.s('id'), kind: 'unit', title: title.text.trim(), refId: course.s('id'), data: {
                  'order': unit?.data.i('order') ?? count,
                  'topics': [for (final n in names) kept[n] ?? {'name': n, 'status': 'not_started'}],
                }),
              );
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
          if (unit != null)
            TextButton(
              onPressed: () async {
                if (await confirmDelete(ctx, ref, unit, what: 'this unit') && ctx.mounted) Navigator.pop(ctx);
              },
              child: Text('Delete unit', style: TextStyle(color: ctx.colors.error)),
            ),
        ]));
  }
}

// =============================================================================================
// Revision scheduler
// =============================================================================================

class RevisionScreen extends ConsumerWidget {
  const RevisionScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final units = watchRecords(ref, 'unit').valueOrNull ?? const <Json>[];
    final cards = watchRecords(ref, 'card').valueOrNull ?? const <Json>[];
    final decks = watchRecords(ref, 'deck').valueOrNull ?? const <Json>[];
    final mistakes = watchRecords(ref, 'mistake').valueOrNull ?? const <Json>[];
    final overview = (ref.watch(getJson(overviewPath)).valueOrNull as Map?)?.cast<String, dynamic>();
    final today = Fmt.isoDate(DateTime.now());
    final topics = <(Json, int, Json)>[
      for (final u in units)
        for (final (i, t) in u.data.l('topics').indexed)
          if (t.so('nextReview') != null && t.s('nextReview').compareTo(today) <= 0) (u, i, t),
    ];
    final upcoming = <(Json, Json)>[
      for (final u in units)
        for (final t in u.data.l('topics'))
          if (t.so('nextReview') != null && t.s('nextReview').compareTo(today) > 0) (u, t),
    ]..sort((a, b) => a.$2.s('nextReview').compareTo(b.$2.s('nextReview')));
    final openMistakes = mistakes.where((m) => !m.data.b('fixed')).toList();
    String courseName(String id) => overview == null ? '' : courseLabel(findCourse(overview, id) ?? const {});
    return Scaffold(
      appBar: AppBar(title: const Text('Revision')),
      body: ListView(padding: Space.page.copyWith(bottom: 96), children: [
        Readable(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Mastered topics come back for revision after 2 days, a week, two weeks and a month. Flashcards follow their own spacing.', style: context.text.bodySmall),
            const SectionHeader('Flashcards due'),
            Builder(builder: (context) {
              final due = cardsDue(cards);
              if (due.isEmpty) return const EmptyState(icon: Icons.style_outlined, title: 'No cards due', message: 'Come back tomorrow, or add a deck in Flashcards.', compact: true);
              final byDeck = <String, int>{};
              for (final c in due) {
                byDeck.update(c.s('refId'), (n) => n + 1, ifAbsent: () => 1);
              }
              return AppCard(
                padding: const EdgeInsets.symmetric(vertical: Space.xs),
                child: Column(children: [
                  for (final e in byDeck.entries)
                    ListTile(
                      leading: const Icon(Icons.style_outlined),
                      title: Text(decks.where((d) => d.s('id') == e.key).firstOrNull?.s('title') ?? 'Deck'),
                      trailing: Text('${e.value} due'),
                      onTap: () {
                        final deck = decks.where((d) => d.s('id') == e.key).firstOrNull;
                        if (deck != null) pushPage(context, ReviewScreen(deck: deck));
                      },
                    ),
                ]),
              );
            }),
            const SectionHeader('Topics to revise today'),
            if (topics.isEmpty)
              const EmptyState(icon: Icons.event_repeat, title: 'No topics due', message: 'Mark topics Mastered in Syllabus mastery and they come back here to revise.', compact: true)
            else
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: Space.xs),
                child: Column(children: [
                  for (final (u, i, t) in topics)
                    ListTile(
                      title: Text(t.s('name')),
                      subtitle: Text('${courseName(u.s('refId'))} · ${u.s('title')}'),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        TextButton(onPressed: () => _revised(context, ref, u, i, true), child: const Text('Revised')),
                        IconButton(tooltip: 'Needs more practice', icon: const Icon(Icons.replay), onPressed: () => _revised(context, ref, u, i, false)),
                      ]),
                    ),
                ]),
              ),
            if (upcoming.isNotEmpty) ...[
              const SectionHeader('Coming up'),
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: Space.xs),
                child: Column(children: [
                  for (final (u, t) in upcoming.take(8))
                    ListTile(dense: true, title: Text(t.s('name')), subtitle: Text(u.s('title')), trailing: Text(daysUntil(parseDate(t.s('nextReview'))))),
                ]),
              ),
            ],
            const SectionHeader('Mistakes to look at again'),
            if (openMistakes.isEmpty)
              const EmptyState(icon: Icons.error_outline, title: 'No open mistakes', message: 'Log mistakes from tests and practice in the Mistake notebook.', compact: true)
            else
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: Space.xs),
                child: Column(children: [for (final m in openMistakes.take(6)) ListTile(leading: const Icon(Icons.error_outline), title: Text(m.s('title')), subtitle: Text(m.data.s('fix')))]),
              ),
          ]),
        ),
      ]),
    );
  }

  Future<void> _revised(BuildContext context, WidgetRef ref, Json unit, int index, bool ok) async {
    final topics = [for (final t in unit.data.l('topics')) Map<String, dynamic>.from(t)];
    final t = topics[index];
    if (ok) {
      final n = ((t['reviews'] as num?) ?? 0).toInt() + 1;
      t['reviews'] = n;
      t['nextReview'] = Fmt.isoDate(nextRevision(n));
    } else {
      t['status'] = 'practising';
      t.remove('nextReview');
    }
    await guard(context, () => saveRecord(ref, id: unit.s('id'), kind: 'unit', refId: unit.s('refId'), data: {...unit.data, 'topics': topics}));
  }
}

// =============================================================================================
// Assignments and backlogs
// =============================================================================================

class AssignmentsScreen extends ConsumerStatefulWidget {
  const AssignmentsScreen({super.key});

  @override
  ConsumerState<AssignmentsScreen> createState() => _AssignmentsState();
}

class _AssignmentsState extends ConsumerState<AssignmentsScreen> {
  var _filter = 'pending';

  @override
  Widget build(BuildContext context) => _page(context, ref, 'Assignments', (o) {
        final all = <(Json, Json)>[
          for (final t in o.l('terms'))
            for (final c in t.l('courses'))
              for (final a in c.l('assessments'))
                if (const ['assignment', 'project', 'lab'].contains(a.s('type'))) (c, a),
        ]..sort((x, y) => (x.$2.so('dueDate') ?? '9999').compareTo(y.$2.so('dueDate') ?? '9999'));
        final todayIso = Fmt.isoDate(DateTime.now());
        bool late(Json a) => !a.b('submitted') && a.so('dueDate') != null && a.s('dueDate').compareTo(todayIso) < 0;
        final shown = all.where((e) => switch (_filter) {
              'pending' => !e.$2.b('submitted'),
              'late' => late(e.$2),
              'done' => e.$2.b('submitted'),
              _ => true,
            }).toList();
        final done = all.where((e) => e.$2.b('submitted')).length;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AppCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$done of ${all.length} handed in', style: context.text.titleSmall),
              const SizedBox(height: Space.sm),
              MeterBar(value: all.isEmpty ? 0 : done / all.length, color: context.tones.success),
              if (all.where((e) => late(e.$2)).isNotEmpty) ...[
                const SizedBox(height: Space.sm),
                Row(children: [Icon(Icons.warning_amber_rounded, size: 16, color: context.tones.danger), const SizedBox(width: 4), Text('${all.where((e) => late(e.$2)).length} past the due date')]),
              ],
            ]),
          ),
          const SizedBox(height: Space.md),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'pending', label: Text('To do')),
              ButtonSegment(value: 'late', label: Text('Late')),
              ButtonSegment(value: 'done', label: Text('Handed in')),
              ButtonSegment(value: 'all', label: Text('All')),
            ],
            selected: {_filter},
            onSelectionChanged: (s) => setState(() => _filter = s.first),
          ),
          const SizedBox(height: Space.md),
          if (all.isEmpty)
            const EmptyState(
              icon: Icons.assignment_outlined,
              title: 'No assignments yet',
              message: 'In a course, add a mark and set its type to Assignment, Project or Lab. It shows up here to tick off when handed in.',
            )
          else if (shown.isEmpty)
            const EmptyState(icon: Icons.done_all, title: 'Nothing in this list', message: 'Try another filter above.', compact: true)
          else
            for (final (c, a) in shown)
              Bleed(child: CheckboxListTile(
                contentPadding: tileInset,
                value: a.b('submitted'),
                onChanged: (v) {
                  haptic(ref);
                  guard(context, () => ref.act((api) => api.put('/personal/assessments/${a.s('id')}', {'submitted': v}), refresh: [overviewPath]));
                },
                title: Text(a.s('name')),
                subtitle: Text([
                  courseLabel(c),
                  if (a.so('dueDate') != null) 'due ${Fmt.day(parseDate(a.s('dueDate')))}',
                  if (late(a)) 'late',
                ].join(' · ')),
                secondary: Icon(assessmentIcon(a.s('type')), color: late(a) ? context.tones.danger : courseColor(context, c)),
              )),
        ]);
      });
}

class BacklogScreen extends ConsumerWidget {
  const BacklogScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => _page(context, ref, 'Backlogs', (o) {
        final scale = scaleOf(o);
        final failPoints = scale.isEmpty ? 0.0 : scale.last.points;
        final terms = o.l('terms');
        String key(Json c) => (c.s('code').trim().isEmpty ? c.s('name') : c.s('code')).toLowerCase().trim();
        final open = <(Json, Json)>[], cleared = <(Json, Json, Json)>[];
        for (var i = 0; i < terms.length; i++) {
          for (final c in terms[i].l('courses')) {
            if (c.so('finalGrade') == null || c['points'] == null || c.d('points') > failPoints) continue;
            Json? passed;
            for (var j = i + 1; j < terms.length; j++) {
              for (final later in terms[j].l('courses')) {
                if (key(later) == key(c) && later['points'] != null && later.d('points') > failPoints) passed = later;
              }
            }
            passed == null ? open.add((terms[i], c)) : cleared.add((terms[i], c, passed));
          }
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
            'A backlog is a course with a failing final grade (${scale.isEmpty ? 'the lowest letter' : scale.last.letter}). It clears when the same course code passes in a later semester.',
            style: context.text.bodySmall,
          ),
          const SectionHeader('To clear'),
          if (open.isEmpty)
            AppCard(child: Row(children: [Icon(Icons.celebration_outlined, color: context.tones.success), const SizedBox(width: Space.md), const Expanded(child: Text('No backlogs. Keep it that way!'))]))
          else
            for (final (t, c) in open)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.sm),
                child: AppCard(
                  onTap: () => pushPage(context, PersonalCourseScreen(courseId: c.s('id'))),
                  child: Row(children: [
                    IconTile(Icons.replay_circle_filled_outlined, color: context.tones.danger),
                    const SizedBox(width: Space.md),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(c.s('name'), style: context.text.titleSmall),
                        Text('${t.s('name')} · ${c.s('finalGrade')} · ${fmtNum(c.d('credits'))} credits', style: context.text.bodySmall),
                        Text('To clear it, add the course again in the semester you retake it, with the same code.', style: context.text.bodySmall),
                      ]),
                    ),
                  ]),
                ),
              ),
          if (cleared.isNotEmpty) ...[
            const SectionHeader('Cleared'),
            for (final (t, c, p) in cleared)
              ListTile(
                leading: Icon(Icons.check_circle_outline, color: context.tones.success),
                title: Text(c.s('name')),
                subtitle: Text('Failed in ${t.s('name')}, passed with ${p.s('letter')} in ${p.s('termName')}'),
              ),
          ],
        ]);
      });
}

/// Shown on course pages and the Learn command centre.
Widget masteryBadge(BuildContext context, List<Json> units) {
  final m = masteryOf(units);
  return StatusBadge('${(m * 100).round()}% mastered', icon: Icons.checklist, tone: m >= 0.75 ? Tone.success : Tone.neutral, dense: true);
}
