import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../map/campus_state.dart';
import '../map/graph.dart';
import '../ui/components.dart';
import 'attendance_sheet.dart';

/// Teacher-only course workspace. The server checks the teacher teaches this course on every call.
class CourseManageScreen extends ConsumerWidget {
  const CourseManageScreen({super.key, required this.courseId});
  final String courseId;

  String get path => '/teacher/courses/$courseId';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(getJson(path));
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          title: Text(c.valueOrNull is Map ? '${(c.value as Map)['code']} · ${(c.value as Map)['name']}' : 'Course'),
          bottom: const TabBar(isScrollable: true, tabAlignment: TabAlignment.center, tabs: [
            Tab(text: 'Students'),
            Tab(text: 'Attendance'),
            Tab(text: 'Assessments'),
            Tab(text: 'Coursework'),
            Tab(text: 'Notices & changes'),
          ]),
        ),
        body: AsyncView(c, onRetry: () => ref.invalidate(getJson(path)), builder: (raw) {
          final d = (raw as Map).cast<String, dynamic>();
          return TabBarView(children: [
            _Students(d: d),
            _Attendance(d: d),
            _Assessments(d: d, path: path),
            _Coursework(d: d, path: path),
            _Notices(d: d, path: path),
          ]);
        }),
      ),
    );
  }
}

Widget _list(List<Widget> children, {Widget? header}) => ListView(padding: Space.page.copyWith(bottom: 96), children: [
      Readable(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [?header, ...children])),
    ]);

// ---- Students ----------------------------------------------------------------------------------

class _Students extends StatefulWidget {
  const _Students({required this.d});
  final Json d;

  @override
  State<_Students> createState() => _StudentsState();
}

class _StudentsState extends State<_Students> {
  bool _riskOnly = false;
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final s = widget.d.m('summary');
    final roster = widget.d.l('roster').where((r) => (!_riskOnly || r.b('atRisk')) && r.s('name').toLowerCase().contains(_q.toLowerCase())).toList();
    return _list(
      header: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: StatCard(label: 'Students', value: '${s.i('students')}', icon: Icons.groups_outlined)),
          const SizedBox(width: Space.md),
          Expanded(child: StatCard(label: 'Attendance', value: Fmt.pct(s.d('averageAttendance'), 0), icon: Icons.fact_check_outlined, tone: Tone.success)),
          const SizedBox(width: Space.md),
          Expanded(
            child: StatCard(
              label: 'Average',
              value: s.dn('averagePerformance') == null ? '—' : Fmt.pct(s.d('averagePerformance'), 0),
              icon: Icons.grade_outlined,
              tone: Tone.accent,
            ),
          ),
        ]),
        const SizedBox(height: Space.md),
        SearchField(hint: 'Find a student', onChanged: (v) => setState(() => _q = v)),
        const SizedBox(height: Space.sm),
        Align(
          alignment: Alignment.centerLeft,
          child: FilterChip(
            label: Text('Needs attention (${s.i('atRisk')})'),
            selected: _riskOnly,
            onSelected: (v) => setState(() => _riskOnly = v),
          ),
        ),
        const SizedBox(height: Space.sm),
      ]),
      [
        AppCard(
          padding: const EdgeInsets.symmetric(vertical: Space.xs),
          child: Column(children: [
            for (final r in roster)
              ListTile(
                leading: Avatar(name: r.s('name'), seed: r.so('id'), size: 36),
                title: Text(r.s('name')),
                subtitle: Text('${Fmt.masked(r.so('memberNumber'))} · attendance ${Fmt.pct(r.d('attendancePercent'), 0)}'
                    '${r.dn('currentPercent') != null ? ' · ${Fmt.pct(r.d('currentPercent'), 0)} so far' : ''}'),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (r.b('atRisk')) const Padding(padding: EdgeInsets.only(right: 6), child: StatusBadge('At risk', tone: Tone.warning, dense: true)),
                  if (r.so('projectedGrade') != null) Text(r.s('projectedGrade'), style: context.text.titleSmall),
                ]),
              ),
            if (roster.isEmpty) const EmptyState(icon: Icons.person_search, title: 'No one matches', compact: true),
          ]),
        ),
      ],
    );
  }
}

// ---- Attendance -----------------------------------------------------------------------------

class _Attendance extends ConsumerWidget {
  const _Attendance({required this.d});
  final Json d;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slots = d.l('slots');
    final today = DateUtils.dateOnly(DateTime.now());
    // The last two weeks of this course's meetings, newest first.
    final taken = {for (final t in d.l('attendanceTaken')) t.toString()};
    final cancelled = {
      for (final c in d.l('scheduleChanges'))
        if (c.s('type') == 'cancelled') '${c.s('slotId')}|${c.s('date')}'
    };
    final now = DateTime.now();
    final meetings = <(Json, DateTime)>[];
    for (var i = 0; i < 14; i++) {
      final day = today.subtract(Duration(days: i));
      for (final s in slots.where((s) => s.i('weekday') == day.weekday)) {
        if (cancelled.contains('${s.s('id')}|${Fmt.isoDate(day)}')) continue;
        final hm = s.s('start').split(':');
        final starts = DateTime(day.year, day.month, day.day, int.parse(hm[0]), int.parse(hm[1]));
        if (starts.isAfter(now)) continue; // hasn't happened yet
        meetings.add((s, day));
      }
    }
    final missing = meetings.where((m) => !taken.contains('${m.$1.s('id')}|${Fmt.isoDate(m.$2)}')).length;
    return _list(
      header: Padding(
        padding: const EdgeInsets.only(bottom: Space.md),
        child: Text('${missing == 0 ? 'Attendance is up to date.' : '$missing ${missing == 1 ? 'class needs' : 'classes need'} attendance.'} Pick a class to take or correct it. Students below ${d.d('attendanceTarget').round()}% are warned privately — nobody else sees it.',
            style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant)),
      ),
      [
        if (meetings.isEmpty) const EmptyState(icon: Icons.event_busy, title: 'No classes in the last two weeks', compact: true),
        AppCard(
          padding: const EdgeInsets.symmetric(vertical: Space.xs),
          child: Column(children: [
            for (final (s, day) in meetings)
              ListTile(
                leading: const Icon(Icons.fact_check_outlined),
                title: Text('${Fmt.day(day)} · ${Fmt.hm(s.s('start'))}–${Fmt.hm(s.s('end'))}'),
                subtitle: Text('${s.s('kind')} · ${s.s('room')}'),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  taken.contains('${s.s('id')}|${Fmt.isoDate(day)}')
                      ? const StatusBadge('Taken', tone: Tone.success, dense: true)
                      : const StatusBadge('Not taken', tone: Tone.warning, dense: true),
                  const Icon(Icons.chevron_right),
                ]),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => AttendanceSheet(courseId: d.s('id'), slotId: s.s('id'), date: Fmt.isoDate(day), title: '${d.s('code')} · ${Fmt.day(day)}'))),
              ),
          ]),
        ),
      ],
    );
  }
}

// ---- Assessments ---------------------------------------------------------------------------

class _Assessments extends ConsumerWidget {
  const _Assessments({required this.d, required this.path});
  final Json d;
  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = d.l('assessments');
    final weight = list.fold<double>(0, (a, b) => a + b.d('weight'));
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(heroTag: null, onPressed: () => _edit(context, ref), icon: const Icon(Icons.add), label: const Text('Assessment')),
      body: _list(
        header: Padding(
          padding: const EdgeInsets.only(bottom: Space.md),
          child: Row(children: [
            Expanded(child: Text('Weights add up to ${weight.round()}%', style: context.text.titleSmall)),
            if (weight.round() != 100) StatusBadge('Should be 100%', tone: Tone.warning, dense: true),
          ]),
        ),
        [
          for (final a in list)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.sm),
              child: AppCard(
                padding: const EdgeInsets.all(Space.md),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => MarksSheet(assessmentId: a.s('id'), courseId: d.s('id')))),
                child: Row(children: [
                  IconTile(a.s('kind') == 'external' ? Icons.edit_note : Icons.quiz_outlined),
                  const SizedBox(width: Space.md),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Flexible(child: Text(a.s('name'), style: context.text.titleSmall)),
                        if (!a.b('published')) const Padding(padding: EdgeInsets.only(left: 6), child: StatusBadge('Draft', dense: true)),
                      ]),
                      Text('${a.d('weight').round()}% · out of ${a.d('maxMarks').round()}${a.so('date') != null ? ' · ${Fmt.day(parseDate(a.s('date')))}' : ''}',
                          style: context.text.bodySmall),
                      Text('${a.i('graded')}/${d.m('summary').i('students')} graded${a.dn('average') != null ? ' · average ${a.d('average').toStringAsFixed(1)}' : ''}',
                          style: context.text.labelSmall),
                    ]),
                  ),
                  PopupMenuButton<String>(
                    onSelected: (v) async {
                      if (v == 'edit') _edit(context, ref, a);
                      if (v == 'delete' &&
                          await confirm(context, title: 'Delete ${a.s('name')}?', message: 'Its marks are deleted too.', action: 'Delete', destructive: true)) {
                        if (context.mounted) await guard(context, () => ref.act((api) => api.delete('/teacher/assessments/${a.s('id')}'), refresh: [path]));
                      }
                    },
                    itemBuilder: (_) => const [PopupMenuItem(value: 'edit', child: Text('Edit')), PopupMenuItem(value: 'delete', child: Text('Delete'))],
                  ),
                ]),
              ),
            ),
          if (list.isEmpty) const EmptyState(icon: Icons.quiz_outlined, title: 'No assessments yet', compact: true),
        ],
      ),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, [Json? a]) async {
    final name = TextEditingController(text: a?.s('name'));
    final max = TextEditingController(text: a == null ? '100' : a.d('maxMarks').round().toString());
    final weight = TextEditingController(text: a == null ? '' : a.d('weight').round().toString());
    var kind = a?.s('kind', 'internal') ?? 'internal';
    var published = a?.b('published', true) ?? true;
    DateTime? date = a?.so('date') == null ? null : parseDate(a!.s('date'));
    await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(a == null ? 'New assessment' : 'Edit assessment', style: ctx.text.titleLarge),
            const SizedBox(height: Space.md),
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. Quiz 3')),
            const SizedBox(height: Space.md),
            Row(children: [
              Expanded(child: TextField(controller: max, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Out of'))),
              const SizedBox(width: Space.md),
              Expanded(child: TextField(controller: weight, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Weight %'))),
            ]),
            const SizedBox(height: Space.md),
            SegmentedButton<String>(
              segments: const [ButtonSegment(value: 'internal', label: Text('Internal')), ButtonSegment(value: 'external', label: Text('Final exam'))],
              selected: {kind},
              onSelectionChanged: (v) => set(() => kind = v.first),
            ),
            const SizedBox(height: Space.sm),
            ActionChip(
              avatar: const Icon(Icons.event, size: 18),
              label: Text(date == null ? 'Set a date' : Fmt.day(date!)),
              onPressed: () async {
                final d = await showDatePicker(context: ctx, firstDate: DateTime(2020), lastDate: DateTime.now().add(const Duration(days: 365)), initialDate: date ?? DateTime.now());
                if (d != null) set(() => date = d);
              },
            ),
            Bleed(child: SwitchListTile(
              contentPadding: tileInset,
              title: const Text('Visible to students'),
              subtitle: const Text('Drafts stay hidden, and don\'t notify anyone.'),
              value: published,
              onChanged: (v) => set(() => published = v),
            )),
            const SizedBox(height: Space.md),
            PrimaryButton(
              label: 'Save',
              onPressed: () async {
                final body = {
                  'name': name.text.trim(),
                  'maxMarks': double.tryParse(max.text),
                  'weight': double.tryParse(weight.text),
                  'kind': kind,
                  'date': date == null ? null : Fmt.isoDate(date!),
                  'published': published,
                };
                final ok = await guard(ctx, () => ref.act(
                    (api) => a == null ? api.post('/teacher/courses/${d.s('id')}/assessments', body) : api.put('/teacher/assessments/${a.s('id')}', body),
                    refresh: [path]));
                if (ok && ctx.mounted) Navigator.pop(ctx);
              },
            ),
          ]);
        }));
  }
}

// ---- Coursework ------------------------------------------------------------------------------

class _Coursework extends ConsumerWidget {
  const _Coursework({required this.d, required this.path});
  final Json d;
  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = d.l('coursework');
    final students = d.m('summary').i('students');
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(heroTag: null, onPressed: () => _add(context, ref), icon: const Icon(Icons.add), label: const Text('Coursework')),
      body: _list([
        if (list.isEmpty) const EmptyState(icon: Icons.assignment_outlined, title: 'Nothing set yet', compact: true),
        for (final w in list)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.sm),
            child: AppCard(
              padding: const EdgeInsets.all(Space.md),
              child: Row(children: [
                IconTile(Icons.assignment_outlined, color: context.tones.accent),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(w.s('title'), style: context.text.titleSmall),
                    Text('${w.s('type')}${w.t('dueAt') != null ? ' · due ${Fmt.day(w.t('dueAt')!)} ${Fmt.time(w.t('dueAt')!)}' : ''}', style: context.text.bodySmall),
                    const SizedBox(height: Space.xs),
                    MeterBar(value: students == 0 ? 0 : w.i('doneCount') / students, height: 6),
                    Text('${w.i('doneCount')} of $students marked it done', style: context.text.labelSmall),
                  ]),
                ),
                IconButton(
                  tooltip: 'Delete',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    if (await confirm(context, title: 'Delete "${w.s('title')}"?', action: 'Delete', destructive: true) && context.mounted) {
                      await guard(context, () => ref.act((api) => api.delete('/teacher/coursework/${w.s('id')}'), refresh: [path, '/teacher/dashboard']));
                    }
                  },
                ),
              ]),
            ),
          ),
      ]),
    );
  }

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final title = TextEditingController();
    final details = TextEditingController();
    var type = 'assignment';
    DateTime? due;
    await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('New coursework', style: ctx.text.titleLarge),
            const SizedBox(height: Space.md),
            Wrap(spacing: Space.sm, children: [
              for (final t in const ['assignment', 'project', 'quiz', 'practical', 'exam'])
                ChoiceChip(label: Text(t), selected: type == t, onSelected: (_) => set(() => type = t)),
            ]),
            const SizedBox(height: Space.md),
            TextField(controller: title, decoration: const InputDecoration(labelText: 'Title')),
            const SizedBox(height: Space.md),
            TextField(controller: details, maxLines: 3, decoration: const InputDecoration(labelText: 'Details (optional)')),
            const SizedBox(height: Space.md),
            ActionChip(
              avatar: const Icon(Icons.event, size: 18),
              label: Text(due == null ? 'Due date' : '${Fmt.day(due!)} ${Fmt.time(due!)}'),
              onPressed: () async {
                final d = await showDatePicker(context: ctx, firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 365)));
                if (d == null || !ctx.mounted) return;
                final t = await showTimePicker(context: ctx, initialTime: const TimeOfDay(hour: 17, minute: 0));
                set(() => due = DateTime(d.year, d.month, d.day, t?.hour ?? 17, t?.minute ?? 0));
              },
            ),
            const SizedBox(height: Space.lg),
            PrimaryButton(
              label: 'Post to students',
              onPressed: () async {
                final ok = await guard(
                  ctx,
                  () => ref.act(
                    (api) => api.post('/teacher/courses/${d.s('id')}/coursework', {
                      'type': type,
                      'title': title.text.trim(),
                      'details': details.text.trim(),
                      'dueAt': due?.toUtc().toIso8601String(),
                    }),
                    refresh: [path, '/teacher/dashboard'],
                  ),
                  success: 'Posted. Students are notified.',
                );
                if (ok && ctx.mounted) Navigator.pop(ctx);
              },
            ),
          ]);
        }));
  }
}

// ---- Announcements & schedule changes ----------------------------------------------------------

class _Notices extends ConsumerWidget {
  const _Notices({required this.d, required this.path});
  final Json d;
  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _list([
      Row(children: [
        Expanded(child: PrimaryButton(label: 'Announce', icon: Icons.campaign_outlined, tonal: true, onPressed: () => _announce(context, ref))),
        const SizedBox(width: Space.md),
        Expanded(child: PrimaryButton(label: 'Change a class', icon: Icons.edit_calendar_outlined, tonal: true, onPressed: () => _change(context, ref))),
      ]),
      const SectionHeader('Schedule changes', subtitle: 'Students see these on their timetable and get a notification'),
      if (d.l('scheduleChanges').isEmpty) const EmptyState(icon: Icons.event_available, title: 'No changes', compact: true),
      for (final c in d.l('scheduleChanges'))
        Padding(
          padding: const EdgeInsets.only(bottom: Space.sm),
          child: AppCard(
            padding: const EdgeInsets.all(Space.md),
            child: Row(children: [
              IconTile(
                switch (c.s('type')) { 'cancelled' => Icons.event_busy, 'extra' => Icons.add_circle_outline, _ => Icons.swap_horiz },
                color: c.s('type') == 'cancelled' ? context.tones.danger : context.tones.warning,
              ),
              const SizedBox(width: Space.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                      '${switch (c.s('type')) { 'cancelled' => 'Cancelled', 'roomChange' => 'Room change', 'extra' => 'Extra class', _ => 'Rescheduled' }} · ${Fmt.day(parseDate(c.s('date')))}',
                      style: context.text.titleSmall),
                  if (c.so('newRoom') != null) Text(c.s('newRoom'), style: context.text.bodySmall),
                  if (c.so('note') != null) Text(c.s('note'), style: context.text.bodySmall),
                ]),
              ),
              IconButton(
                tooltip: 'Undo change',
                icon: const Icon(Icons.undo),
                onPressed: () => guard(context, () => ref.act((api) => api.delete('/teacher/schedule-changes/${c.s('id')}'), refresh: [path, '/teacher/dashboard'])),
              ),
            ]),
          ),
        ),
      const SectionHeader('Announcements'),
      if (d.l('announcements').isEmpty) const EmptyState(icon: Icons.campaign_outlined, title: 'Nothing announced yet', compact: true),
      for (final a in d.l('announcements'))
        Padding(
          padding: const EdgeInsets.only(bottom: Space.sm),
          child: AppCard(
            padding: const EdgeInsets.all(Space.md),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(a.s('title'), style: context.text.titleSmall),
                  const SizedBox(height: 4),
                  Text(a.s('body')),
                  Text(Fmt.relative((a.t('createdAt') ?? DateTime.now())), style: context.text.labelSmall),
                ]),
              ),
              IconButton(
                tooltip: 'Delete',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => guard(context, () => ref.act((api) => api.delete('/teacher/announcements/${a.s('id')}'), refresh: [path])),
              ),
            ]),
          ),
        ),
    ]);
  }

  Future<void> _announce(BuildContext context, WidgetRef ref) async {
    final title = TextEditingController();
    final body = TextEditingController();
    var pinned = false;
    await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Announce to ${d.s('code')}', style: ctx.text.titleLarge),
            const SizedBox(height: Space.md),
            TextField(controller: title, decoration: const InputDecoration(labelText: 'Title')),
            const SizedBox(height: Space.md),
            TextField(controller: body, maxLines: 5, decoration: const InputDecoration(labelText: 'Message')),
            Bleed(child: SwitchListTile(contentPadding: tileInset, title: const Text('Pin to the top'), value: pinned, onChanged: (v) => set(() => pinned = v))),
            PrimaryButton(
              label: 'Send to ${d.m('summary').i('students')} students',
              icon: Icons.send,
              onPressed: () async {
                final ok = await guard(ctx,
                    () => ref.act((api) => api.post('/teacher/courses/${d.s('id')}/announcements', {'title': title.text.trim(), 'body': body.text.trim(), 'pinned': pinned}),
                        refresh: [path]));
                if (ok && ctx.mounted) Navigator.pop(ctx);
              },
            ),
          ]);
        }));
  }

  Future<void> _change(BuildContext context, WidgetRef ref) async {
    final slots = d.l('slots');
    var type = 'roomChange';
    Json? slot = slots.isEmpty ? null : slots.first;
    DateTime? date;
    Poi? room;
    TimeOfDay? start, end;
    final note = TextEditingController();
    final graph = ref.read(campusProvider).valueOrNull;
    final rooms = graph == null
        ? const <Poi>[]
        : (graph.pois.where((p) => const [PoiCategory.classroom, PoiCategory.lab, PoiCategory.auditorium, PoiCategory.studySpace].contains(p.category)).toList()
          ..sort((a, b) => a.name.compareTo(b.name)));

    DateTime nextFor(Json s) {
      var day = DateUtils.dateOnly(DateTime.now());
      while (day.weekday != s.i('weekday')) {
        day = day.add(const Duration(days: 1));
      }
      return day;
    }

    await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
          final needsSlot = type != 'extra';
          final needsRoom = type == 'roomChange' || type == 'extra';
          final needsTime = type == 'extra' || type == 'rescheduled';
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Change a class', style: ctx.text.titleLarge),
            const SizedBox(height: Space.md),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'roomChange', label: Text('Room')),
                ButtonSegment(value: 'cancelled', label: Text('Cancel')),
                ButtonSegment(value: 'rescheduled', label: Text('Time')),
                ButtonSegment(value: 'extra', label: Text('Extra')),
              ],
              selected: {type},
              onSelectionChanged: (v) => set(() => type = v.first),
            ),
            const SizedBox(height: Space.md),
            if (needsSlot)
              DropdownButtonFormField<Json>(
                isExpanded: true,
                initialValue: slot,
                decoration: const InputDecoration(labelText: 'Which class'),
                items: [
                  for (final s in slots)
                    DropdownMenuItem(value: s, child: Text('${Fmt.weekdayShort(s.i('weekday'))} ${Fmt.hm(s.s('start'))} · ${s.s('kind')}')),
                ],
                onChanged: (v) => set(() {
                  slot = v;
                  date = null;
                }),
              ),
            const SizedBox(height: Space.sm),
            ActionChip(
              avatar: const Icon(Icons.event, size: 18),
              label: Text(date == null ? 'Pick the date' : Fmt.dayLong(date!)),
              onPressed: () async {
                final first = needsSlot && slot != null ? nextFor(slot!) : DateUtils.dateOnly(DateTime.now());
                final d = await showDatePicker(
                  context: ctx,
                  firstDate: DateUtils.dateOnly(DateTime.now()),
                  lastDate: DateTime.now().add(const Duration(days: 180)),
                  initialDate: first,
                  selectableDayPredicate: needsSlot && slot != null ? (d) => d.weekday == slot!.i('weekday') : null,
                );
                if (d != null) set(() => date = d);
              },
            ),
            if (needsRoom) ...[
              const SizedBox(height: Space.sm),
              DropdownButtonFormField<Poi>(
                initialValue: room,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Room'),
                items: [for (final r in rooms) DropdownMenuItem(value: r, child: Text('${r.name} · ${r.building}', overflow: TextOverflow.ellipsis))],
                onChanged: (v) => set(() => room = v),
              ),
            ],
            if (needsTime) ...[
              const SizedBox(height: Space.sm),
              Row(children: [
                ActionChip(
                  label: Text(start == null ? 'Start' : start!.format(ctx)),
                  onPressed: () async {
                    final t = await showTimePicker(context: ctx, initialTime: const TimeOfDay(hour: 9, minute: 0));
                    if (t != null) set(() => start = t);
                  },
                ),
                const SizedBox(width: Space.sm),
                ActionChip(
                  label: Text(end == null ? 'End' : end!.format(ctx)),
                  onPressed: () async {
                    final t = await showTimePicker(context: ctx, initialTime: TimeOfDay(hour: (start?.hour ?? 9) + 1, minute: start?.minute ?? 0));
                    if (t != null) set(() => end = t);
                  },
                ),
              ]),
            ],
            const SizedBox(height: Space.sm),
            TextField(controller: note, decoration: const InputDecoration(labelText: 'Note for students (optional)')),
            const SizedBox(height: Space.lg),
            PrimaryButton(
              label: 'Save and notify students',
              onPressed: () async {
                if (date == null) {
                  toast(ctx, 'Pick a date first.');
                  return;
                }
                String? hm(TimeOfDay? t) => t == null ? null : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
                final ok = await guard(
                  ctx,
                  () => ref.act(
                    (api) => api.post('/teacher/courses/${d.s('id')}/schedule-changes', {
                      'slotId': needsSlot ? slot?.s('id') : null,
                      'date': Fmt.isoDate(date!),
                      'type': type,
                      'newPoiId': room?.id,
                      'newStart': hm(start),
                      'newEnd': hm(end),
                      'note': note.text.trim().isEmpty ? null : note.text.trim(),
                    }),
                    refresh: [path, '/teacher/dashboard'],
                  ),
                );
                if (ok && ctx.mounted) Navigator.pop(ctx);
              },
            ),
          ]);
        }));
  }
}
