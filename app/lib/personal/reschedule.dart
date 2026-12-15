import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart' show apiProvider;
import '../core/theme.dart';
import '../ui/components.dart';
import 'life.dart' show prefsRecord;
import 'records.dart';

/// Smart rescheduling: finds work that slipped (time blocks that ended without being done, tasks past their
/// due time) and proposes the earliest free slot for each over the next week, around classes and the blocks
/// already planned, inside your day hours. Nothing moves until you accept.

class Move {
  Move({required this.kind, required this.id, required this.title, required this.was, required this.day, required this.start, required this.end, this.record});
  final String kind; // 'block' or 'task'
  final String id;
  final String title;
  final String was; // a readable description of the old time
  final DateTime day;
  final int start, end; // minutes from midnight
  final Json? record;
}

int _m(String hhmm) {
  final p = hhmm.split(':');
  return p.length < 2 ? 0 : (int.tryParse(p[0]) ?? 0) * 60 + (int.tryParse(p[1]) ?? 0);
}

String hhmmOf(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

/// Pure planner (tested): proposes a new slot for every missed block and overdue task.
/// [busy] maps yyyy-MM-dd to taken (start, end) minutes; it's not modified.
List<Move> proposeMoves({
  required DateTime now,
  required List<Json> blocks,
  required List<Json> tasks,
  required Map<String, List<(int, int)>> busy,
  int dayStart = 8 * 60,
  int dayEnd = 22 * 60,
  int taskMinutes = 45,
  int horizonDays = 7,
  int gap = 10,
}) {
  final today = DateUtils.dateOnly(now);
  final nowMin = now.hour * 60 + now.minute;
  final todayIso = Fmt.isoDate(today);
  final taken = {for (final e in busy.entries) e.key: [...e.value]};

  final missed = <({String kind, String id, String title, String was, int len, double urgency, Json record})>[];
  for (final b in blocks) {
    final d = b.data;
    if (d.b('done') || d.s('kind') == 'break' || d.s('kind') == 'meal') continue;
    final date = d.s('date');
    final end = _m(d.s('end'));
    final past = date.compareTo(todayIso) < 0 || (date == todayIso && end <= nowMin);
    if (!past) continue;
    final days = today.difference(parseDate(date)).inDays;
    if (days > 14) continue; // older than two weeks: probably no longer relevant
    final len = (end - _m(d.s('start'))).clamp(15, 240);
    missed.add((kind: 'block', id: b.s('id'), title: b.s('title'), was: '${days == 0 ? 'Today' : DateFormat('EEE d MMM').format(parseDate(date))}, ${Fmt.hm(d.s('start'))}',
        len: len, urgency: 10.0 - days, record: b));
  }
  for (final t in tasks) {
    if (t.b('done')) continue;
    final due = t.t('dueAt');
    if (due == null || !due.isBefore(now)) continue;
    final days = today.difference(DateUtils.dateOnly(due)).inDays;
    missed.add((kind: 'task', id: t.s('id'), title: t.s('title'), was: 'Due ${Fmt.relative(due)}', len: taskMinutes,
        urgency: 12.0 - days + (t.s('priority') == 'high' ? 4 : 0), record: t));
  }
  missed.sort((a, b) => b.urgency.compareTo(a.urgency));

  final out = <Move>[];
  for (final w in missed) {
    for (var i = 0; i < horizonDays; i++) {
      final day = today.add(Duration(days: i));
      final iso = Fmt.isoDate(day);
      final list = taken.putIfAbsent(iso, () => []);
      // Start no earlier than now (rounded up to the next quarter hour) on today.
      var t = i == 0 ? ((nowMin + gap + 14) ~/ 15) * 15 : dayStart;
      if (t < dayStart) t = dayStart;
      final sorted = [...list]..sort((a, b) => a.$1.compareTo(b.$1));
      for (final (s, e) in sorted) {
        if (t + w.len + gap <= s) break; // fits before this one
        if (e + gap > t) t = ((e + gap + 4) ~/ 5) * 5;
      }
      if (t + w.len <= dayEnd) {
        list.add((t, t + w.len));
        out.add(Move(kind: w.kind, id: w.id, title: w.title, was: w.was, day: day, start: t, end: t + w.len, record: w.record));
        break;
      }
    }
  }
  return out;
}

/// The busy times per day over the next week: classes and not-done blocks.
Future<Map<String, List<(int, int)>>> busyFor(ApiClient api, DateTime from, int days, List<Json> blocks) async {
  final to = from.add(Duration(days: days - 1));
  final classes = asJsonList(await api.get('/personal/timetable', {'from': Fmt.isoDate(from), 'to': Fmt.isoDate(to)}));
  final out = <String, List<(int, int)>>{};
  for (final c in classes) {
    out.putIfAbsent(c.s('date'), () => []).add((_m(c.s('start')), _m(c.s('end'))));
  }
  final fromIso = Fmt.isoDate(from), toIso = Fmt.isoDate(to);
  for (final b in blocks) {
    final d = b.data.s('date');
    if (d.compareTo(fromIso) < 0 || d.compareTo(toIso) > 0 || b.data.b('done')) continue;
    out.putIfAbsent(d, () => []).add((_m(b.data.s('start')), _m(b.data.s('end'))));
  }
  return out;
}

/// How many blocks and tasks slipped, for the banner. Cheap: no network.
int _missedCount(List<Json> blocks, List<Json> tasks, DateTime now) {
  final todayIso = Fmt.isoDate(now);
  final nowMin = now.hour * 60 + now.minute;
  var n = 0;
  for (final b in blocks) {
    final d = b.data;
    if (d.b('done') || d.s('kind') == 'break' || d.s('kind') == 'meal') continue;
    final date = d.s('date');
    if (now.difference(DateTime.tryParse(date) ?? now).inDays > 14) continue;
    if (date.compareTo(todayIso) < 0 || (date == todayIso && _m(d.s('end')) <= nowMin)) n++;
  }
  for (final t in tasks) {
    final due = t.t('dueAt');
    if (!t.b('done') && due != null && due.isBefore(now)) n++;
  }
  return n;
}

/// A banner that appears when something slipped; tapping it opens the proposal.
class RescheduleBanner extends ConsumerWidget {
  const RescheduleBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final blocks = watchRecords(ref, 'timeblock').valueOrNull ?? const <Json>[];
    final tasks = asJsonList(ref.watch(getJson('/me/tasks')).valueOrNull);
    final n = _missedCount(blocks, tasks, DateTime.now());
    if (n == 0) return const SizedBox.shrink();
    return AppCard(
      onTap: () => openReschedule(context, ref),
      child: Row(children: [
        IconTile(Icons.update, color: context.colors.tertiary),
        const SizedBox(width: Space.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$n thing${n == 1 ? '' : 's'} slipped', style: context.text.titleSmall),
            Text('See free times to catch up this week', style: context.text.bodySmall),
          ]),
        ),
        const Icon(Icons.chevron_right),
      ]),
    );
  }
}

Future<void> openReschedule(BuildContext context, WidgetRef ref) async {
  final api = ref.read(apiProvider);
  List<Move>? moves;
  final ok = await guard(context, () async {
    final blocks = asJsonList(await api.get(recordsPath('timeblock')));
    final tasks = asJsonList(await api.get('/me/tasks'));
    final prefs = prefsRecord(ref)?.data ?? const <String, dynamic>{};
    final now = DateTime.now();
    final busy = await busyFor(api, DateUtils.dateOnly(now), 7, blocks);
    moves = proposeMoves(now: now, blocks: blocks, tasks: tasks, busy: busy, dayStart: _m(prefs.s('dayStart', '08:00')), dayEnd: _m(prefs.s('dayEnd', '22:00')));
  });
  if (!ok || !context.mounted) return;
  await showAppSheet(context, scroll: false, builder: (_) => Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), child: _MovesSheet(moves: moves!)));
}

class _MovesSheet extends ConsumerStatefulWidget {
  const _MovesSheet({required this.moves});
  final List<Move> moves;

  @override
  ConsumerState<_MovesSheet> createState() => _MovesSheetState();
}

class _MovesSheetState extends ConsumerState<_MovesSheet> {
  late final Set<int> _picked = {for (var i = 0; i < widget.moves.length; i++) i};

  @override
  Widget build(BuildContext context) {
    final moves = widget.moves;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Text('Catch up', style: context.text.titleLarge),
      const SizedBox(height: Space.xs),
      Text(
        moves.isEmpty
            ? 'Nothing slipped, or there is no free time in the next week inside your day hours.'
            : 'The earliest free time for each, around your classes and plans. Untick anything you want to leave.',
        style: context.text.bodySmall,
      ),
      const SizedBox(height: Space.sm),
      Flexible(
        child: ListView(shrinkWrap: true, children: [
          for (final (i, m) in moves.indexed)
            CheckboxListTile(
              value: _picked.contains(i),
              onChanged: (v) => setState(() => v == true ? _picked.add(i) : _picked.remove(i)),
              secondary: Icon(m.kind == 'task' ? Icons.task_alt : Icons.view_timeline_outlined),
              title: Text(m.title),
              subtitle: Text('${m.was}  →  ${DateUtils.isSameDay(m.day, DateTime.now()) ? 'Today' : DateFormat('EEE d MMM').format(m.day)}, '
                  '${Fmt.hm(hhmmOf(m.start))} – ${Fmt.hm(hhmmOf(m.end))}'),
            ),
        ]),
      ),
      const SizedBox(height: Space.sm),
      if (moves.isNotEmpty)
        PrimaryButton(
          label: 'Move ${_picked.length} item${_picked.length == 1 ? '' : 's'}',
          icon: Icons.event_available,
          onPressed: _picked.isEmpty ? null : () async {
            final ok = await guard(context, () async {
              for (final i in _picked) {
                final m = moves[i];
                final date = Fmt.isoDate(m.day);
                if (m.kind == 'block') {
                  await saveRecord(ref, id: m.id, kind: 'timeblock', data: {...m.record!.data, 'date': date, 'start': hhmmOf(m.start), 'end': hhmmOf(m.end), 'done': false});
                } else {
                  final due = DateTime(m.day.year, m.day.month, m.day.day).add(Duration(minutes: m.end));
                  await ref.act((api) => api.put('/me/tasks/${m.id}', {'dueAt': due.toUtc().toIso8601String()}), refresh: ['/me/tasks']);
                  await saveRecord(ref, kind: 'timeblock', title: m.title, refId: m.id, data: {'date': date, 'start': hhmmOf(m.start), 'end': hhmmOf(m.end), 'kind': 'task'});
                }
              }
            });
            if (ok && context.mounted) {
              Navigator.pop(context);
              toast(context, 'Moved ${_picked.length} item${_picked.length == 1 ? '' : 's'}');
            }
          },
        ),
    ]);
  }
}
