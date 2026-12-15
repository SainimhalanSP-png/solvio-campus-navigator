import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart' show apiProvider;
import '../core/theme.dart';
import '../ui/components.dart';
import 'academic.dart' show masteryOf;
import 'flashcards.dart' show cardsDue;
import 'life.dart' show prefsRecord, savePref;
import 'personal_screens.dart' show courseLabel;
import 'records.dart';

/// Intelligent time blocking: looks at the free time in a day (around classes and blocks already
/// planned) and suggests when to do assignments, revise for exams, review flashcards and take breaks,
/// most urgent first. Accepted blocks are saved and shown on the day.

typedef Slot = ({int start, int end}); // minutes from midnight

class Suggestion {
  Suggestion(this.label, this.kind, this.minutes, this.priority, {this.ref});
  final String label;
  final String kind; // assignment, exam, task, cards, revise, study, break
  final int minutes;
  final double priority;
  final String? ref;
}

int _mins(String hhmm) {
  // Tolerant: a blank or odd time counts as midnight rather than breaking the day planner.
  final p = hhmm.split(':');
  return (int.tryParse(p[0]) ?? 0) * 60 + (p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0);
}

String _hhmm(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

IconData blockIcon(String kind) => switch (kind) {
      'assignment' => Icons.assignment_outlined,
      'exam' => Icons.edit_document,
      'task' => Icons.task_alt,
      'cards' => Icons.style_outlined,
      'revise' => Icons.event_repeat,
      'study' => Icons.menu_book_outlined,
      'break' => Icons.free_breakfast_outlined,
      'meal' => Icons.restaurant_outlined,
      'class' => Icons.school_outlined,
      _ => Icons.circle_outlined,
    };

/// What needs doing, scored by urgency.
List<Suggestion> workToDo({required DateTime day, required Json? overview, required List<Json> tasks, required List<Json> cards, required List<Json> units}) {
  final out = <Suggestion>[];
  int daysTo(DateTime d) => DateUtils.dateOnly(d).difference(DateUtils.dateOnly(day)).inDays;
  for (final t in tasks) {
    if (t.b('done')) continue;
    final due = t.t('dueAt')?.toLocal();
    if (due == null) continue;
    final n = daysTo(due);
    if (n > 3) continue;
    out.add(Suggestion(t.s('title'), 'task', 45, 10 - n * 2 + (t.s('priority') == 'high' ? 3 : 0), ref: t.s('id')));
  }
  if (overview != null) {
    final terms = overview.l('terms');
    final courses = terms.isEmpty ? const <Json>[] : terms.last.l('courses');
    for (final c in courses) {
      for (final a in c.l('assessments')) {
        if (a['score'] != null || a.b('submitted') || a.so('dueDate') == null) continue;
        final n = daysTo(parseDate(a.s('dueDate')));
        if (n < 0) continue;
        final exam = a.s('type') == 'exam' || a.s('type') == 'quiz';
        if (exam && n <= 14) {
          out.add(Suggestion('Revise for ${courseLabel(c)} ${a.s('name')}', 'exam', n <= 3 ? 90 : 60, 9 - n * 0.5 + a.d('weight') / 20, ref: a.s('id')));
        } else if (!exam && n <= 7) {
          out.add(Suggestion('Work on ${courseLabel(c)} ${a.s('name')}', 'assignment', 60, 9 - n + a.d('weight') / 25, ref: a.s('id')));
        }
      }
    }
    // Weakest subjects get a general study block.
    final ranked = [...courses.where((c) => c.so('finalGrade') == null)]
      ..sort((a, b) => masteryOf(units.where((u) => u.s('refId') == a.s('id')).toList()).compareTo(masteryOf(units.where((u) => u.s('refId') == b.s('id')).toList())));
    for (final (i, c) in ranked.take(2).indexed) {
      out.add(Suggestion('Study ${courseLabel(c)}', 'study', 50, 2.5 - i * 0.5, ref: c.s('id')));
    }
  }
  final due = cardsDue(cards).length;
  if (due > 0) out.add(Suggestion('Review $due flashcard${due == 1 ? '' : 's'}', 'cards', math.min(45, 10 + due ~/ 3), 5));
  final today = Fmt.isoDate(day);
  final topics = [for (final u in units) for (final t in u.data.l('topics')) if (t.so('nextReview') != null && t.s('nextReview').compareTo(today) <= 0) t].length;
  if (topics > 0) out.add(Suggestion('Revise $topics topic${topics == 1 ? '' : 's'}', 'revise', math.min(60, 15 * topics), 4.5));
  out.sort((a, b) => b.priority.compareTo(a.priority));
  return out;
}

/// Places work into the free gaps, with short breaks between blocks and a longer one every third.
List<({int start, int end, String label, String kind, String? ref})> plan({
  required List<Suggestion> work,
  required List<Slot> busy,
  required int dayStart,
  required int dayEnd,
  required int focus,
  required int shortBreak,
}) {
  final taken = [...busy]..sort((a, b) => a.start.compareTo(b.start));
  final out = <({int start, int end, String label, String kind, String? ref})>[];
  var t = dayStart;
  var streak = 0;
  final queue = [...work];
  bool clashes(int s, int e) => taken.any((b) => s < b.end && e > b.start);
  while (queue.isNotEmpty && t < dayEnd) {
    final w = queue.first;
    // A short remainder (under 15 min) stays with its block rather than being split off.
    final len = w.minutes - focus < 15 ? w.minutes : focus;
    if (t + len > dayEnd) break;
    if (clashes(t, t + len)) {
      // Jump past the busy block we hit.
      final hit = taken.where((b) => t < b.end && t + len > b.start).map((b) => b.end).reduce(math.max);
      t = hit;
      continue;
    }
    out.add((start: t, end: t + len, label: w.label, kind: w.kind, ref: w.ref));
    taken.add((start: t, end: t + len));
    t += len;
    streak++;
    final left = w.minutes - len;
    queue.removeAt(0);
    if (left > 0) queue.insert(math.min(1, queue.length), Suggestion(w.label, w.kind, left, w.priority, ref: w.ref));
    final rest = streak % 3 == 0 ? shortBreak * 3 : shortBreak;
    if (queue.isNotEmpty && t + rest < dayEnd && !clashes(t, t + rest)) {
      out.add((start: t, end: t + rest, label: streak % 3 == 0 ? 'Longer break' : 'Break', kind: 'break', ref: null));
      taken.add((start: t, end: t + rest));
      t += rest;
    }
  }
  return out;
}

class TimeBlockScreen extends ConsumerStatefulWidget {
  const TimeBlockScreen({super.key});

  @override
  ConsumerState<TimeBlockScreen> createState() => _TimeBlockState();
}

class _TimeBlockState extends ConsumerState<TimeBlockScreen> {
  DateTime _day = DateUtils.dateOnly(DateTime.now());
  List<({int start, int end, String label, String kind, String? ref})>? _preview;

  String get _iso => Fmt.isoDate(_day);
  String get _classesPath => '/personal/timetable?from=$_iso&to=$_iso';

  @override
  Widget build(BuildContext context) {
    final blocks = (watchRecords(ref, 'timeblock').valueOrNull ?? const <Json>[]).where((b) => b.data.s('date') == _iso).toList()
      ..sort((a, b) => a.data.s('start').compareTo(b.data.s('start')));
    final classes = asJsonList(ref.watch(getJson(_classesPath)).valueOrNull);
    final prefs = prefsRecord(ref)?.data ?? const <String, dynamic>{};
    final dayStart = _mins(prefs.s('dayStart', '08:00'));
    final dayEnd = _mins(prefs.s('dayEnd', '22:00'));
    final focus = prefs.i('focusMinutes', 50);
    final isToday = DateUtils.isSameDay(_day, DateTime.now());
    final items = <({int start, int end, String label, String kind, Json? record})>[
      for (final c in classes) (start: _mins(c.s('start')), end: _mins(c.s('end')), label: c.s('subject'), kind: 'class', record: null),
      for (final b in blocks) (start: _mins(b.data.s('start')), end: _mins(b.data.s('end')), label: b.s('title'), kind: b.data.s('kind'), record: b),
    ]..sort((a, b) => a.start.compareTo(b.start));
    final busyMinutes = items.fold(0, (s, i) => s + (i.end - i.start));
    final free = math.max(0, dayEnd - dayStart - busyMinutes);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Time blocking'),
        actions: [IconButton(tooltip: 'Your day settings', icon: const Icon(Icons.tune), onPressed: () => _settings(context, prefs))],
      ),
      body: ListView(padding: Space.page.copyWith(bottom: 96), children: [
        Readable(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              IconButton(tooltip: 'Previous day', icon: const Icon(Icons.chevron_left), onPressed: () => setState(() {
                    _day = _day.subtract(const Duration(days: 1));
                    _preview = null;
                  })),
              Expanded(child: Text(isToday ? 'Today' : DateFormat('EEEE d MMM').format(_day), textAlign: TextAlign.center, style: context.text.titleMedium)),
              IconButton(tooltip: 'Next day', icon: const Icon(Icons.chevron_right), onPressed: () => setState(() {
                    _day = _day.add(const Duration(days: 1));
                    _preview = null;
                  })),
            ]),
            Text('${Fmt.hm(_hhmm(dayStart))} – ${Fmt.hm(_hhmm(dayEnd))} · about ${Fmt.minutes(free)} free', textAlign: TextAlign.center, style: context.text.bodySmall),
            const SizedBox(height: Space.md),
            if (_preview == null)
              PrimaryButton(
                label: 'Suggest a plan for ${isToday ? 'today' : 'this day'}',
                icon: Icons.auto_awesome,
                onPressed: () async => _suggest(items, dayStart, dayEnd, focus, prefs.i('breakMinutes', 10), isToday),
              )
            else
              _PreviewCard(
                preview: _preview!,
                onDiscard: () => setState(() => _preview = null),
                onAccept: () async {
                  final p = _preview!;
                  final ok = await guard(context, () async {
                    for (final b in p) {
                      await saveRecord(ref, kind: 'timeblock', title: b.label, refId: b.ref, data: {'date': _iso, 'start': _hhmm(b.start), 'end': _hhmm(b.end), 'kind': b.kind});
                    }
                  });
                  if (!ok || !context.mounted) return;
                  setState(() => _preview = null);
                  toast(context, 'Added ${p.length} blocks to your day');
                },
              ),
            const SizedBox(height: Space.sm),
            OutlinedButton.icon(onPressed: () => _addBlock(context, null), icon: const Icon(Icons.add), label: const Text('Add a block yourself')),
            const SectionHeader('The day'),
            if (items.isEmpty)
              const EmptyState(icon: Icons.view_timeline_outlined, title: 'Nothing planned', message: 'Ask for a suggested plan, or add blocks yourself. Classes show up here on their own.', compact: true)
            else
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: Space.sm, horizontal: Space.md),
                child: Column(children: [
                  for (final (i, it) in items.indexed)
                    TimelineTile(
                      time: Fmt.hm(_hhmm(it.start)),
                      endTime: Fmt.hm(_hhmm(it.end)),
                      title: it.label,
                      subtitle: it.kind == 'class' ? 'Class' : (it.record?.data.b('done') == true ? 'Done' : null),
                      isFirst: i == 0,
                      isLast: i == items.length - 1,
                      dimmed: it.record?.data.b('done') == true,
                      tone: it.kind == 'break' || it.kind == 'meal' ? Tone.neutral : it.kind == 'class' ? Tone.info : Tone.primary,
                      trailing: it.record == null
                          ? null
                          : PopupMenuButton<String>(
                              tooltip: 'Options for ${it.label}',
                              onSelected: (v) async {
                                final r = it.record!;
                                switch (v) {
                                  case 'done':
                                    await guard(context, () => saveRecord(ref, id: r.s('id'), kind: 'timeblock', data: {...r.data, 'done': !r.data.b('done')}));
                                  case 'edit':
                                    await _addBlock(context, r);
                                  case 'delete':
                                    await guard(context, () => deleteRecord(ref, r));
                                }
                              },
                              itemBuilder: (_) => [
                                PopupMenuItem(value: 'done', child: Text(it.record!.data.b('done') ? 'Not done' : 'Mark done')),
                                const PopupMenuItem(value: 'edit', child: Text('Edit')),
                                const PopupMenuItem(value: 'delete', child: Text('Remove')),
                              ],
                            ),
                    ),
                ]),
              ),
            if (blocks.isNotEmpty)
              TextButton.icon(
                onPressed: () async {
                  if (!await confirm(context, title: 'Clear planned blocks?', message: 'Removes the ${blocks.length} blocks on this day. Classes stay.', action: 'Clear', destructive: true)) return;
                  if (!context.mounted) return;
                  await guard(context, () async {
                    for (final b in blocks) {
                      await deleteRecord(ref, b);
                    }
                  });
                },
                icon: const Icon(Icons.clear_all),
                label: const Text('Clear this day'),
              ),
          ]),
        ),
      ]),
    );
  }

  Future<void> _suggest(List<({int start, int end, String label, String kind, Json? record})> items, int dayStart, int dayEnd, int focus, int brk, bool isToday) async {
    final api = ref.read(apiProvider);
    try {
      final results = await Future.wait([
        ref.read(getJson(overviewPath).future),
        api.get('/me/tasks'),
        ref.read(getJson(recordsPath('card')).future),
        ref.read(getJson(recordsPath('unit')).future),
      ]);
      final work = workToDo(
        day: _day,
        overview: (results[0] as Map?)?.cast<String, dynamic>(),
        tasks: asJsonList(results[1]),
        cards: asJsonList(results[2]),
        units: asJsonList(results[3]),
      );
      if (!mounted) return;
      if (work.isEmpty) {
        toast(context, 'Nothing urgent to plan. Add tasks, deadlines or flashcards and try again.');
        return;
      }
      final now = DateTime.now();
      var start = dayStart;
      if (isToday) {
        final m = now.hour * 60 + now.minute;
        start = math.max(dayStart, ((m + 14) ~/ 15) * 15);
      }
      final busy = <Slot>[
        for (final i in items) (start: i.start, end: i.end),
        (start: 12 * 60 + 30, end: 13 * 60 + 30), // lunch
        (start: 19 * 60 + 30, end: 20 * 60 + 30), // dinner
      ];
      final p = plan(work: work, busy: busy, dayStart: start, dayEnd: dayEnd, focus: focus, shortBreak: brk);
      setState(() => _preview = p.isEmpty ? null : p);
      if (p.isEmpty) toast(context, 'No free time left in this day.');
    } catch (e) {
      if (mounted) toast(context, 'Could not build a plan: $e');
    }
  }

  Future<void> _addBlock(BuildContext context, Json? existing) async {
    final label = TextEditingController(text: existing?.s('title'));
    var start = TimeOfDay(hour: _mins(existing?.data.s('start', '16:00') ?? '16:00') ~/ 60, minute: _mins(existing?.data.s('start', '16:00') ?? '16:00') % 60);
    var end = TimeOfDay(hour: _mins(existing?.data.s('end', '17:00') ?? '17:00') ~/ 60, minute: _mins(existing?.data.s('end', '17:00') ?? '17:00') % 60);
    var kind = existing?.data.s('kind', 'study') ?? 'study';
    await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
          String f(TimeOfDay t) => t.format(ctx);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(existing == null ? 'New block' : 'Edit block', style: ctx.text.titleLarge),
            const SizedBox(height: Space.md),
            TextField(controller: label, decoration: const InputDecoration(labelText: 'What', hintText: 'e.g. Lab report draft')),
            const SizedBox(height: Space.md),
            Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
              for (final k in const ['study', 'assignment', 'exam', 'task', 'break', 'meal'])
                ChoiceChip(avatar: Icon(blockIcon(k), size: 18), label: Text(k[0].toUpperCase() + k.substring(1)), selected: kind == k, onSelected: (_) => setState(() => kind = k)),
            ]),
            const SizedBox(height: Space.md),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: () async {
                final t = await showTimePicker(context: ctx, initialTime: start);
                if (t != null) setState(() => start = t);
              }, child: Text('From ${f(start)}'))),
              const SizedBox(width: Space.sm),
              Expanded(child: OutlinedButton(onPressed: () async {
                final t = await showTimePicker(context: ctx, initialTime: end);
                if (t != null) setState(() => end = t);
              }, child: Text('To ${f(end)}'))),
            ]),
            const SizedBox(height: Space.md),
            PrimaryButton(
              label: 'Save',
              onPressed: () async {
                if (label.text.trim().isEmpty) return toast(ctx, 'Say what the block is for.');
                final s = start.hour * 60 + start.minute, e = end.hour * 60 + end.minute;
                if (e <= s) return toast(ctx, 'The end must be after the start.');
                final ok = await guard(ctx, () => saveRecord(ref, id: existing?.s('id'), kind: 'timeblock', title: label.text.trim(), data: {...?existing?.data, 'date': _iso, 'start': _hhmm(s), 'end': _hhmm(e), 'kind': kind}));
                if (ok && ctx.mounted) Navigator.pop(ctx);
              },
            ),
          ]);
        }));
  }

  Future<void> _settings(BuildContext context, Json prefs) async {
    var start = prefs.s('dayStart', '08:00');
    var end = prefs.s('dayEnd', '22:00');
    var focus = prefs.i('focusMinutes', 50);
    var brk = prefs.i('breakMinutes', 10);
    await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
          Future<String?> pick(String now) async {
            final t = await showTimePicker(context: ctx, initialTime: TimeOfDay(hour: _mins(now) ~/ 60, minute: _mins(now) % 60));
            return t == null ? null : _hhmm(t.hour * 60 + t.minute);
          }

          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Your day', style: ctx.text.titleLarge),
            const SizedBox(height: Space.md),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: () async {
                    final v = await pick(start);
                    if (v != null) setState(() => start = v);
                  }, child: Text('Start ${Fmt.hm(start)}'))),
              const SizedBox(width: Space.sm),
              Expanded(child: OutlinedButton(onPressed: () async {
                    final v = await pick(end);
                    if (v != null) setState(() => end = v);
                  }, child: Text('End ${Fmt.hm(end)}'))),
            ]),
            const SizedBox(height: Space.md),
            Text('Focus blocks of $focus minutes', style: ctx.text.titleSmall),
            Slider(value: focus.toDouble(), min: 20, max: 120, divisions: 20, label: '$focus min', onChanged: (v) => setState(() => focus = v.round())),
            Text('Breaks of $brk minutes (longer every third block)', style: ctx.text.titleSmall),
            Slider(value: brk.toDouble(), min: 5, max: 30, divisions: 5, label: '$brk min', onChanged: (v) => setState(() => brk = v.round())),
            const SizedBox(height: Space.md),
            PrimaryButton(
              label: 'Save',
              onPressed: () async {
                if (_mins(end) <= _mins(start)) return toast(ctx, 'The day must end after it starts.');
                final ok = await guard(ctx, () => savePref(ref, {'dayStart': start, 'dayEnd': end, 'focusMinutes': focus, 'breakMinutes': brk}));
                if (ok && ctx.mounted) Navigator.pop(ctx);
              },
            ),
          ]);
        }));
  }
}

class _PreviewCard extends StatelessWidget {
  const _PreviewCard({required this.preview, required this.onAccept, required this.onDiscard});
  final List<({int start, int end, String label, String kind, String? ref})> preview;
  final Future<void> Function() onAccept;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final work = preview.where((p) => p.kind != 'break').fold(0, (s, p) => s + p.end - p.start);
    return AppCard(
      border: context.colors.primary,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.auto_awesome, color: context.colors.primary),
          const SizedBox(width: Space.sm),
          Expanded(child: Text('Suggested: ${Fmt.minutes(work)} of work', style: context.text.titleSmall)),
        ]),
        Text('Most urgent first: deadlines, exams, then revision. Meals and breaks are left free.', style: context.text.bodySmall),
        const SizedBox(height: Space.sm),
        for (final p in preview)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              SizedBox(width: 104, child: Text('${Fmt.hm(_hhmm(p.start))}–${Fmt.hm(_hhmm(p.end))}', style: context.text.labelMedium)),
              Icon(blockIcon(p.kind), size: 18, color: p.kind == 'break' ? context.colors.onSurfaceVariant : context.colors.primary),
              const SizedBox(width: Space.sm),
              Expanded(child: Text(p.label, style: p.kind == 'break' ? context.text.bodySmall : context.text.bodyMedium)),
            ]),
          ),
        const SizedBox(height: Space.sm),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: onDiscard, child: const Text('Discard'))),
          const SizedBox(width: Space.sm),
          Expanded(child: PrimaryButton(label: 'Add to my day', onPressed: onAccept)),
        ]),
      ]),
    );
  }
}
