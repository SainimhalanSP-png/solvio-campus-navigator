import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../home/home_widgets.dart' show TabPage;
import '../productivity/files_screen.dart';
import '../productivity/focus_screen.dart';
import '../productivity/habits_screen.dart';
import '../productivity/notes_screen.dart';
import '../ui/components.dart';
import 'attendance_day.dart';

/// The personal side of Solvio: academics a person keeps for themselves. Nothing here comes from, or goes
/// to, an institution — the server keeps personal accounts out of every institution area and vice versa.

const _overview = '/personal/overview';

/// Opens a personal page.
void pushPage(BuildContext context, Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

String _todayIso() => Fmt.isoDate(DateTime.now());
String timetableToday() => '/personal/timetable?from=${_todayIso()}&to=${_todayIso()}';

/// Personal tab order: Home, Learn, Plan, Workspace, Profile.
class PersonalTabs {
  static const home = 0;
  static const learn = 1;
  static const academics = learn;
  static const plan = 2;
  static const planner = plan;
  static const workspace = 3;
  static const profile = 4;
}

void refreshPersonal(WidgetRef ref) {
  ref.invalidate(getJson(_overview));
  ref.invalidate(getJson(timetableToday()));
}

Color courseColor(BuildContext context, Json c) => parseHex(c.so('color')) ?? context.colors.primary;

/// Short name for a course: its code when it has one, else its name.
String courseLabel(Json c) => c.s('code').trim().isEmpty ? c.s('name') : c.s('code');

String fmtNum(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

Json? findCourse(Json overview, String id) {
  for (final t in overview.l('terms')) {
    for (final c in t.l('courses')) {
      if (c.s('id') == id) return c;
    }
  }
  return null;
}

Future<void> openAttendance(BuildContext context, {DateTime? date, String? courseId}) =>
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => MarkAttendanceScreen(date: date, courseId: courseId)));

String attendanceRecovery(Json a) {
  final need = a.i('needInRow');
  final target = fmtNum(a.d('target'));
  if (need > 0) return 'Attend the next $need in a row to get back to $target%.';
  return 'Below your $target% target.';
}

// =============================================================================================
// Academics
// =============================================================================================

class PersonalAcademicsScreen extends ConsumerWidget {
  const PersonalAcademicsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overview = ref.watch(getJson(_overview));
    final o = (overview.valueOrNull as Map?)?.cast<String, dynamic>();
    return TabPage(
      title: 'Academics',
      onRefresh: () async {
        ref.invalidate(getJson(_overview));
        await ref.read(getJson(_overview).future);
      },
      actions: [
        IconButton(
          tooltip: 'Grading and attendance rules',
          icon: const Icon(Icons.tune),
          onPressed: o == null ? null : () => showGradingSheet(context, ref, o.m('settings')),
        ),
      ],
      fab: o == null
          ? null
          : FloatingActionButton.extended(heroTag: null, onPressed: () => showCourseSheet(context, ref, o), icon: const Icon(Icons.add), label: const Text('Course')),
      children: [
        AsyncView(
          overview,
          onRetry: () => ref.invalidate(getJson(_overview)),
          loading: const LoadingSkeleton(padding: EdgeInsets.zero),
          builder: (raw) => _content(context, ref, (raw as Map).cast<String, dynamic>()),
        ),
      ],
    );
  }

  Widget _content(BuildContext context, WidgetRef ref, Json o) {
    final terms = o.l('terms');
    final max = o.m('settings').d('maxGradePoints', 10);
    if (terms.isEmpty) {
      return EmptyState(
        icon: Icons.school_outlined,
        title: 'No courses yet',
        message: 'Add your courses term by term. Past terms can carry just a final grade; current ones can track every mark.',
        actionLabel: 'Add a course',
        onAction: () => showCourseSheet(context, ref, o),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AppCard(
        child: Row(children: [
          ProgressRing(
            value: o['cgpa'] == null ? 0 : (o.d('cgpa') / max).clamp(0, 1),
            size: 84,
            center: Text(o['cgpa'] == null ? '—' : o.d('cgpa').toStringAsFixed(2), style: context.text.titleLarge),
          ),
          const SizedBox(width: Space.lg),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('CGPA', style: context.text.titleMedium),
              Text('${fmtNum(o.d('earnedCredits'))} credits graded · out of ${fmtNum(max)}', style: context.text.bodyMedium),
              const SizedBox(height: Space.xs),
              Text('Worked out from your own grading scale. Change it with the sliders icon above.',
                  style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
            ]),
          ),
        ]),
      ),
      for (final t in terms.reversed) ...[
        SectionHeader(
          t.s('name', 'Courses'),
          subtitle: [
            if (t['gpa'] != null) 'GPA ${t.d('gpa').toStringAsFixed(2)}',
            '${t.l('courses').length} course${t.l('courses').length == 1 ? '' : 's'}',
          ].join(' · '),
        ),
        for (final c in t.l('courses'))
          Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: _CourseCard(course: c)),
      ],
    ]);
  }
}

class _CourseCard extends StatelessWidget {
  const _CourseCard({required this.course});
  final Json course;

  @override
  Widget build(BuildContext context) {
    final c = course;
    final a = c.m('attendance');
    final color = courseColor(context, c);
    final tracked = a.i('held') > 0;
    final below = tracked && a.d('percent') < a.d('target');
    return AppCard(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PersonalCourseScreen(courseId: c.s('id')))),
      padding: const EdgeInsets.all(Space.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(width: 4, height: 40, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: Space.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c.s('name'), style: context.text.titleSmall),
              Text([if (c.s('code').isNotEmpty) c.s('code'), '${fmtNum(c.d('credits'))} credits'].join(' · '), style: context.text.bodySmall),
            ]),
          ),
          if (c.so('letter') != null)
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(c.s('letter'), style: context.text.titleLarge?.copyWith(color: color)),
              if (c['percent'] != null) Text(Fmt.pct(c.d('percent')), style: context.text.labelSmall),
            ])
          else
            Text('No marks yet', style: context.text.labelSmall?.copyWith(color: context.colors.onSurfaceVariant)),
        ]),
        if (tracked) ...[
          const SizedBox(height: Space.sm),
          MeterBar(value: a.d('percent') / 100, target: a.d('target') / 100, color: below ? context.tones.danger : context.tones.success),
          Text(
            below ? 'Attendance ${Fmt.pct(a.d('percent'))} · ${attendanceRecovery(a)}' : 'Attendance ${Fmt.pct(a.d('percent'))} · can miss ${a.i('canMiss')} more',
            style: context.text.bodySmall,
          ),
        ],
      ]),
    );
  }
}

// =============================================================================================
// One course
// =============================================================================================

class PersonalCourseScreen extends ConsumerWidget {
  const PersonalCourseScreen({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overview = ref.watch(getJson(_overview));
    final o = (overview.valueOrNull as Map?)?.cast<String, dynamic>();
    final c = o == null ? null : findCourse(o, courseId);
    return Scaffold(
      appBar: AppBar(
        title: Text(c == null ? 'Course' : courseLabel(c)),
        actions: c == null || o == null
            ? null
            : [
                IconButton(tooltip: 'Edit course', icon: const Icon(Icons.edit_outlined), onPressed: () => showCourseSheet(context, ref, o, existing: c)),
                IconButton(
                  tooltip: 'Delete course',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    final yes = await confirm(context,
                        title: 'Delete ${c.s('name')}?', message: 'Its marks, attendance and class times go too. This can\'t be undone.', action: 'Delete', destructive: true);
                    if (!yes || !context.mounted) return;
                    final ok = await guard(context, () => ref.act((api) => api.delete('/personal/courses/$courseId'), refresh: [_overview]));
                    if (ok && context.mounted) Navigator.pop(context);
                  },
                ),
              ],
      ),
      body: AsyncView(overview, onRetry: () => ref.invalidate(getJson(_overview)), builder: (_) {
        if (c == null) return const EmptyState(icon: Icons.search_off, title: 'This course is gone', message: 'It may have been deleted on another device.');
        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(getJson(_overview)),
          child: ListView(padding: Space.page.copyWith(bottom: 96), children: [
            Readable(child: _body(context, ref, c, o!)),
          ]),
        );
      }),
    );
  }

  Widget _body(BuildContext context, WidgetRef ref, Json c, Json o) {
    final a = c.m('attendance');
    final color = courseColor(context, c);
    final graded = c.d('gradedWeight');
    final total = c.d('totalWeight');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(c.s('name'), style: context.text.headlineSmall),
      Text(
        [c.so('termName'), '${fmtNum(c.d('credits'))} credits', c.so('teacher'), c.so('room')].whereType<String>().where((x) => x.isNotEmpty).join(' · '),
        style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant),
      ),
      const SizedBox(height: Space.lg),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: StatCard(
            label: 'Grade',
            value: c.so('letter') ?? '—',
            caption: c.so('finalGrade') != null
                ? 'Final grade you entered'
                : c['percent'] == null
                    ? 'Add marks to see it'
                    : '${Fmt.pct(c.d('percent'))} on ${fmtNum(graded)}% graded so far',
            icon: Icons.grade_outlined,
          ),
        ),
        const SizedBox(width: Space.md),
        Expanded(
          child: StatCard(
            label: 'Attendance',
            value: a.i('held') == 0 ? '—' : Fmt.pct(a.d('percent')),
            caption: a.i('held') == 0 ? 'Not tracked yet' : '${a.i('attended')} of ${a.i('held')} classes',
            icon: Icons.how_to_reg_outlined,
            tone: a.i('held') > 0 && a.d('percent') < a.d('target') ? Tone.danger : Tone.success,
          ),
        ),
      ]),
      const SizedBox(height: Space.md),
      AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Attendance by day', style: context.text.titleSmall),
          const SizedBox(height: Space.xs),
          Text(
            a.i('held') == 0
                ? 'Pick a day, set how many classes were held and how many you went to. Your percentage keeps itself up to date.'
                : a.d('percent') < a.d('target')
                    ? attendanceRecovery(a)
                    : 'You can miss ${a.i('canMiss')} more and stay at or above ${fmtNum(a.d('target'))}%.',
            style: context.text.bodySmall,
          ),
          const SizedBox(height: Space.md),
          PrimaryButton(label: 'Mark attendance', icon: Icons.how_to_reg_outlined, onPressed: () => openAttendance(context, courseId: courseId)),
          if (a['remaining'] != null) ...[
            const SizedBox(height: Space.sm),
            Text('${a.i('remaining')} classes left this term.', style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
          ],
          if (a.i('baseHeld') > 0) ...[
            const SizedBox(height: Space.xs),
            Text('Includes ${a.i('baseAttended')} of ${a.i('baseHeld')} from before you logged by day.',
                style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
          ],
          if (a.l('log').isNotEmpty) ...[
            const SizedBox(height: Space.md),
            const Divider(height: 1),
            for (final day in a.l('log').take(10))
              Bleed(child: ListTile(
                contentPadding: tileInset,
                dense: true,
                leading: Icon(
                  day.i('attended') == day.i('held') ? Icons.check_circle_outline : Icons.remove_circle_outline,
                  color: day.i('attended') == day.i('held') ? context.tones.success : context.tones.danger,
                ),
                title: Text(Fmt.dayLong(parseDate(day.s('date')))),
                trailing: Text('${day.i('attended')} of ${day.i('held')}', style: context.text.labelLarge),
                onTap: () => openAttendance(context, date: parseDate(day.s('date')), courseId: courseId),
              )),
            if (a.l('log').length > 10)
              Text('and ${a.l('log').length - 10} earlier days', style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
          ],
        ]),
      ),
      SectionHeader(
        'Marks',
        subtitle: total == 0 ? 'Add each test, assignment or exam with its weight.' : 'Weights add up to ${fmtNum(total)}%${total != 100 ? ' — usually they make 100%' : ''}',
        actionLabel: 'Add',
        onAction: () => showAssessmentSheet(context, ref, courseId),
      ),
      if (c.l('assessments').isEmpty)
        EmptyState(icon: Icons.assignment_outlined, title: 'No marks yet', compact: true, actionLabel: 'Add a mark', onAction: () => showAssessmentSheet(context, ref, courseId))
      else
        AppCard(
          padding: const EdgeInsets.symmetric(vertical: Space.xs),
          child: Column(children: [
            for (final x in c.l('assessments'))
              ListTile(
                title: Text(x.s('name')),
                subtitle: Text([
                  '${fmtNum(x.d('weight'))}% of the grade',
                  if (x.so('dueDate') != null) Fmt.day(parseDate(x.s('dueDate'))),
                ].join(' · ')),
                trailing: Text(
                  x['score'] == null ? '— / ${fmtNum(x.d('maxMarks'))}' : '${fmtNum(x.d('score'))} / ${fmtNum(x.d('maxMarks'))}',
                  style: context.text.titleSmall?.copyWith(
                    color: x['score'] == null ? context.colors.onSurfaceVariant : color,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                onTap: () => showAssessmentSheet(context, ref, courseId, existing: x),
              ),
          ]),
        ),
      SectionHeader('Weekly classes', subtitle: 'They appear in your planner and remind you before class.', actionLabel: 'Add', onAction: () => showClassSheet(context, ref, courseId, c)),
      if (c.l('classes').isEmpty)
        EmptyState(icon: Icons.schedule, title: 'No class times', compact: true, actionLabel: 'Add a class time', onAction: () => showClassSheet(context, ref, courseId, c))
      else
        AppCard(
          padding: const EdgeInsets.symmetric(vertical: Space.xs),
          child: Column(children: [
            for (final k in c.l('classes'))
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: color.withValues(alpha: 0.12),
                  child: Text(Fmt.weekdayShort(k.i('weekday')), style: context.text.labelSmall?.copyWith(color: color)),
                ),
                title: Text('${Fmt.hm(k.s('start'))} – ${Fmt.hm(k.s('end'))}'),
                subtitle: Text([k.so('kind'), k.so('room')].whereType<String>().where((x) => x.isNotEmpty).join(' · ')),
                trailing: IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.close),
                  onPressed: () => guard(context, () => ref.act((api) => api.delete('/personal/classes/${k.s('id')}'), refresh: [_overview, timetableToday()])),
                ),
              ),
          ]),
        ),
      if (c.s('notes').isNotEmpty) ...[
        const SectionHeader('Notes'),
        AppCard(child: Text(c.s('notes'))),
      ],
    ]);
  }
}

// =============================================================================================
// Editors
// =============================================================================================

const _palette = ['#3D5A80', '#2A9D8F', '#E76F51', '#8E7DBE', '#B5838D', '#6B705C', '#D4A373', '#457B9D'];

Future<void> showCourseSheet(BuildContext context, WidgetRef ref, Json overview, {Json? existing}) async {
  final terms = overview.l('terms');
  final latest = terms.isEmpty ? null : terms.last;
  final e = existing ?? const <String, dynamic>{};
  final att = e.m('attendance');
  final name = TextEditingController(text: e.s('name'));
  final code = TextEditingController(text: e.s('code'));
  final credits = TextEditingController(text: existing == null ? '3' : fmtNum(e.d('credits')));
  final term = TextEditingController(text: e.s('termName', latest?.s('name') ?? 'Semester 1'));
  final teacher = TextEditingController(text: e.s('teacher'));
  final room = TextEditingController(text: e.s('room'));
  final attended = TextEditingController(text: existing == null || att.i('baseHeld') == 0 ? '' : '${att.i('baseAttended')}');
  final held = TextEditingController(text: existing == null || att.i('baseHeld') == 0 ? '' : '${att.i('baseHeld')}');
  final remaining = TextEditingController(text: att['remaining'] == null ? '' : '${att.i('remaining')}');
  final finalGrade = TextEditingController(text: e.s('finalGrade'));
  final notes = TextEditingController(text: e.s('notes'));
  var color = e.so('color') ?? _palette[terms.fold<int>(0, (n, t) => n + t.l('courses').length) % _palette.length];

  int termOrderFor(String name) {
    for (final t in terms) {
      if (t.s('name') == name) return t.i('order');
    }
    final digits = RegExp(r'\d+').firstMatch(name)?.group(0);
    if (digits != null) return (int.tryParse(digits) ?? 99).clamp(0, 99);
    return terms.isEmpty ? 1 : (terms.last.i('order') + 1).clamp(0, 99);
  }

  await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(existing == null ? 'Add a course' : 'Edit course', style: ctx.text.titleLarge),
          const SizedBox(height: Space.md),
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Course name'), textCapitalization: TextCapitalization.sentences),
          const SizedBox(height: Space.md),
          Row(children: [
            Expanded(child: TextField(controller: code, decoration: const InputDecoration(labelText: 'Code (optional)'), textCapitalization: TextCapitalization.characters)),
            const SizedBox(width: Space.md),
            SizedBox(width: 110, child: TextField(controller: credits, decoration: const InputDecoration(labelText: 'Credits'), keyboardType: const TextInputType.numberWithOptions(decimal: true))),
          ]),
          const SizedBox(height: Space.md),
          TextField(controller: term, decoration: const InputDecoration(labelText: 'Term', helperText: 'e.g. Semester 3, Year 2, Spring 2027')),
          if (terms.isNotEmpty) ...[
            const SizedBox(height: Space.xs),
            Wrap(spacing: Space.xs, children: [
              for (final t in terms) ActionChip(label: Text(t.s('name')), onPressed: () => setState(() => term.text = t.s('name'))),
            ]),
          ],
          const SizedBox(height: Space.md),
          Row(children: [
            Expanded(child: TextField(controller: teacher, decoration: const InputDecoration(labelText: 'Teacher (optional)'))),
            const SizedBox(width: Space.md),
            Expanded(child: TextField(controller: room, decoration: const InputDecoration(labelText: 'Room (optional)'))),
          ]),
          const SizedBox(height: Space.md),
          Text('Colour', style: ctx.text.labelMedium),
          const SizedBox(height: Space.xs),
          Wrap(spacing: Space.sm, children: [
            for (final p in _palette)
              InkWell(
                customBorder: const CircleBorder(),
                onTap: () => setState(() => color = p),
                child: CircleAvatar(
                  radius: 15,
                  backgroundColor: parseHex(p),
                  child: color == p ? const Icon(Icons.check, size: 16, color: Colors.white) : null,
                ),
              ),
          ]),
          const SizedBox(height: Space.lg),
          Text('Attendance before you log by day (optional)', style: ctx.text.labelMedium),
          Text('If the term started before you used Solvio, add those classes here once. Daily marks add to them.', style: ctx.text.bodySmall),
          const SizedBox(height: Space.xs),
          Row(children: [
            Expanded(child: TextField(controller: attended, decoration: const InputDecoration(labelText: 'Attended'), keyboardType: TextInputType.number)),
            const SizedBox(width: Space.sm),
            Expanded(child: TextField(controller: held, decoration: const InputDecoration(labelText: 'Held'), keyboardType: TextInputType.number)),
            const SizedBox(width: Space.sm),
            Expanded(child: TextField(controller: remaining, decoration: const InputDecoration(labelText: 'Still to come'), keyboardType: TextInputType.number)),
          ]),
          const SizedBox(height: Space.md),
          TextField(
            controller: finalGrade,
            decoration: const InputDecoration(labelText: 'Final grade (optional)', helperText: 'For finished courses: a letter from your scale, e.g. A. It overrides marks.'),
            textCapitalization: TextCapitalization.characters,
          ),
          const SizedBox(height: Space.md),
          TextField(controller: notes, decoration: const InputDecoration(labelText: 'Notes (optional)'), maxLines: 3, minLines: 1),
          const SizedBox(height: Space.lg),
          PrimaryButton(
            label: existing == null ? 'Add course' : 'Save',
            onPressed: () async {
              if (name.text.trim().isEmpty) return toast(ctx, 'Give the course a name.');
              final body = {
                'name': name.text.trim(),
                'code': code.text.trim(),
                'credits': double.tryParse(credits.text.trim()) ?? 0,
                'termName': term.text.trim(),
                'termOrder': termOrderFor(term.text.trim()),
                'teacher': teacher.text.trim(),
                'room': room.text.trim(),
                'color': color,
                'attended': int.tryParse(attended.text.trim()) ?? 0,
                'held': int.tryParse(held.text.trim()) ?? 0,
                'remaining': remaining.text.trim().isEmpty ? -1 : int.tryParse(remaining.text.trim()) ?? -1,
                'finalGrade': finalGrade.text.trim(),
                'notes': notes.text.trim(),
              };
              final ok = await guard(
                ctx,
                () => ref.act(
                  (api) => existing == null ? api.post('/personal/courses', body) : api.put('/personal/courses/${existing.s('id')}', body),
                  refresh: [_overview, timetableToday()],
                ),
              );
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ]);
      }));
}

Future<void> showAssessmentSheet(BuildContext context, WidgetRef ref, String courseId, {Json? existing}) async {
  final e = existing ?? const <String, dynamic>{};
  final name = TextEditingController(text: e.s('name'));
  final max = TextEditingController(text: existing == null ? '100' : fmtNum(e.d('maxMarks')));
  final weight = TextEditingController(text: existing == null ? '' : fmtNum(e.d('weight')));
  final score = TextEditingController(text: e['score'] == null ? '' : fmtNum(e.d('score')));
  DateTime? due = e.so('dueDate') == null ? null : parseDate(e.s('dueDate'));
  var type = e.s('type', 'other');
  var submitted = e.b('submitted');

  await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(existing == null ? 'Add a mark' : 'Edit ${e.s('name')}', style: ctx.text.titleLarge),
          const SizedBox(height: Space.md),
          Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
            for (final t in const ['exam', 'quiz', 'assignment', 'project', 'lab', 'other'])
              ChoiceChip(label: Text(t[0].toUpperCase() + t.substring(1)), selected: type == t, onSelected: (_) => setState(() => type = t)),
          ]),
          if (type == 'assignment' || type == 'project' || type == 'lab')
            Bleed(child: SwitchListTile(contentPadding: tileInset, title: const Text('Handed in'), value: submitted, onChanged: (v) => setState(() => submitted = v))),
          const SizedBox(height: Space.md),
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Name', hintText: 'Quiz 1, Midterm, Lab report'), textCapitalization: TextCapitalization.sentences),
          const SizedBox(height: Space.md),
          Row(children: [
            Expanded(child: TextField(controller: score, decoration: const InputDecoration(labelText: 'Your score', helperText: 'Leave empty until you get it'), keyboardType: const TextInputType.numberWithOptions(decimal: true))),
            const SizedBox(width: Space.md),
            Expanded(child: TextField(controller: max, decoration: const InputDecoration(labelText: 'Out of'), keyboardType: const TextInputType.numberWithOptions(decimal: true))),
          ]),
          const SizedBox(height: Space.md),
          TextField(controller: weight, decoration: const InputDecoration(labelText: 'Weight (%)', helperText: 'How much of the final grade it counts for'), keyboardType: const TextInputType.numberWithOptions(decimal: true)),
          const SizedBox(height: Space.sm),
          Bleed(child: ListTile(
            contentPadding: tileInset,
            leading: const Icon(Icons.event_outlined),
            title: Text(due == null ? 'No date' : Fmt.dayLong(due!)),
            subtitle: const Text('Date (optional)'),
            trailing: due == null ? null : IconButton(tooltip: 'Clear date', icon: const Icon(Icons.close), onPressed: () => setState(() => due = null)),
            onTap: () async {
              final now = DateTime.now();
              final d = await showDatePicker(context: ctx, initialDate: due ?? now, firstDate: DateTime(now.year - 6), lastDate: DateTime(now.year + 3));
              if (d != null) setState(() => due = d);
            },
          )),
          const SizedBox(height: Space.md),
          PrimaryButton(
            label: existing == null ? 'Add' : 'Save',
            onPressed: () async {
              if (name.text.trim().isEmpty) return toast(ctx, 'Give it a name.');
              final s = double.tryParse(score.text.trim());
              final body = {
                'name': name.text.trim(),
                'maxMarks': double.tryParse(max.text.trim()) ?? 100,
                'weight': double.tryParse(weight.text.trim()) ?? 0,
                'score': ?s,
                if (s == null && existing != null) 'clearScore': true,
                'dueDate': due == null ? '' : Fmt.isoDate(due!),
                'type': type,
                'submitted': submitted,
              };
              final ok = await guard(
                ctx,
                () => ref.act(
                  (api) => existing == null ? api.post('/personal/courses/$courseId/assessments', body) : api.put('/personal/assessments/${existing.s('id')}', body),
                  refresh: [_overview],
                ),
              );
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
          if (existing != null)
            TextButton(
              onPressed: () async {
                final ok = await guard(ctx, () => ref.act((api) => api.delete('/personal/assessments/${existing.s('id')}'), refresh: [_overview]));
                if (ok && ctx.mounted) Navigator.pop(ctx);
              },
              child: Text('Delete', style: TextStyle(color: ctx.tones.danger)),
            ),
        ]);
      }));
}

Future<void> showClassSheet(BuildContext context, WidgetRef ref, String courseId, Json course) async {
  var weekday = DateTime.now().weekday;
  var start = const TimeOfDay(hour: 9, minute: 0);
  var end = const TimeOfDay(hour: 10, minute: 0);
  final room = TextEditingController(text: course.s('room'));
  var kind = 'Lecture';
  String hhmm(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
        Future<void> pick(bool isStart) async {
          final t = await showTimePicker(context: ctx, initialTime: isStart ? start : end);
          if (t == null) return;
          setState(() {
            if (isStart) {
              final length = (end.hour * 60 + end.minute) - (start.hour * 60 + start.minute);
              start = t;
              final endMin = (t.hour * 60 + t.minute + (length > 0 ? length : 60)).clamp(0, 23 * 60 + 59);
              end = TimeOfDay(hour: endMin ~/ 60, minute: endMin % 60);
            } else {
              end = t;
            }
          });
        }

        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Weekly class time', style: ctx.text.titleLarge),
          const SizedBox(height: Space.md),
          Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
            for (var d = 1; d <= 7; d++)
              ChoiceChip(label: Text(Fmt.weekdayShort(d)), selected: weekday == d, onSelected: (_) => setState(() => weekday = d)),
          ]),
          const SizedBox(height: Space.md),
          Row(children: [
            Expanded(child: OutlinedButton.icon(onPressed: () => pick(true), icon: const Icon(Icons.schedule), label: Text('Starts ${start.format(ctx)}'))),
            const SizedBox(width: Space.sm),
            Expanded(child: OutlinedButton.icon(onPressed: () => pick(false), icon: const Icon(Icons.schedule), label: Text('Ends ${end.format(ctx)}'))),
          ]),
          const SizedBox(height: Space.md),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'Lecture', label: Text('Lecture')),
              ButtonSegment(value: 'Lab', label: Text('Lab')),
              ButtonSegment(value: 'Tutorial', label: Text('Tutorial')),
            ],
            selected: {kind},
            onSelectionChanged: (v) => setState(() => kind = v.first),
          ),
          const SizedBox(height: Space.md),
          TextField(controller: room, decoration: const InputDecoration(labelText: 'Room (optional)')),
          const SizedBox(height: Space.lg),
          PrimaryButton(
            label: 'Add class time',
            onPressed: () async {
              final ok = await guard(
                ctx,
                () => ref.act(
                  (api) => api.post('/personal/courses/$courseId/classes', {'weekday': weekday, 'start': hhmm(start), 'end': hhmm(end), 'room': room.text.trim(), 'kind': kind}),
                  refresh: [_overview, timetableToday()],
                ),
              );
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ]);
      }));
}

/// The grading scale is the person's own: letters, the minimum percentage for each, and grade points.
Future<void> showGradingSheet(BuildContext context, WidgetRef ref, Json settings) async {
  final rows = <(TextEditingController, TextEditingController, TextEditingController)>[
    for (final part in settings.s('gradeScale').split(','))
      if (part.split(':').length == 3)
        (TextEditingController(text: part.split(':')[0]), TextEditingController(text: part.split(':')[1]), TextEditingController(text: part.split(':')[2])),
  ];
  final max = TextEditingController(text: fmtNum(settings.d('maxGradePoints', 10)));
  var target = settings.d('attendanceTarget', 75);
  final tz = TextEditingController(text: settings.s('timezone'));

  await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Your rules', style: ctx.text.titleLarge),
          const SizedBox(height: Space.xs),
          Text('Set these to match your college, so grades and attendance line up with what you\'ll actually get.', style: ctx.text.bodySmall),
          const SizedBox(height: Space.lg),
          Text('Attendance target · ${target.round()}%', style: ctx.text.titleSmall),
          Slider(value: target, min: 50, max: 100, divisions: 50, label: '${target.round()}%', onChanged: (v) => setState(() => target = v)),
          const SizedBox(height: Space.sm),
          Row(children: [
            Expanded(child: Text('Grading scale', style: ctx.text.titleSmall)),
            SizedBox(
              width: 140,
              child: TextField(controller: max, decoration: const InputDecoration(labelText: 'Top grade points', isDense: true), keyboardType: const TextInputType.numberWithOptions(decimal: true)),
            ),
          ]),
          const SizedBox(height: Space.sm),
          for (var i = 0; i < rows.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.sm),
              child: Row(children: [
                Expanded(child: TextField(controller: rows[i].$1, decoration: const InputDecoration(labelText: 'Letter', isDense: true))),
                const SizedBox(width: Space.sm),
                Expanded(child: TextField(controller: rows[i].$2, decoration: const InputDecoration(labelText: 'From %', isDense: true), keyboardType: TextInputType.number)),
                const SizedBox(width: Space.sm),
                Expanded(child: TextField(controller: rows[i].$3, decoration: const InputDecoration(labelText: 'Points', isDense: true), keyboardType: const TextInputType.numberWithOptions(decimal: true))),
                IconButton(tooltip: 'Remove', icon: const Icon(Icons.remove_circle_outline), onPressed: rows.length <= 2 ? null : () => setState(() => rows.removeAt(i))),
              ]),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => rows.add((TextEditingController(), TextEditingController(), TextEditingController()))),
              icon: const Icon(Icons.add),
              label: const Text('Add a grade'),
            ),
          ),
          const SizedBox(height: Space.sm),
          TextField(controller: tz, decoration: const InputDecoration(labelText: 'Time zone', helperText: 'For your timetable, e.g. Europe/London, Asia/Kolkata')),
          const SizedBox(height: Space.lg),
          PrimaryButton(
            label: 'Save',
            onPressed: () async {
              final scale = [
                for (final r in rows)
                  if (r.$1.text.trim().isNotEmpty) '${r.$1.text.trim()}:${r.$2.text.trim()}:${r.$3.text.trim()}',
              ].join(',');
              final ok = await guard(
                ctx,
                () => ref.act(
                  (api) => api.put('/personal/settings', {
                    'gradeScale': scale,
                    'maxGradePoints': double.tryParse(max.text.trim()) ?? 10,
                    'attendanceTarget': target.roundToDouble(),
                    'timezone': tz.text.trim(),
                  }),
                  refresh: [_overview],
                ),
              );
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ]);
      }));
}

// =============================================================================================
// Tools
// =============================================================================================

class PersonalToolsScreen extends StatelessWidget {
  const PersonalToolsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    Widget tool(IconData icon, String title, String subtitle, Widget page) => Padding(
          padding: const EdgeInsets.only(bottom: Space.sm),
          child: AppCard(
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page)),
            child: Row(children: [
              IconTile(icon),
              const SizedBox(width: Space.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: context.text.titleSmall),
                  Text(subtitle, style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
                ]),
              ),
              const Icon(Icons.chevron_right),
            ]),
          ),
        );
    return TabPage(
      title: 'Tools',
      children: [
        const SizedBox(height: Space.sm),
        tool(Icons.sticky_note_2_outlined, 'Notes', 'Lecture notes and ideas, saved as you type.', const NotesScreen()),
        tool(Icons.folder_outlined, 'Files', 'A private locker for PDFs, slides and photos of the board.', const FilesScreen()),
        tool(Icons.timer_outlined, 'Focus timer', 'Pomodoro sessions, with your study time added up.', const FocusScreen()),
        tool(Icons.check_circle_outline, 'Habits', 'Small daily routines and your streaks.', const HabitsScreen()),
      ],
    );
  }
}
