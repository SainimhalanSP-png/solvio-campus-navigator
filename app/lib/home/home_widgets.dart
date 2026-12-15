import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../shell/app_shell.dart';
import '../shell/shell_state.dart';
import '../ui/components.dart';
import '../shell/shell_chrome.dart';

/// Shared bits for the student and teacher "Today" screens.

DateTime occurrenceStart(Json o) => Fmt.at(o.s('date'), o.s('start'));
DateTime occurrenceEnd(Json o) => Fmt.at(o.s('date'), o.s('end'));

(String, Tone) statusOf(Json o) => switch (o.s('status')) {
      'cancelled' => ('Cancelled', Tone.danger),
      'roomChanged' => ('Room changed', Tone.warning),
      'rescheduled' => ('Rescheduled', Tone.warning),
      'extra' => ('Extra class', Tone.info),
      _ => ('', Tone.neutral),
    };

class TodayHeader extends ConsumerWidget {
  const TodayHeader({super.key, required this.briefing});
  final String briefing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    // Signing out: this screen is still fading away for a moment with no account.
    if (s == null) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(Fmt.dayLong(DateTime.now()).toUpperCase(),
          style: context.text.labelSmall?.copyWith(letterSpacing: 1.2, color: context.colors.onSurfaceVariant)),
      const SizedBox(height: Space.xs),
      Text('${Fmt.greeting()}, ${s.firstName}', style: context.text.headlineMedium),
      const SizedBox(height: Space.xs),
      Text(briefing, style: context.text.bodyLarge?.copyWith(color: context.colors.onSurfaceVariant)),
    ]);
  }
}

/// Active safety alerts, shown at the very top of Today for everyone.
class SafetyBanner extends ConsumerWidget {
  const SafetyBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(getJson('/campus/emergency')).valueOrNull;
    if (data is! Map) return const SizedBox.shrink();
    final alerts = asJsonList(data['alerts']);
    if (alerts.isEmpty) return const SizedBox.shrink();
    return Column(children: [
      for (final a in alerts)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.md),
          child: AppCard(
            color: (a.s('severity') == 'critical' ? context.tones.danger : (a.s('severity') == 'warning' ? context.tones.warning : context.tones.info))
                .withValues(alpha: 0.12),
            padding: const EdgeInsets.all(Space.md),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(a.s('severity') == 'info' ? Icons.info_outline : Icons.warning_amber_rounded,
                  color: a.s('severity') == 'critical' ? context.tones.danger : context.tones.warning),
              const SizedBox(width: Space.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(a.s('title'), style: context.text.titleSmall),
                  Text(a.s('body'), style: context.text.bodySmall),
                ]),
              ),
            ]),
          ),
        ),
    ]);
  }
}

/// The big "next class" card, with the way there.
class NextClassCard extends ConsumerWidget {
  const NextClassCard({super.key, required this.next, this.teacher = false, this.onTakeAttendance});
  final Json? next;
  final bool teacher;
  final VoidCallback? onTakeAttendance;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = next;
    if (n == null) {
      return const AppCard(child: EmptyState(icon: Icons.event_available, title: 'No more classes this week', compact: true));
    }
    final start = occurrenceStart(n);
    final until = start.difference(DateTime.now());
    final now = !until.isNegative ? false : occurrenceEnd(n).isAfter(DateTime.now());
    final (label, tone) = statusOf(n);
    final onDark = Colors.white;
    return Container(
      padding: const EdgeInsets.all(Space.lg),
      decoration: BoxDecoration(
        color: context.isDark ? Palette.inkDark : Palette.ink,
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(now
              ? 'HAPPENING NOW'
              : DateUtils.isSameDay(start, DateTime.now()) && until.inHours < 24
                  ? 'NEXT · IN ${Fmt.countdown(until).toUpperCase()}'
                  : DateUtils.isSameDay(start, DateTime.now().add(const Duration(days: 1)))
                      ? 'NEXT · TOMORROW'
                      : 'NEXT · ${Fmt.day(start).toUpperCase()}',
              style: context.text.labelSmall?.copyWith(color: onDark.withValues(alpha: 0.7), letterSpacing: 1.2)),
          const Spacer(),
          if (label.isNotEmpty) StatusBadge(label, tone: tone, dense: true),
        ]),
        const SizedBox(height: Space.sm),
        Text('${n.s('code')} · ${n.s('subject')}', style: context.text.titleLarge?.copyWith(color: onDark)),
        const SizedBox(height: 2),
        Text('${Fmt.hm(n.s('start'))}–${Fmt.hm(n.s('end'))} · ${n.s('kind')}', style: context.text.bodyMedium?.copyWith(color: onDark.withValues(alpha: 0.85))),
        const SizedBox(height: Space.md),
        Row(children: [
          Icon(Icons.place_outlined, size: 18, color: Palette.amber),
          const SizedBox(width: 6),
          Expanded(child: Text(n.s('room'), style: context.text.bodyMedium?.copyWith(color: onDark, fontWeight: FontWeight.w600))),
        ]),
        if (n.so('originalRoom') != null)
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 24),
            child: Text('Moved from ${n.s('originalRoom')}',
                style: context.text.bodySmall?.copyWith(color: onDark.withValues(alpha: 0.7), decoration: TextDecoration.lineThrough)),
          ),
        if (n.so('note') != null)
          Padding(
            padding: const EdgeInsets.only(top: Space.sm),
            child: Text('“${n.s('note')}”', style: context.text.bodySmall?.copyWith(color: onDark.withValues(alpha: 0.8), fontStyle: FontStyle.italic)),
          ),
        if (!teacher && n.so('teacherName') != null)
          Padding(
            padding: const EdgeInsets.only(top: Space.sm),
            child: Text('${n.s('teacherName')}${n.so('teacherOffice') != null ? ' · office ${n.s('teacherOffice')}' : ''}',
                style: context.text.bodySmall?.copyWith(color: onDark.withValues(alpha: 0.7))),
          ),
        const SizedBox(height: Space.lg),
        Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
          if (n.so('poiId') != null)
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Palette.amber, foregroundColor: Palette.ink),
              onPressed: () => showOnMap(ref, poiId: n.s('poiId'), navigate: true),
              icon: const Icon(Icons.directions_walk),
              label: const Text('Take me there'),
            ),
          if (onTakeAttendance != null)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: onDark, side: BorderSide(color: onDark.withValues(alpha: 0.4))),
              onPressed: onTakeAttendance,
              icon: const Icon(Icons.fact_check_outlined),
              label: const Text('Attendance'),
            ),
        ]),
      ]),
    );
  }
}

/// Today's classes as a timeline, with free periods slotted in between.
class DayTimeline extends ConsumerWidget {
  const DayTimeline({super.key, required this.items, this.free = const [], this.onTap});
  final List<Json> items;
  final List<Json> free;
  final void Function(Json occurrence)? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (items.isEmpty) {
      return const EmptyState(
          icon: Icons.free_breakfast_outlined,
          title: 'No classes today',
          message: 'A good day to get ahead on something. Your timetable comes from your institution: '
              'if your week looks empty, ask your admin to add your sections and enrol you.',
          compact: true);
    }
    final rows = <(String, Widget)>[];
    for (final o in items) {
      rows.add((o.s('start'), _occ(context, ref, o)));
    }
    for (final f in free) {
      rows.add((f.s('start'), _free(context, ref, f)));
    }
    rows.sort((a, b) => a.$1.compareTo(b.$1));
    return Column(children: [
      for (var i = 0; i < rows.length; i++)
        KeyedSubtree(key: ValueKey('t$i'), child: _wrap(rows[i].$2, i == 0, i == rows.length - 1)),
    ]);
  }

  Widget _wrap(Widget w, bool first, bool last) => w is TimelineTile
      ? TimelineTile(
          time: w.time,
          endTime: w.endTime,
          title: w.title,
          subtitle: w.subtitle,
          trailing: w.trailing,
          tone: w.tone,
          dimmed: w.dimmed,
          highlighted: w.highlighted,
          onTap: w.onTap,
          isFirst: first,
          isLast: last,
        )
      : w;

  Widget _occ(BuildContext context, WidgetRef ref, Json o) {
    final end = occurrenceEnd(o);
    final start = occurrenceStart(o);
    final nowIn = DateTime.now().isAfter(start) && DateTime.now().isBefore(end);
    final (label, tone) = statusOf(o);
    return TimelineTile(
      time: Fmt.hm(o.s('start')),
      endTime: Fmt.hm(o.s('end')),
      title: '${o.s('code')} · ${o.s('subject')}',
      subtitle: '${o.s('room')}${o.so('note') != null ? '\n${o.s('note')}' : ''}',
      tone: o.s('status') == 'cancelled' ? Tone.danger : Tone.primary,
      dimmed: end.isBefore(DateTime.now()) || o.s('status') == 'cancelled',
      highlighted: nowIn,
      trailing: label.isNotEmpty ? StatusBadge(label, tone: tone, dense: true) : null,
      onTap: onTap == null ? null : () => onTap!(o),
    );
  }

  Widget _free(BuildContext context, WidgetRef ref, Json f) => TimelineTile(
        time: Fmt.hm(f.s('start')),
        endTime: Fmt.hm(f.s('end')),
        title: 'Free · ${Fmt.minutes(f.i('minutes'))}',
        subtitle: 'Find an empty room or a quiet spot',
        tone: Tone.success,
        onTap: () => ref.read(shellTabProvider.notifier).go(Tabs.map),
      );
}

/// Top-level page scaffold for the tab screens: big title, shell actions, pull to refresh.
class TabPage extends StatelessWidget {
  const TabPage({super.key, required this.title, required this.children, this.onRefresh, this.actions = const [], this.fab, this.bottom});
  final String title;
  final List<Widget> children;
  final Future<void> Function()? onRefresh;
  final List<Widget> actions;
  final Widget? fab;
  final PreferredSizeWidget? bottom;

  @override
  Widget build(BuildContext context) {
    final list = ListView(padding: Space.page.copyWith(bottom: 96), children: [Readable(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children))]);
    return Scaffold(
      appBar: AppBar(leading: shellLeading(context), title: Text(title), actions: [...actions, const ShellActions()], bottom: bottom),
      floatingActionButton: fab,
      body: onRefresh == null ? list : RefreshIndicator(onRefresh: onRefresh!, child: list),
    );
  }
}
