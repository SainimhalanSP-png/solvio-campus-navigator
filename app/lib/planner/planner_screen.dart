import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../home/home_widgets.dart';
import '../shell/app_shell.dart';
import '../shell/shell_state.dart';
import '../ui/components.dart';
import '../shell/shell_chrome.dart';

enum _View { day, week, month }

/// Calendar (day / week / month) plus tasks. Students also see coursework from their courses;
/// teachers see their teaching timetable. Each role reads only its own endpoints.
class PlannerScreen extends ConsumerStatefulWidget {
  const PlannerScreen({super.key});

  @override
  ConsumerState<PlannerScreen> createState() => _PlannerScreenState();
}

class _PlannerScreenState extends ConsumerState<PlannerScreen> {
  _View _view = _View.week;
  DateTime _anchor = DateUtils.dateOnly(DateTime.now());

  DateTime get _monday => _anchor.subtract(Duration(days: _anchor.weekday - 1));

  (DateTime, DateTime) get _range => switch (_view) {
        _View.day => (_anchor, _anchor),
        _View.week => (_monday, _monday.add(const Duration(days: 6))),
        _View.month => (
            DateTime(_anchor.year, _anchor.month, 1).subtract(Duration(days: DateTime(_anchor.year, _anchor.month, 1).weekday - 1)),
            DateTime(_anchor.year, _anchor.month + 1, 0).add(Duration(days: 7 - DateTime(_anchor.year, _anchor.month + 1, 0).weekday)),
          ),
      };

  void _shift(int dir) => setState(() {
        _anchor = switch (_view) {
          _View.day => _anchor.add(Duration(days: dir)),
          _View.week => _anchor.add(Duration(days: 7 * dir)),
          _View.month => DateTime(_anchor.year, _anchor.month + dir, 1),
        };
      });

  String get _title => switch (_view) {
        _View.day => Fmt.dayLong(_anchor),
        _View.week => 'Week of ${Fmt.day(_monday)}',
        _View.month => Fmt.month(_anchor),
      };

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    // Signing out: this screen is still fading away for a moment with no account.
    if (s == null) return const SizedBox.shrink();
    final (from, to) = _range;
    final q = 'from=${Fmt.isoDate(from)}&to=${Fmt.isoDate(to)}';
    final timetablePath = s.isPersonal ? '/personal/timetable?$q' : '/${s.isTeacher ? 'teacher' : 'student'}/timetable?$q';
    final calendarPath = '/me/calendar?$q';
    final classes = s.isAdmin ? const AsyncValue<dynamic>.data([]) : ref.watch(getJson(timetablePath));
    final calendar = ref.watch(getJson(calendarPath));

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          leading: shellLeading(context),
          title: const Text('Planner'),
          actions: [
            IconButton(
              tooltip: 'Calendar feed',
              icon: const Icon(Icons.ios_share),
              onPressed: () => _feed(context, s),
            ),
            const ShellActions(),
          ],
          bottom: const TabBar(tabs: [Tab(text: 'Calendar'), Tab(text: 'Tasks')]),
        ),
        floatingActionButton: FloatingActionButton.extended(heroTag: null, 
          onPressed: () => editTask(context, ref),
          icon: const Icon(Icons.add),
          label: const Text('Task'),
        ),
        body: TabBarView(children: [
          RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(getJson(timetablePath));
              ref.invalidate(getJson(calendarPath));
            },
            child: ListView(padding: Space.page.copyWith(bottom: 96), children: [
              Readable(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SegmentedButton<_View>(
                    segments: const [
                      ButtonSegment(value: _View.day, label: Text('Day')),
                      ButtonSegment(value: _View.week, label: Text('Week')),
                      ButtonSegment(value: _View.month, label: Text('Month')),
                    ],
                    selected: {_view},
                    onSelectionChanged: (v) => setState(() => _view = v.first),
                  ),
                  const SizedBox(height: Space.md),
                  Row(children: [
                    IconButton(tooltip: 'Previous', onPressed: () => _shift(-1), icon: const Icon(Icons.chevron_left)),
                    Expanded(child: Text(_title, textAlign: TextAlign.center, style: context.text.titleMedium)),
                    IconButton(tooltip: 'Next', onPressed: () => _shift(1), icon: const Icon(Icons.chevron_right)),
                  ]),
                  TextButton(onPressed: () => setState(() => _anchor = DateUtils.dateOnly(DateTime.now())), child: const Text('Today')),
                  const SizedBox(height: Space.sm),
                  if (classes.hasError || calendar.hasError)
                    ErrorState(error: (classes.error ?? calendar.error)!, compact: true, onRetry: () {
                      ref.invalidate(getJson(timetablePath));
                      ref.invalidate(getJson(calendarPath));
                    })
                  else if (!classes.hasValue || !calendar.hasValue)
                    const LoadingSkeleton(padding: EdgeInsets.zero)
                  else
                    _body(context, asJsonList(classes.value), asJsonList(calendar.value).where((e) => e.s('kind') != 'class').toList(), s),
                ]),
              ),
            ]),
          ),
          const TasksView(),
        ]),
      ),
    );
  }

  Widget _body(BuildContext context, List<Json> classes, List<Json> other, Session s) {
    List<Json> classesOn(DateTime d) => classes.where((c) => c.s('date') == Fmt.isoDate(d)).toList();
    List<Json> otherOn(DateTime d) => other.where((e) => e.s('start').startsWith(Fmt.isoDate(d))).toList();
    switch (_view) {
      case _View.day:
        return _day(context, _anchor, classesOn(_anchor), otherOn(_anchor), s);
      case _View.week:
        return Column(children: [
          for (var i = 0; i < 7; i++)
            Builder(builder: (context) {
              final d = _monday.add(Duration(days: i));
              final cl = classesOn(d), ot = otherOn(d);
              final isToday = DateUtils.isSameDay(d, DateTime.now());
              return Padding(
                padding: const EdgeInsets.only(bottom: Space.md),
                child: AppCard(
                  border: isToday ? context.colors.primary : null,
                  padding: const EdgeInsets.all(Space.md),
                  onTap: () => setState(() {
                    _anchor = d;
                    _view = _View.day;
                  }),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Text(Fmt.day(d), style: context.text.titleSmall?.copyWith(color: isToday ? context.colors.primary : null)),
                      const Spacer(),
                      if (cl.isEmpty && ot.isEmpty) Text('Free', style: context.text.labelMedium?.copyWith(color: context.colors.onSurfaceVariant)),
                    ]),
                    for (final c in cl) _classLine(context, c),
                    for (final e in ot) _otherLine(context, e),
                  ]),
                ),
              );
            }),
        ]);
      case _View.month:
        final (from, to) = _range;
        final days = to.difference(from).inDays + 1;
        return Column(children: [
          Row(children: [
            for (var i = 1; i <= 7; i++)
              Expanded(child: Center(child: Text(Fmt.weekdayShort(i), style: context.text.labelSmall))),
          ]),
          const SizedBox(height: Space.xs),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 7, childAspectRatio: 0.8),
            itemCount: days,
            itemBuilder: (_, i) {
              final d = from.add(Duration(days: i));
              final cl = classesOn(d);
              final ot = otherOn(d);
              final inMonth = d.month == _anchor.month;
              final isToday = DateUtils.isSameDay(d, DateTime.now());
              final changed = cl.any((c) => c.s('status') != 'scheduled');
              return InkWell(
                borderRadius: BorderRadius.circular(Radii.sm),
                onTap: () => setState(() {
                  _anchor = d;
                  _view = _View.day;
                }),
                child: Container(
                  margin: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: isToday ? context.colors.primary.withValues(alpha: 0.1) : null,
                    borderRadius: BorderRadius.circular(Radii.sm),
                  ),
                  child: Opacity(
                    opacity: inMonth ? 1 : 0.4,
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Text('${d.day}', style: context.text.labelLarge?.copyWith(fontWeight: isToday ? FontWeight.w800 : null)),
                      const SizedBox(height: 4),
                      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        if (cl.isNotEmpty) _dot(changed ? context.tones.warning : context.colors.primary),
                        if (ot.any((e) => e.s('kind') == 'coursework')) _dot(context.tones.accent),
                        if (ot.any((e) => e.s('kind') == 'task')) _dot(context.tones.info),
                        if (ot.any((e) => e.s('kind') == 'event')) _dot(context.tones.success),
                      ]),
                    ]),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: Space.md),
          Wrap(spacing: Space.lg, runSpacing: Space.sm, children: [
            _legend(context, context.colors.primary, 'Classes'),
            _legend(context, context.tones.warning, 'Changed'),
            _legend(context, context.tones.accent, 'Coursework'),
            _legend(context, context.tones.info, 'Tasks'),
            _legend(context, context.tones.success, 'Events'),
          ]),
        ]);
    }
  }

  Widget _dot(Color c) => Container(width: 6, height: 6, margin: const EdgeInsets.symmetric(horizontal: 1), decoration: BoxDecoration(color: c, shape: BoxShape.circle));
  Widget _legend(BuildContext context, Color c, String t) =>
      Row(mainAxisSize: MainAxisSize.min, children: [_dot(c), const SizedBox(width: 4), Text(t, style: context.text.labelSmall)]);

  Widget _day(BuildContext context, DateTime d, List<Json> classes, List<Json> other, Session s) {
    final active = classes.where((c) => c.s('status') != 'cancelled').toList()..sort((a, b) => a.s('start').compareTo(b.s('start')));
    final free = <Json>[];
    for (var i = 1; i < active.length; i++) {
      final gap = Fmt.at(active[i].s('date'), active[i].s('start')).difference(Fmt.at(active[i - 1].s('date'), active[i - 1].s('end'))).inMinutes;
      if (gap >= 20) free.add({'start': active[i - 1].s('end'), 'end': active[i].s('start'), 'minutes': gap});
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AppCard(
        padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.sm),
        child: DayTimeline(items: classes..sort((a, b) => a.s('start').compareTo(b.s('start'))), free: free, onTap: (c) => _classSheet(context, c, s)),
      ),
      if (other.isNotEmpty) ...[
        const SectionHeader('Also on this day'),
        AppCard(padding: const EdgeInsets.all(Space.md), child: Column(children: [for (final e in other) _otherLine(context, e)])),
      ],
    ]);
  }

  Widget _classLine(BuildContext context, Json c) {
    final (label, tone) = statusOf(c);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(children: [
        SizedBox(width: 92, child: Text('${Fmt.hm(c.s('start'))}–${Fmt.hm(c.s('end'))}', style: context.text.labelMedium)),
        Expanded(
          child: Text('${c.s('code')} · ${c.s('room')}',
              style: context.text.bodyMedium?.copyWith(decoration: c.s('status') == 'cancelled' ? TextDecoration.lineThrough : null),
              maxLines: 1,
              overflow: TextOverflow.ellipsis),
        ),
        if (label.isNotEmpty) StatusBadge(label, tone: tone, dense: true),
      ]),
    );
  }

  Widget _otherLine(BuildContext context, Json e) {
    final kind = e.s('kind');
    final icon = switch (kind) { 'coursework' => Icons.assignment_outlined, 'event' => Icons.event_outlined, _ => Icons.check_box_outline_blank };
    final color = switch (kind) { 'coursework' => context.tones.accent, 'event' => context.tones.success, _ => context.tones.info };
    final t = DateTime.tryParse(e.s('start'));
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(children: [
        SizedBox(width: 92, child: Text(t == null ? '' : (kind == 'event' ? Fmt.time(t) : 'due ${Fmt.time(t)}'), style: context.text.labelMedium)),
        Icon(e.b('done') ? Icons.check_circle : icon, size: 16, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(e.s('title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodyMedium?.copyWith(decoration: e.b('done') ? TextDecoration.lineThrough : null)),
        ),
      ]),
    );
  }

  void _classSheet(BuildContext context, Json c, Session s) {
    showAppSheet(context, builder: (ctx) {
      final (label, tone) = statusOf(c);
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('${c.s('code')} · ${c.s('subject')}', style: ctx.text.titleLarge)),
          if (label.isNotEmpty) StatusBadge(label, tone: tone),
        ]),
        const SizedBox(height: Space.sm),
        Text('${Fmt.dayLong(parseDate(c.s('date')))} · ${Fmt.hm(c.s('start'))}–${Fmt.hm(c.s('end'))} · ${c.s('kind')}'),
        const SizedBox(height: Space.xs),
        Text(c.s('room'), style: ctx.text.titleSmall),
        if (c.so('originalRoom') != null) Text('Was ${c.s('originalRoom')}', style: ctx.text.bodySmall),
        if (c.so('note') != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Text('“${c.s('note')}”')),
        if (!s.isTeacher && c.so('teacherName') != null) ...[
          const Divider(height: Space.xl),
          Text(c.s('teacherName'), style: ctx.text.titleSmall),
          if (c.so('teacherOffice') != null) Text('Office: ${c.s('teacherOffice')}', style: ctx.text.bodySmall),
        ],
        const SizedBox(height: Space.lg),
        if (c.so('poiId') != null && c.s('status') != 'cancelled')
          PrimaryButton(
            label: 'Directions',
            icon: Icons.directions_walk,
            onPressed: () async {
              Navigator.pop(ctx);
              showOnMap(ref, poiId: c.s('poiId'), navigate: true);
            },
          ),
      ]);
    });
  }

  void _feed(BuildContext context, Session s) {
    final path = s.user.so('calendarFeedPath');
    final url = path == null ? null : '${ref.read(serverUrlProvider)}$path';
    showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Subscribe in your calendar app', style: ctx.text.titleLarge),
          const SizedBox(height: Space.sm),
          const Text('Add this address as a subscribed calendar in Google Calendar, Apple Calendar or Outlook. '
              'Classes, room changes and due dates stay in sync. Keep it private — anyone with the link can read your schedule.'),
          const SizedBox(height: Space.md),
          SelectableText(url ?? 'Not available', style: ctx.text.bodySmall?.copyWith(fontFamily: 'monospace')),
        ]));
  }
}

// ---- Tasks ---------------------------------------------------------------------------------

/// Tasks swiped away and waiting for the server: hidden at once (a swiped row must leave the list immediately),
/// shown again if the delete fails.
final _swipedTasks = StateProvider<Set<String>>((_) => const {});

/// Deletes a swiped task, then offers Undo, which puts it back with the same details.
Future<void> _deleteWithUndo(BuildContext context, WidgetRef ref, Json t) async {
  final id = t.s('id');
  final hidden = ref.read(_swipedTasks.notifier);
  hidden.update((s) => {...s, id});
  final ok = await guard(context, () => ref.act((api) => api.delete('/me/tasks/$id'), refresh: ['/me/tasks']));
  // Deleted rows stay hidden (the id is gone for good); a failed delete brings the row back.
  if (!ok) hidden.update((s) => {...s}..remove(id));
  if (!ok || !context.mounted) return;
  toast(context, 'Task deleted', actionLabel: 'Undo', onAction: () {
    guard(context, () => ref.act(
          (api) => api.post('/me/tasks', {
            'title': t.s('title'),
            'notes': t.so('notes'),
            'dueAt': t.so('dueAt') ?? '',
            'priority': t.s('priority', 'medium'),
            'done': t.b('done'),
            'courseId': t.so('courseId') ?? '',
          }),
          refresh: ['/me/tasks'],
        ));
  });
}

class TasksView extends ConsumerWidget {
  const TasksView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    // Signing out: this screen is still fading away for a moment with no account.
    if (s == null) return const SizedBox.shrink();
    final tasks = ref.watch(getJson('/me/tasks'));
    final work = s.isStudent ? ref.watch(getJson('/student/coursework')) : const AsyncValue<dynamic>.data([]);
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(getJson('/me/tasks'));
        if (s.isStudent) ref.invalidate(getJson('/student/coursework'));
      },
      child: ListView(padding: Space.page.copyWith(bottom: 96), children: [
        Readable(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (s.isStudent) ...[
              const SectionHeader('From your courses', subtitle: 'Tick off what you\'ve handed in. Only you see this.'),
              AsyncView(work, compact: true, builder: (raw) {
                final list = asJsonList(raw);
                final open = list.where((w) => !w.b('done')).toList();
                final done = list.where((w) => w.b('done')).toList();
                if (list.isEmpty) return const EmptyState(icon: Icons.assignment_outlined, title: 'No coursework yet', compact: true);
                return AppCard(
                  padding: const EdgeInsets.symmetric(vertical: Space.xs),
                  child: Column(children: [
                    for (final w in [...open, ...done])
                      CheckboxListTile(
                        value: w.b('done'),
                        onChanged: (v) => guard(context,
                            () => ref.act((api) => api.put('/student/coursework/${w.s('id')}', {'done': v}), refresh: ['/student/coursework', '/student/dashboard'])),
                        title: Text(w.s('title'), style: TextStyle(decoration: w.b('done') ? TextDecoration.lineThrough : null)),
                        subtitle: Text([
                          '${w.s('code')} · ${w.s('type')}',
                          if (w.t('dueAt') != null) 'due ${Fmt.day(w.t('dueAt')!)} ${Fmt.time(w.t('dueAt')!)}',
                        ].join(' · ')),
                        secondary: w.t('dueAt') != null && !w.b('done') && w.t('dueAt')!.isBefore(DateTime.now())
                            ? const StatusBadge('Overdue', tone: Tone.danger, dense: true)
                            : null,
                      ),
                  ]),
                );
              }),
            ],
            const SectionHeader('Your tasks'),
            AsyncView(tasks, compact: true, builder: (raw) {
              final hidden = ref.watch(_swipedTasks);
              final list = asJsonList(raw).where((t) => !hidden.contains(t.s('id'))).toList();
              if (list.isEmpty) {
                return EmptyState(
                    icon: Icons.task_alt, title: 'No tasks', message: 'Add anything you need to remember.', actionLabel: 'Add a task', onAction: () => editTask(context, ref), compact: true);
              }
              final open = list.where((t) => !t.b('done')).toList();
              final done = list.where((t) => t.b('done')).toList();
              return AppCard(
                padding: const EdgeInsets.symmetric(vertical: Space.xs),
                child: Column(children: [
                  for (final t in [...open, ...done])
                    Dismissible(
                      key: ValueKey(t.s('id')),
                      direction: DismissDirection.endToStart,
                      background: Container(
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: Space.lg),
                        color: context.tones.danger.withValues(alpha: 0.15),
                        child: Icon(Icons.delete_outline, color: context.tones.danger),
                      ),
                      onDismissed: (_) => _deleteWithUndo(context, ref, t),
                      child: CheckboxListTile(
                        value: t.b('done'),
                        onChanged: (v) => guard(context, () => ref.act((api) => api.put('/me/tasks/${t.s('id')}', {'done': v}), refresh: ['/me/tasks'])),
                        title: Text(t.s('title'), style: TextStyle(decoration: t.b('done') ? TextDecoration.lineThrough : null)),
                        subtitle: t.t('dueAt') == null ? null : Text('Due ${Fmt.day(t.t('dueAt')!)} ${Fmt.time(t.t('dueAt')!)}'),
                        secondary: IconButton(
                          tooltip: 'Edit',
                          icon: Icon(Icons.flag_outlined,
                              color: switch (t.s('priority')) { 'high' => context.tones.danger, 'low' => context.tones.muted, _ => context.tones.warning }),
                          onPressed: () => editTask(context, ref, t),
                        ),
                      ),
                    ),
                ]),
              );
            }),
          ]),
        ),
      ]),
    );
  }
}

Future<void> editTask(BuildContext context, WidgetRef ref, [Json? existing]) async {
  final title = TextEditingController(text: existing?.s('title'));
  DateTime? due = existing?.t('dueAt');
  var priority = existing?.s('priority', 'medium') ?? 'medium';
  await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(existing == null ? 'New task' : 'Edit task', style: ctx.text.titleLarge),
          const SizedBox(height: Space.md),
          TextField(controller: title, autofocus: true, decoration: const InputDecoration(labelText: 'What needs doing?')),
          const SizedBox(height: Space.md),
          Wrap(spacing: Space.sm, children: [
            ActionChip(
              avatar: const Icon(Icons.event, size: 18),
              label: Text(due == null ? 'Add a due date' : '${Fmt.day(due!)} ${Fmt.time(due!)}'),
              onPressed: () async {
                final d = await showDatePicker(context: ctx, firstDate: DateTime.now().subtract(const Duration(days: 30)), lastDate: DateTime.now().add(const Duration(days: 365)), initialDate: due ?? DateTime.now());
                if (d == null || !ctx.mounted) return;
                final t = await showTimePicker(context: ctx, initialTime: TimeOfDay.fromDateTime(due ?? DateTime.now().add(const Duration(hours: 1))));
                set(() => due = DateTime(d.year, d.month, d.day, t?.hour ?? 17, t?.minute ?? 0));
              },
            ),
            if (due != null) ActionChip(label: const Text('No date'), onPressed: () => set(() => due = null)),
          ]),
          const SizedBox(height: Space.md),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'low', label: Text('Low')),
              ButtonSegment(value: 'medium', label: Text('Medium')),
              ButtonSegment(value: 'high', label: Text('High')),
            ],
            selected: {priority},
            onSelectionChanged: (v) => set(() => priority = v.first),
          ),
          const SizedBox(height: Space.lg),
          PrimaryButton(
            label: 'Save',
            onPressed: () async {
              if (title.text.trim().isEmpty) return;
              final body = {'title': title.text.trim(), 'dueAt': due?.toUtc().toIso8601String() ?? '', 'priority': priority};
              final ok = await guard(ctx, () => ref.act(
                  (api) => existing == null ? api.post('/me/tasks', body) : api.put('/me/tasks/${existing.s('id')}', body),
                  refresh: ['/me/tasks', '/student/dashboard']));
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
          if (existing != null)
            TextButton.icon(
              onPressed: () async {
                final ok = await guard(ctx, () => ref.act((api) => api.delete('/me/tasks/${existing.s('id')}'), refresh: ['/me/tasks']));
                if (ok && ctx.mounted) Navigator.pop(ctx);
              },
              icon: Icon(Icons.delete_outline, color: ctx.tones.danger),
              label: Text('Delete', style: TextStyle(color: ctx.tones.danger)),
            ),
        ]);
      }));
  title.dispose();
}
