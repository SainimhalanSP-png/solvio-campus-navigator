import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../ui/components.dart';
import 'records.dart';

/// Reading tracker for a library item: reading sessions (from page → to page, minutes, date) that move the
/// progress along, pace and an estimated finish date, and highlights / annotations tied to a page.
/// Sessions are 'reading' records and highlights 'annotation' records, both linked to the item.

/// Pure (tested): pace and finish estimate from the sessions.
({int minutes, double units, double perHour, double perDay, int? daysLeft}) readingStats(
  List<Json> sessions, {
  required double total,
  required double progress,
  DateTime? today,
}) {
  final now = DateUtils.dateOnly(today ?? DateTime.now());
  var minutes = 0;
  var units = 0.0;
  var recent = 0.0;
  for (final s in sessions) {
    final d = s.data;
    final read = math.max(0.0, d.d('to') - d.d('from'));
    minutes += d.i('minutes');
    units += read;
    final day = DateTime.tryParse(d.s('date'));
    if (day != null && now.difference(day).inDays < 14) recent += read;
  }
  final perHour = minutes == 0 ? 0.0 : units / minutes * 60;
  final perDay = recent / 14;
  final left = total - progress;
  return (minutes: minutes, units: units, perHour: perHour, perDay: perDay, daysLeft: total <= 0 || left <= 0 || perDay <= 0 ? null : (left / perDay).ceil());
}

class ReadingTracker extends ConsumerWidget {
  const ReadingTracker({super.key, required this.item, required this.unit});
  final Json item;
  final String unit; // pages, lessons, minutes…

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final children = asJsonList(ref.watch(getJson(recordsOf(item.s('id')))).valueOrNull);
    final sessions = children.where((r) => r.s('kind') == 'reading').toList()..sort((a, b) => b.data.s('date').compareTo(a.data.s('date')));
    final notes = children.where((r) => r.s('kind') == 'annotation').toList()
      ..sort((a, b) => (double.tryParse(a.data.s('at')) ?? 1e9).compareTo(double.tryParse(b.data.s('at')) ?? 1e9));
    final total = item.data.d('total'), progress = item.data.d('progress');
    final st = readingStats(sessions, total: total, progress: progress);
    final one = unit.replaceFirst(RegExp(r's$'), '');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('Reading sessions'),
        if (sessions.isNotEmpty)
          Text(
            [
              '${Fmt.minutes(st.minutes)} in ${sessions.length} session${sessions.length == 1 ? '' : 's'}',
              if (st.perHour > 0) '${st.perHour.toStringAsFixed(st.perHour < 10 ? 1 : 0)} $unit an hour',
              if (st.daysLeft != null) 'at this pace, done by ${DateFormat('d MMM').format(DateTime.now().add(Duration(days: st.daysLeft!)))}',
            ].join(' · '),
            style: context.text.bodySmall,
          ),
        const SizedBox(height: Space.xs),
        OutlinedButton.icon(
          onPressed: () => logReading(context, ref, item, unit),
          icon: const Icon(Icons.timer_outlined),
          label: const Text('Log a reading session'),
        ),
        for (final s in sessions.take(10))
          Bleed(child: ListTile(
            contentPadding: tileInset,
            leading: const Icon(Icons.history_edu_outlined),
            title: Text('${one[0].toUpperCase()}${one.substring(1)} ${s.data.d('from').round()} → ${s.data.d('to').round()}'),
            subtitle: Text([Fmt.dayLong(parseDate(s.data.s('date'))), if (s.data.i('minutes') > 0) Fmt.minutes(s.data.i('minutes'))].join(' · ')),
            trailing: IconButton(
              tooltip: 'Delete session',
              icon: const Icon(Icons.close),
              onPressed: () => confirmDelete(context, ref, s, what: 'this session', refresh: [recordsOf(item.s('id'))]),
            ),
          )),
        SectionHeader('Highlights and notes', actionLabel: 'Add', onAction: () => editAnnotation(context, ref, item, unit)),
        if (notes.isEmpty)
          const EmptyState(
            icon: Icons.format_quote,
            title: 'No highlights yet',
            message: 'Save a passage with your own note and the page it is on.',
            compact: true,
          )
        else
          for (final a in notes)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.sm),
              child: AppCard(
                onTap: () => editAnnotation(context, ref, item, unit, a),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (a.data.s('at').isNotEmpty) Text('$one ${a.data.s('at')}', style: context.text.labelSmall),
                    if (a.data.s('quote').isNotEmpty)
                      Container(
                        padding: const EdgeInsets.only(left: Space.sm),
                        decoration: BoxDecoration(
                          border: Border(left: BorderSide(color: context.colors.primary, width: 3)),
                        ),
                        child: Text(a.data.s('quote'), style: context.text.bodyMedium?.copyWith(fontStyle: FontStyle.italic)),
                      ),
                    if (a.data.s('note').isNotEmpty) ...[const SizedBox(height: Space.xs), Text(a.data.s('note'))],
                  ],
                ),
              ),
            ),
      ],
    );
  }
}

Future<void> logReading(BuildContext context, WidgetRef ref, Json item, String unit) async {
  final at = item.data.d('progress');
  final total = item.data.d('total');
  final from = TextEditingController(text: '${at.round()}');
  final to = TextEditingController();
  final minutes = TextEditingController();
  var date = DateTime.now();
  await showAppSheet(
    context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Log a reading session', style: ctx.text.titleLarge),
            const SizedBox(height: Space.md),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: from,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: 'From ($unit)'),
                  ),
                ),
                const SizedBox(width: Space.sm),
                Expanded(
                  child: TextField(
                    controller: to,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: 'To${total > 0 ? ' (of ${total.round()})' : ''}'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Space.sm),
            TextField(
              controller: minutes,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Minutes (optional)'),
            ),
            const SizedBox(height: Space.sm),
            Bleed(child: ListTile(
              contentPadding: tileInset,
              leading: const Icon(Icons.event),
              title: Text(Fmt.dayLong(date)),
              onTap: () async {
                final d = await showDatePicker(context: ctx, initialDate: date, firstDate: DateTime(2000), lastDate: DateTime.now());
                if (d != null) set(() => date = d);
              },
            )),
            PrimaryButton(
              label: 'Save',
              onPressed: () async {
                final f = double.tryParse(from.text.trim()) ?? 0;
                final t = double.tryParse(to.text.trim());
                final m = int.tryParse(minutes.text.trim()) ?? 0;
                if (t == null || t < f) return toast(ctx, 'Enter where you stopped (after where you started).');
                if (total > 0 && t > total) return toast(ctx, 'That is past the end (${total.round()}).');
                if (m < 0 || m > 1440) return toast(ctx, 'Minutes are 0 to 1440.');
                final ok = await guard(ctx, () async {
                  await saveRecord(
                    ref,
                    kind: 'reading',
                    title: item.s('title'),
                    refId: item.s('id'),
                    data: {'date': Fmt.isoDate(date), 'from': f, 'to': t, 'minutes': m},
                  );
                  if (t > at) {
                    await saveRecord(
                      ref,
                      id: item.s('id'),
                      kind: 'library',
                      data: {...item.data, 'progress': t, 'status': total > 0 && t >= total ? 'done' : 'reading'},
                    );
                  }
                  if (m > 0) {
                    // Counts toward focus time and insights too.
                    await ref.act(
                      (api) => api.post('/me/study-sessions', {
                        'startedAt': DateTime(date.year, date.month, date.day, 12).toUtc().toIso8601String(),
                        'minutes': m.clamp(1, 600),
                        'label': 'Reading: ${item.s('title')}',
                      }),
                      refresh: ['/me/study-sessions/stats'],
                    );
                  }
                });
                if (ok && ctx.mounted) Navigator.pop(ctx);
              },
            ),
          ],
        );
      },
    ),
  );
}

Future<void> editAnnotation(BuildContext context, WidgetRef ref, Json item, String unit, [Json? a]) async {
  final at = TextEditingController(text: a?.data.s('at') ?? (item.data.d('progress') > 0 ? '${item.data.d('progress').round()}' : ''));
  final quote = TextEditingController(text: a?.data.s('quote'));
  final note = TextEditingController(text: a?.data.s('note'));
  await showAppSheet(
    context,
    builder: (ctx) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(a == null ? 'Add a highlight' : 'Edit highlight', style: ctx.text.titleLarge),
        const SizedBox(height: Space.md),
        TextField(
          controller: at,
          decoration: InputDecoration(labelText: 'Where (${unit.replaceFirst(RegExp(r's$'), '')})'),
        ),
        const SizedBox(height: Space.sm),
        TextField(
          controller: quote,
          minLines: 2,
          maxLines: 6,
          maxLength: 4000,
          decoration: const InputDecoration(labelText: 'Passage (optional)'),
        ),
        TextField(
          controller: note,
          minLines: 2,
          maxLines: 6,
          maxLength: 4000,
          decoration: const InputDecoration(labelText: 'Your note'),
        ),
        const SizedBox(height: Space.sm),
        PrimaryButton(
          label: 'Save',
          onPressed: () async {
            if (quote.text.trim().isEmpty && note.text.trim().isEmpty) return toast(ctx, 'Add a passage or a note.');
            final title = (note.text.trim().isNotEmpty ? note.text.trim() : quote.text.trim());
            final ok = await guard(
              ctx,
              () => saveRecord(
                ref,
                id: a?.s('id'),
                kind: 'annotation',
                refId: item.s('id'),
                title: title.length > 120 ? '${title.substring(0, 117)}…' : title,
                data: {'at': at.text.trim(), 'quote': quote.text.trim(), 'note': note.text.trim()},
              ),
            );
            if (ok && ctx.mounted) Navigator.pop(ctx);
          },
        ),
        if (a != null)
          TextButton(
            onPressed: () async {
              if (await confirmDelete(ctx, ref, a, what: 'this highlight', refresh: [recordsOf(item.s('id'))]) && ctx.mounted) Navigator.pop(ctx);
            },
            child: Text('Delete', style: TextStyle(color: ctx.colors.error)),
          ),
      ],
    ),
  );
}
