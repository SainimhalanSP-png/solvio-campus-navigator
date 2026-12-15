import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../productivity/focus_screen.dart';
import '../ui/components.dart';
import 'life.dart' show habitsLong, moods;
import 'personal_screens.dart' show courseLabel, findCourse, pushPage;
import 'records.dart';

/// Productivity analytics: focus hours per day, weekly task completion, most productive hours, time
/// per subject, habit consistency and mood. Worked out on the phone from the person's own data.

const sessionsPath = '/me/study-sessions?days=90';
const _tasks = '/me/tasks';

class InsightsScreen extends ConsumerWidget {
  const InsightsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = ref.watch(getJson(sessionsPath));
    final tasks = asJsonList(ref.watch(getJson(_tasks)).valueOrNull);
    final habits = asJsonList(ref.watch(getJson(habitsLong)).valueOrNull);
    final journal = watchRecords(ref, 'journal').valueOrNull ?? const <Json>[];
    final overview = (ref.watch(getJson(overviewPath)).valueOrNull as Map?)?.cast<String, dynamic>();
    return Scaffold(
      appBar: AppBar(title: const Text('Insights')),
      body: AsyncView(sessions, onRetry: () => ref.invalidate(getJson(sessionsPath)), builder: (raw) {
        final list = asJsonList(raw);
        final today = DateUtils.dateOnly(DateTime.now());

        // Focus per day, last 14 days.
        final perDay = List<int>.filled(14, 0);
        final byHour = List<int>.filled(24, 0);
        final byWeekday = List<int>.filled(7, 0);
        final bySubject = <String, int>{};
        for (final s in list) {
          final t = s.t('startedAt')?.toLocal();
          if (t == null) continue;
          final ago = today.difference(DateUtils.dateOnly(t)).inDays;
          if (ago >= 0 && ago < 14) perDay[13 - ago] += s.i('minutes');
          byHour[t.hour] += s.i('minutes');
          byWeekday[t.weekday - 1] += s.i('minutes');
          final course = s.so('courseId') == null || overview == null ? null : findCourse(overview, s.s('courseId'));
          final name = course != null ? courseLabel(course) : (s.s('label').isNotEmpty ? s.s('label') : 'Other');
          bySubject.update(name, (v) => v + s.i('minutes'), ifAbsent: () => s.i('minutes'));
        }
        final total14 = perDay.fold(0, (a, b) => a + b);
        final peak = byHour.indexOf(byHour.reduce(math.max));
        final bestDay = byWeekday.indexOf(byWeekday.reduce(math.max));

        // Tasks completed per week over 8 weeks; rate = done / (done + still open that were due).
        final monday = today.subtract(Duration(days: today.weekday - 1));
        final weeks = <({DateTime start, int done, int due})>[];
        for (var w = 7; w >= 0; w--) {
          final start = monday.subtract(Duration(days: 7 * w));
          final end = start.add(const Duration(days: 7));
          bool inWeek(DateTime? d) => d != null && !d.isBefore(start) && d.isBefore(end);
          final done = tasks.where((t) => t.b('done') && inWeek(t.t('doneAt')?.toLocal())).length;
          final due = tasks.where((t) => inWeek(t.t('dueAt')?.toLocal())).length;
          weeks.add((start: start, done: done, due: math.max(due, done)));
        }
        final thisWeek = weeks.last;

        if (list.isEmpty && tasks.isEmpty && habits.isEmpty) {
          return EmptyState(
            icon: Icons.insights,
            title: 'Insights need a little history',
            message: 'Use the focus timer, tick off tasks and habits for a few days. Your patterns show up here.',
            actionLabel: 'Start a focus session',
            onAction: () => pushPage(context, const FocusScreen()),
          );
        }

        String hourLabel(int h) => DateFormat.j().format(DateTime(2000, 1, 1, h));
        final subjects = bySubject.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
        final subjectTotal = subjects.fold(0, (a, e) => a + e.value);
        final moodDays = {for (final j in journal) if (j.data.i('mood') > 0) j.data.s('date'): j.data.i('mood')};

        return ListView(padding: Space.page.copyWith(bottom: 96), children: [
          Readable(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: StatCard(label: 'Focus, last 14 days', value: Fmt.minutes(total14), caption: '${Fmt.minutes((total14 / 14).round())} a day on average', icon: Icons.timer_outlined)),
                const SizedBox(width: Space.sm),
                Expanded(
                  child: StatCard(
                    label: 'Tasks this week',
                    value: thisWeek.due == 0 ? '—' : '${(thisWeek.done / thisWeek.due * 100).round()}%',
                    caption: '${thisWeek.done} of ${thisWeek.due} done',
                    icon: Icons.task_alt,
                    tone: Tone.success,
                  ),
                ),
              ]),
              const SectionHeader('Daily focus hours'),
              AppCard(
                child: SizedBox(
                  height: 150,
                  child: _BarChart(
                    values: [for (final v in perDay) v / 60],
                    labels: [for (var i = 0; i < 14; i++) DateFormat('E').format(today.subtract(Duration(days: 13 - i))).substring(0, 1)],
                    tooltip: (i) => '${Fmt.day(today.subtract(Duration(days: 13 - i)))}: ${Fmt.minutes(perDay[i])}',
                    highlight: 13,
                  ),
                ),
              ),
              const SectionHeader('Weekly completion rate'),
              AppCard(
                child: SizedBox(
                  height: 150,
                  child: _BarChart(
                    values: [for (final w in weeks) w.due == 0 ? 0 : w.done / w.due * 100],
                    max: 100,
                    labels: [for (final w in weeks) DateFormat('d/M').format(w.start)],
                    tooltip: (i) => 'Week of ${Fmt.day(weeks[i].start)}: ${weeks[i].done} of ${weeks[i].due} tasks',
                    highlight: 7,
                    color: context.tones.success,
                  ),
                ),
              ),
              const SectionHeader('Most productive hours'),
              AppCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    list.isEmpty ? 'Use the focus timer to see when you work best.' : 'You focus most around ${hourLabel(peak)}, and on ${DateFormat('EEEE').format(DateTime(2024, 1, 1 + bestDay))}s.',
                    style: context.text.bodyMedium,
                  ),
                  const SizedBox(height: Space.md),
                  SizedBox(
                    height: 90,
                    child: _BarChart(
                      values: [for (final v in byHour) v / 60],
                      labels: [for (var h = 0; h < 24; h++) h % 6 == 0 ? hourLabel(h) : ''],
                      tooltip: (h) => '${hourLabel(h)}: ${Fmt.minutes(byHour[h])} in 90 days',
                      highlight: peak,
                    ),
                  ),
                ]),
              ),
              const SectionHeader('Time per subject', subtitle: 'Last 90 days of focus sessions'),
              if (subjects.isEmpty)
                const EmptyState(icon: Icons.pie_chart_outline, title: 'No subjects yet', message: 'Choose what you are studying when you start the focus timer.', compact: true)
              else
                AppCard(
                  child: Column(children: [
                    for (final e in subjects.take(8))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [Expanded(child: Text(e.key)), Text('${Fmt.minutes(e.value)} · ${(e.value / subjectTotal * 100).round()}%', style: context.text.labelLarge)]),
                          const SizedBox(height: 4),
                          MeterBar(value: e.value / subjects.first.value, height: 6),
                        ]),
                      ),
                  ]),
                ),
              if (habits.isNotEmpty) ...[
                const SectionHeader('Habit consistency', subtitle: 'Last 30 days'),
                AppCard(
                  child: Column(children: [
                    for (final h in habits)
                      Builder(builder: (context) {
                        final days = ((h['days'] as List?) ?? const []).cast<String>().toSet();
                        final done = [for (var i = 0; i < 30; i++) Fmt.isoDate(today.subtract(Duration(days: i)))].where(days.contains).length;
                        final expected = (h.i('targetPerWeek', 7) * 30 / 7).round();
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [Expanded(child: Text(h.s('name'))), Text('$done / $expected', style: context.text.labelLarge)]),
                            const SizedBox(height: 4),
                            MeterBar(value: expected == 0 ? 0 : (done / expected).clamp(0, 1), height: 6, color: done >= expected ? context.tones.success : null),
                          ]),
                        );
                      }),
                  ]),
                ),
              ],
              if (moodDays.isNotEmpty) ...[
                const SectionHeader('Mood and focus'),
                AppCard(child: Text(_moodFocus(moodDays, list), style: context.text.bodyMedium)),
              ],
            ]),
          ),
        ]);
      }),
    );
  }

  String _moodFocus(Map<String, int> mood, List<Json> sessions) {
    final focus = <String, int>{};
    for (final s in sessions) {
      final t = s.t('startedAt')?.toLocal();
      if (t != null) focus.update(Fmt.isoDate(t), (v) => v + s.i('minutes'), ifAbsent: () => s.i('minutes'));
    }
    final good = mood.entries.where((e) => e.value >= 4).map((e) => focus[e.key] ?? 0).toList();
    final low = mood.entries.where((e) => e.value <= 2).map((e) => focus[e.key] ?? 0).toList();
    if (good.isEmpty || low.isEmpty) return 'Write in your journal for a while, with a mood, and Solvio shows how your mood and focus relate.';
    double avg(List<int> l) => l.reduce((a, b) => a + b) / l.length;
    return 'On ${moods[3].$2.toLowerCase()}-or-better days you focus ${Fmt.minutes(avg(good).round())} on average; on low days, ${Fmt.minutes(avg(low).round())}.';
  }
}

class _BarChart extends StatelessWidget {
  const _BarChart({required this.values, required this.labels, required this.tooltip, this.highlight, this.max, this.color});
  final List<double> values;
  final List<String> labels;
  final String Function(int) tooltip;
  final int? highlight;
  final double? max;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final top = max ?? math.max(0.001, values.fold(0.0, math.max));
    final c = color ?? context.colors.primary;
    return Semantics(
      label: [for (var i = 0; i < values.length; i++) tooltip(i)].join('. '),
      excludeSemantics: true,
      child: LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth / values.length;
        final h = box.maxHeight - 18;
        return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var i = 0; i < values.length; i++)
            Tooltip(
              message: tooltip(i),
              child: SizedBox(
                width: w,
                child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                  Container(
                    height: math.max(2, h * (values[i] / top).clamp(0, 1)),
                    margin: EdgeInsets.symmetric(horizontal: math.min(6, w * 0.18)),
                    decoration: BoxDecoration(
                      color: values[i] == 0 ? context.colors.surfaceContainerHigh : (i == highlight ? c : c.withValues(alpha: 0.55)),
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                    ),
                  ),
                  SizedBox(height: 18, child: Text(labels[i], style: context.text.labelSmall, maxLines: 1, overflow: TextOverflow.visible, softWrap: false)),
                ]),
              ),
            ),
        ]);
      }),
    );
  }
}

/// Home widget: focus over the last 7 days.
class FocusWeekWidget extends ConsumerWidget {
  const FocusWeekWidget({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = (ref.watch(getJson('/me/study-sessions/stats')).valueOrNull as Map?)?.cast<String, dynamic>();
    final days = stats?.l('days') ?? const <Json>[];
    final last7 = days.length >= 7 ? days.sublist(days.length - 7) : days;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader('Focus this week', actionLabel: 'Insights', onAction: () => pushPage(context, const InsightsScreen())),
      AppCard(
        onTap: () => pushPage(context, const FocusScreen()),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(Fmt.minutes(stats?.i('week') ?? 0), style: context.text.headlineSmall, maxLines: 1, overflow: TextOverflow.ellipsis)),
            if ((stats?.i('streak') ?? 0) > 1) StatusBadge('${stats!.i('streak')}-day streak', icon: Icons.local_fire_department_outlined, tone: Tone.warning, dense: true),
          ]),
          const SizedBox(height: Space.sm),
          if (last7.isNotEmpty)
            SizedBox(
              height: 70,
              child: _BarChart(
                values: [for (final d in last7) d.i('minutes') / 60],
                labels: [for (final d in last7) DateFormat('E').format(parseDate(d.s('date'))).substring(0, 1)],
                tooltip: (i) => '${Fmt.day(parseDate(last7[i].s('date')))}: ${Fmt.minutes(last7[i].i('minutes'))}',
                highlight: last7.length - 1,
              ),
            )
          else
            Text('Tap to start a focus session.', style: context.text.bodySmall),
        ]),
      ),
    ]);
  }
}
