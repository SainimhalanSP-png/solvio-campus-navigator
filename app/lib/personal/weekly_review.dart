import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../ui/components.dart';
import 'life.dart' show habitsLong;
import 'records.dart';
import 'reschedule.dart' show openReschedule;

/// Weekly review: a short, structured reflection at the end of each week. The numbers are worked out from
/// the week itself (focus time, tasks, plans kept, habits, mood); the person answers four questions, rates the
/// week and sets priorities for the next one, which can become tasks.

const sessionsLong = '/me/study-sessions?days=120';

DateTime mondayOf(DateTime d) {
  final day = DateUtils.dateOnly(d);
  return day.subtract(Duration(days: day.weekday - 1));
}

/// Pure (tested): the week's numbers.
Map<String, num> weekStats({
  required DateTime monday,
  required List<Json> sessions,
  required List<Json> tasks,
  required List<Json> habits,
  required List<Json> blocks,
  required List<Json> journal,
}) {
  final end = monday.add(const Duration(days: 7));
  bool inWeek(DateTime? t) => t != null && !t.isBefore(monday) && t.isBefore(end);
  bool inWeekIso(String iso) => inWeek(DateTime.tryParse(iso));
  int focus(DateTime from, DateTime to) => sessions.where((s) {
        final t = s.t('startedAt');
        return t != null && !t.isBefore(from) && t.isBefore(to);
      }).fold(0, (a, s) => a + s.i('minutes'));

  final done = tasks.where((t) => t.b('done') && inWeek(t.t('doneAt'))).length;
  final dueOpen = tasks.where((t) => !t.b('done') && inWeek(t.t('dueAt'))).length;
  final weekBlocks = blocks.where((b) => inWeekIso(b.data.s('date')) && b.data.s('kind') != 'break' && b.data.s('kind') != 'meal').toList();
  var hits = 0, target = 0;
  for (final h in habits) {
    target += h.i('targetPerWeek', 7).clamp(1, 7);
    hits += (h['days'] as List? ?? const []).where((d) => inWeekIso('$d')).length;
  }
  final moods = journal.where((j) => inWeekIso(j.data.s('date')) && j.data.i('mood') > 0).map((j) => j.data.i('mood')).toList();
  return {
    'focusMinutes': focus(monday, end),
    'focusPrevious': focus(monday.subtract(const Duration(days: 7)), monday),
    'tasksDone': done,
    'tasksMissed': dueOpen,
    'blocksPlanned': weekBlocks.length,
    'blocksDone': weekBlocks.where((b) => b.data.b('done')).length,
    'habitHits': hits,
    'habitTarget': target,
    'journalEntries': journal.where((j) => inWeekIso(j.data.s('date'))).length,
    if (moods.isNotEmpty) 'moodAverage': double.parse((moods.reduce((a, b) => a + b) / moods.length).toStringAsFixed(1)),
  };
}

const _questions = <(String, String, String)>[
  ('wins', 'What went well?', 'Things you finished, moments you are proud of'),
  ('slips', "What didn't go to plan, and why?", 'Be honest and kind: what got in the way'),
  ('learned', 'What did you learn?', 'About the subject, or about how you work'),
  ('change', 'What will you do differently next week?', 'One small change is enough'),
];

class WeeklyReviewScreen extends ConsumerStatefulWidget {
  const WeeklyReviewScreen({super.key});

  @override
  ConsumerState<WeeklyReviewScreen> createState() => _WeeklyReviewState();
}

class _WeeklyReviewState extends ConsumerState<WeeklyReviewScreen> {
  // Sunday and Monday review the week that's ending or just ended; mid-week, the current one.
  late DateTime _monday = mondayOf(DateTime.now().weekday == DateTime.monday ? DateTime.now().subtract(const Duration(days: 1)) : DateTime.now());
  final _answers = {for (final q in _questions) q.$1: TextEditingController()};
  final _priorities = List.generate(3, (_) => TextEditingController());
  int _rating = 0;
  String? _loadedFor;

  @override
  void dispose() {
    for (final c in [..._answers.values, ..._priorities]) {
      c.dispose();
    }
    super.dispose();
  }

  Json? _existing(List<Json> reviews) => reviews.where((r) => r.data.s('week') == Fmt.isoDate(_monday)).firstOrNull;

  void _load(Json? r) {
    final key = '${Fmt.isoDate(_monday)}:${r?.s('id')}';
    if (_loadedFor == key) return;
    _loadedFor = key;
    final a = r?.data.m('answers') ?? const <String, dynamic>{};
    for (final e in _answers.entries) {
      e.value.text = a.s(e.key);
    }
    final p = (a['priorities'] as List?)?.map((e) => '$e').toList() ?? const [];
    for (var i = 0; i < 3; i++) {
      _priorities[i].text = i < p.length ? p[i] : '';
    }
    _rating = r?.data.i('rating') ?? 0;
  }

  Future<void> _save(Json? existing, Map<String, num> stats, {required bool makeTasks}) async {
    final priorities = _priorities.map((c) => c.text.trim()).where((t) => t.isNotEmpty).toList();
    final ok = await guard(context, () async {
      await saveRecord(ref, id: existing?.s('id'), kind: 'review', title: 'Week of ${DateFormat('d MMM yyyy').format(_monday)}', data: {
        'week': Fmt.isoDate(_monday),
        'answers': {for (final e in _answers.entries) e.key: e.value.text.trim(), 'priorities': priorities},
        'stats': stats,
        if (_rating > 0) 'rating': _rating,
      });
      if (makeTasks) {
        // Due on the Friday of the next week, evening.
        final due = _monday.add(const Duration(days: 11, hours: 18));
        for (final p in priorities) {
          await ref.act((api) => api.post('/me/tasks', {'title': p, 'priority': 'high', 'dueAt': due.toUtc().toIso8601String()}), refresh: ['/me/tasks']);
        }
      }
    });
    if (ok && mounted) toast(context, makeTasks && priorities.isNotEmpty ? 'Saved, and ${priorities.length} tasks added for next week' : 'Review saved');
  }

  @override
  Widget build(BuildContext context) {
    final reviews = watchRecords(ref, 'review').valueOrNull ?? const <Json>[];
    final existing = _existing(reviews);
    _load(existing);
    final stats = weekStats(
      monday: _monday,
      sessions: asJsonList(ref.watch(getJson(sessionsLong)).valueOrNull),
      tasks: asJsonList(ref.watch(getJson('/me/tasks')).valueOrNull),
      habits: asJsonList(ref.watch(getJson(habitsLong)).valueOrNull),
      blocks: watchRecords(ref, 'timeblock').valueOrNull ?? const <Json>[],
      journal: watchRecords(ref, 'journal').valueOrNull ?? const <Json>[],
    );
    final isCurrent = _monday == mondayOf(DateTime.now());
    final focusDiff = stats['focusMinutes']! - stats['focusPrevious']!;
    return Scaffold(
      appBar: AppBar(title: const Text('Weekly review')),
      body: ListView(padding: Space.page.copyWith(bottom: 96), children: [
        Readable(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              IconButton(tooltip: 'Previous week', icon: const Icon(Icons.chevron_left), onPressed: () => setState(() => _monday = _monday.subtract(const Duration(days: 7)))),
              Expanded(
                child: Text(
                  '${DateFormat('d MMM').format(_monday)} – ${DateFormat('d MMM').format(_monday.add(const Duration(days: 6)))}${isCurrent ? ' (this week)' : ''}',
                  textAlign: TextAlign.center,
                  style: context.text.titleMedium,
                ),
              ),
              IconButton(
                tooltip: 'Next week',
                icon: const Icon(Icons.chevron_right),
                onPressed: isCurrent ? null : () => setState(() => _monday = _monday.add(const Duration(days: 7))),
              ),
            ]),
            if (existing != null) Center(child: StatusBadge('Reviewed', tone: Tone.success)),
            const SectionHeader('Your week in numbers'),
            Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
              _Stat('Focus', Fmt.minutes(stats['focusMinutes']!.toInt()),
                  focusDiff == 0 ? 'same as last week' : '${focusDiff > 0 ? '+' : '−'}${Fmt.minutes(focusDiff.abs().toInt())} vs last week'),
              _Stat('Tasks done', '${stats['tasksDone']}', stats['tasksMissed']! > 0 ? '${stats['tasksMissed']} due and still open' : 'nothing overdue'),
              _Stat('Plans kept', '${stats['blocksDone']} of ${stats['blocksPlanned']}', 'time blocks'),
              _Stat('Habits', '${stats['habitHits']} of ${stats['habitTarget']}', 'check-ins'),
              if (stats['moodAverage'] != null) _Stat('Mood', '${stats['moodAverage']} / 5', '${stats['journalEntries']} journal entries'),
            ]),
            if (stats['tasksMissed']! > 0) ...[
              const SizedBox(height: Space.sm),
              OutlinedButton.icon(onPressed: () => openReschedule(context, ref), icon: const Icon(Icons.update), label: const Text('Find time for what slipped')),
            ],
            const SectionHeader('Reflect'),
            for (final q in _questions) ...[
              Text(q.$2, style: context.text.titleSmall),
              const SizedBox(height: Space.xs),
              TextField(controller: _answers[q.$1], minLines: 2, maxLines: 6, maxLength: 2000, decoration: InputDecoration(hintText: q.$3)),
              const SizedBox(height: Space.sm),
            ],
            Text('How was the week overall?', style: context.text.titleSmall),
            const SizedBox(height: Space.xs),
            Semantics(
              label: 'Week rating',
              value: _rating == 0 ? 'Not rated' : '$_rating out of 5',
              child: Row(children: [
                for (var i = 1; i <= 5; i++)
                  IconButton(
                    tooltip: '$i out of 5',
                    icon: Icon(i <= _rating ? Icons.star : Icons.star_border, color: i <= _rating ? context.colors.tertiary : null),
                    onPressed: () => setState(() => _rating = _rating == i ? 0 : i),
                  ),
              ]),
            ),
            const SectionHeader('Top priorities for next week'),
            for (var i = 0; i < 3; i++) ...[
              TextField(controller: _priorities[i], maxLength: 200, decoration: InputDecoration(labelText: 'Priority ${i + 1}', counterText: '')),
              const SizedBox(height: Space.sm),
            ],
            PrimaryButton(label: existing == null ? 'Save review' : 'Update review', icon: Icons.check, onPressed: () => _save(existing, stats, makeTasks: false)),
            const SizedBox(height: Space.sm),
            OutlinedButton.icon(
              onPressed: () => _save(existing, stats, makeTasks: true),
              icon: const Icon(Icons.add_task),
              label: const Text('Save and add priorities as tasks'),
            ),
            if (reviews.isNotEmpty) ...[
              const SectionHeader('Past reviews'),
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: Space.xs),
                child: Column(children: [
                  for (final r in [...reviews]..sort((a, b) => b.data.s('week').compareTo(a.data.s('week'))))
                    ListTile(
                      title: Text(r.s('title')),
                      subtitle: Text([
                        if (r.data.i('rating') > 0) '${r.data.i('rating')}/5',
                        Fmt.minutes(r.data.m('stats').i('focusMinutes')),
                        '${r.data.m('stats').i('tasksDone')} tasks done',
                      ].join(' · ')),
                      selected: r.data.s('week') == Fmt.isoDate(_monday),
                      onTap: () => setState(() => _monday = parseDate(r.data.s('week'))),
                    ),
                ]),
              ),
            ],
          ]),
        ),
      ]),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, this.caption);
  final String label, value, caption;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 160,
        child: AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: context.text.labelMedium),
            Text(value, style: context.text.titleLarge),
            Text(caption, style: context.text.bodySmall),
          ]),
        ),
      );
}
