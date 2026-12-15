import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../productivity/files_screen.dart';
import '../productivity/habits_screen.dart';
import '../ui/components.dart';
import 'personal_screens.dart' show pushPage;
import 'records.dart';

/// Life management for the personal side: journal, expenses with budgets, and habit challenges.

// =============================================================================================
// Preferences kept with the personal records (currency and similar)
// =============================================================================================

Json? prefsRecord(WidgetRef ref) => watchRecords(ref, 'layout').valueOrNull?.where((r) => r.s('title') == 'prefs').firstOrNull;

String currencyOf(WidgetRef ref) => prefsRecord(ref)?.data.s('currency', '') ?? '';

Future<void> savePref(WidgetRef ref, Map<String, dynamic> values) async {
  final p = prefsRecord(ref);
  await saveRecord(ref, id: p?.s('id'), kind: 'layout', title: 'prefs', data: {...?p?.data, ...values});
}

String money(num v, String symbol) {
  final s = NumberFormat.decimalPatternDigits(locale: 'en', decimalDigits: v == v.roundToDouble() ? 0 : 2).format(v);
  return symbol.isEmpty ? s : '$symbol$s';
}

// =============================================================================================
// Journal
// =============================================================================================

const moods = <(int, String, IconData)>[
  (1, 'Awful', Icons.sentiment_very_dissatisfied),
  (2, 'Low', Icons.sentiment_dissatisfied),
  (3, 'Okay', Icons.sentiment_neutral),
  (4, 'Good', Icons.sentiment_satisfied),
  (5, 'Great', Icons.sentiment_very_satisfied),
];

Color moodColor(BuildContext context, int m) => switch (m) {
      1 => context.tones.danger,
      2 => context.tones.warning,
      3 => context.colors.onSurfaceVariant,
      4 => context.tones.info,
      _ => context.tones.success,
    };

class JournalScreen extends ConsumerStatefulWidget {
  const JournalScreen({super.key});

  @override
  ConsumerState<JournalScreen> createState() => _JournalState();
}

class _JournalState extends ConsumerState<JournalScreen> {
  var _q = '';
  String? _tag;

  @override
  Widget build(BuildContext context) {
    return RecordListPage(
      title: 'Journal',
      kind: 'journal',
      addLabel: 'Write',
      emptyIcon: Icons.auto_stories_outlined,
      empty: 'A private daily reflection: how the day went, how you felt, and what you want to remember. Only you can read it.',
      onAdd: (context, ref) async => pushPage(context, const JournalEntryScreen()),
      sort: (a, b) => b.data.s('date').compareTo(a.data.s('date')),
      filter: (r) =>
          (_tag == null || r.tagList.contains(_tag)) &&
          (_q.isEmpty || '${r.s('title')} ${r.data.s('text')} ${r.s('tags')}'.toLowerCase().contains(_q.toLowerCase())),
      header: (context, ref, all) {
        if (all.isEmpty) return const SizedBox.shrink();
        final tags = {for (final r in all) ...r.tagList}.toList()..sort();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _MoodStrip(entries: all),
          const SizedBox(height: Space.md),
          SearchField(hint: 'Search your entries', onChanged: (v) => setState(() => _q = v.trim())),
          if (tags.isNotEmpty) ...[
            const SizedBox(height: Space.sm),
            Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
              for (final t in tags) FilterChip(label: Text('#$t'), selected: _tag == t, onSelected: (v) => setState(() => _tag = v ? t : null)),
            ]),
          ],
          const SizedBox(height: Space.md),
        ]);
      },
      itemBuilder: (context, ref, r) {
        final d = r.data;
        final mood = moods.where((m) => m.$1 == d.i('mood')).firstOrNull;
        final date = DateTime.tryParse(d.s('date'));
        return AppCard(
          onTap: () => pushPage(context, JournalEntryScreen(entry: r)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (mood != null) Icon(mood.$3, color: moodColor(context, mood.$1), semanticLabel: 'Mood: ${mood.$2}') else const Icon(Icons.edit_note),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(date == null ? '' : DateFormat('EEEE d MMMM y').format(date), style: context.text.labelMedium),
                if (r.s('title').isNotEmpty) Text(r.s('title'), style: context.text.titleSmall),
                Text(d.s('text'), maxLines: 3, overflow: TextOverflow.ellipsis, style: context.text.bodySmall),
                if (r.tagList.isNotEmpty || d.l('attachments').isNotEmpty)
                  Wrap(spacing: 6, children: [
                    for (final t in r.tagList) Text('#$t', style: context.text.labelSmall?.copyWith(color: context.colors.primary)),
                    if (d.l('attachments').isNotEmpty) Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.attach_file, size: 14), Text('${d.l('attachments').length}', style: context.text.labelSmall)]),
                  ]),
              ]),
            ),
          ]),
        );
      },
    );
  }
}

/// Last 5 weeks of moods, one dot per day.
class _MoodStrip extends StatelessWidget {
  const _MoodStrip({required this.entries});
  final List<Json> entries;

  @override
  Widget build(BuildContext context) {
    final byDay = <String, int>{for (final e in entries) if (e.data.i('mood') > 0) e.data.s('date'): e.data.i('mood')};
    final today = DateUtils.dateOnly(DateTime.now());
    final days = [for (var i = 34; i >= 0; i--) today.subtract(Duration(days: i))];
    final logged = days.where((d) => byDay.containsKey(Fmt.isoDate(d))).toList();
    final avg = logged.isEmpty ? null : logged.map((d) => byDay[Fmt.isoDate(d)]!).reduce((a, b) => a + b) / logged.length;
    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Mood, last 5 weeks', style: context.text.titleSmall),
        if (avg != null) Text('Average: ${moods[(avg.round() - 1).clamp(0, 4)].$2} · ${logged.length} days written', style: context.text.bodySmall),
        const SizedBox(height: Space.sm),
        Wrap(spacing: 4, runSpacing: 4, children: [
          for (final d in days)
            Tooltip(
              message: '${Fmt.day(d)}: ${byDay[Fmt.isoDate(d)] == null ? 'no entry' : moods[byDay[Fmt.isoDate(d)]! - 1].$2}',
              child: Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  color: byDay[Fmt.isoDate(d)] == null ? context.colors.surfaceContainerHigh : moodColor(context, byDay[Fmt.isoDate(d)]!),
                ),
              ),
            ),
        ]),
      ]),
    );
  }
}

class JournalEntryScreen extends ConsumerStatefulWidget {
  const JournalEntryScreen({super.key, this.entry});
  final Json? entry;

  @override
  ConsumerState<JournalEntryScreen> createState() => _JournalEntryState();
}

class _JournalEntryState extends ConsumerState<JournalEntryScreen> {
  late final Json _d = widget.entry?.data ?? const <String, dynamic>{};
  late final _title = TextEditingController(text: widget.entry?.s('title'));
  late final _text = TextEditingController(text: _d.s('text'));
  late final _tags = TextEditingController(text: widget.entry?.s('tags'));
  late int _mood = _d.i('mood');
  late DateTime _date = DateTime.tryParse(_d.s('date')) ?? DateUtils.dateOnly(DateTime.now());
  late final List<Json> _files = [..._d.l('attachments')];
  var _dirty = false;

  static const _prompts = ['What went well today?', 'What was hard, and why?', 'What did I learn?', 'What am I grateful for?', 'What will I do differently tomorrow?'];

  Future<void> _save() async {
    if (_text.text.trim().isEmpty && _title.text.trim().isEmpty) return toast(context, 'Write something first.');
    final ok = await guard(
      context,
      () => saveRecord(ref, id: widget.entry?.s('id'), kind: 'journal', title: _title.text.trim(), tags: _tags.text.trim(), data: {
        'text': _text.text.trim(),
        'mood': _mood,
        'date': Fmt.isoDate(_date),
        'attachments': _files,
      }),
    );
    if (ok && mounted) {
      _dirty = false;
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await confirm(context, title: 'Discard changes?', action: 'Discard', destructive: true) && context.mounted) {
          _dirty = false;
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(DateFormat('EEE d MMM').format(_date)),
          actions: [
            IconButton(
              tooltip: 'Change date',
              icon: const Icon(Icons.event_outlined),
              onPressed: () async {
                final p = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2000), lastDate: DateTime.now());
                if (p == null) return;
                setState(() {
                  _date = p;
                  _dirty = true;
                });
              },
            ),
            if (widget.entry != null)
              IconButton(
                tooltip: 'Delete entry',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  if (await confirmDelete(context, ref, widget.entry!, what: 'this entry') && context.mounted) {
                    _dirty = false;
                    Navigator.pop(context);
                  }
                },
              ),
            TextButton(onPressed: _save, child: const Text('Save')),
          ],
        ),
        body: ListView(padding: Space.page.copyWith(bottom: 96), children: [
          Readable(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('How was today?', style: context.text.titleSmall),
              const SizedBox(height: Space.sm),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                for (final m in moods)
                  Semantics(
                    button: true,
                    selected: _mood == m.$1,
                    label: m.$2,
                    excludeSemantics: true,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(Radii.md),
                      onTap: () => setState(() {
                        _mood = _mood == m.$1 ? 0 : m.$1;
                        _dirty = true;
                      }),
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: Column(children: [
                          Icon(m.$3, size: 36, color: _mood == m.$1 ? moodColor(context, m.$1) : context.colors.outline),
                          Text(m.$2, style: context.text.labelSmall?.copyWith(fontWeight: _mood == m.$1 ? FontWeight.w700 : null)),
                        ]),
                      ),
                    ),
                  ),
              ]),
              const SizedBox(height: Space.md),
              TextField(controller: _title, onChanged: (_) => _dirty = true, decoration: const InputDecoration(labelText: 'Title (optional)'), textCapitalization: TextCapitalization.sentences),
              const SizedBox(height: Space.md),
              TextField(
                controller: _text,
                onChanged: (_) => _dirty = true,
                decoration: const InputDecoration(hintText: 'Write freely…', alignLabelWithHint: true),
                minLines: 8,
                maxLines: null,
                textCapitalization: TextCapitalization.sentences,
              ),
              const SizedBox(height: Space.sm),
              Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
                for (final p in _prompts)
                  ActionChip(
                    label: Text(p),
                    onPressed: () => setState(() {
                      _text.text = '${_text.text.trim().isEmpty ? '' : '${_text.text.trim()}\n\n'}$p\n';
                      _dirty = true;
                    }),
                  ),
              ]),
              const SizedBox(height: Space.md),
              TextField(controller: _tags, onChanged: (_) => _dirty = true, decoration: const InputDecoration(labelText: 'Tags', helperText: 'e.g. exams, family, gym — separate with commas')),
              SectionHeader('Private attachments', actionLabel: 'Attach', onAction: () async {
                final f = await uploadToLocker(context, ref);
                if (f == null || !mounted) return;
                setState(() {
                  _files.add({'id': f.s('id'), 'name': f.s('fileName'), 'type': f.s('contentType'), 'size': f.i('sizeBytes'), 'mine': true});
                  _dirty = true;
                });
              }),
              Text('Saved to your private file locker. Nobody else can open them.', style: context.text.bodySmall),
              for (final (i, f) in _files.indexed)
                Bleed(child: ListTile(
                  contentPadding: tileInset,
                  leading: const Icon(Icons.attach_file),
                  title: Text(f.s('name')),
                  onTap: () => openLockerFile(context, ref, f),
                  trailing: IconButton(tooltip: 'Remove from entry', icon: const Icon(Icons.close), onPressed: () => setState(() {
                        _files.removeAt(i);
                        _dirty = true;
                      })),
                )),
            ]),
          ),
        ]),
      ),
    );
  }
}

// =============================================================================================
// Expenses and budgets
// =============================================================================================

const expenseCategories = <(String, IconData)>[
  ('Food', Icons.restaurant_outlined),
  ('Transport', Icons.directions_bus_outlined),
  ('Books & study', Icons.menu_book_outlined),
  ('Rent & bills', Icons.home_outlined),
  ('Shopping', Icons.shopping_bag_outlined),
  ('Health', Icons.medical_services_outlined),
  ('Fun', Icons.celebration_outlined),
  ('Phone & internet', Icons.wifi),
  ('Other', Icons.more_horiz),
];

IconData expenseIcon(String c) => expenseCategories.firstWhere((x) => x.$1 == c, orElse: () => expenseCategories.last).$2;

class ExpensesScreen extends ConsumerStatefulWidget {
  const ExpensesScreen({super.key});

  @override
  ConsumerState<ExpensesScreen> createState() => _ExpensesState();
}

class _ExpensesState extends ConsumerState<ExpensesScreen> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  @override
  Widget build(BuildContext context) {
    final expenses = watchRecords(ref, 'expense');
    final budgets = watchRecords(ref, 'budget').valueOrNull ?? const <Json>[];
    final cur = currencyOf(ref);
    final key = DateFormat('yyyy-MM').format(_month);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Expenses'),
        actions: [
          IconButton(tooltip: 'Budgets', icon: const Icon(Icons.savings_outlined), onPressed: () => _budgets(context, budgets, cur)),
          IconButton(tooltip: 'Currency', icon: const Icon(Icons.currency_exchange), onPressed: () => _currency(context, cur)),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(heroTag: null, onPressed: () => editExpense(context, ref), icon: const Icon(Icons.add), label: const Text('Expense')),
      body: AsyncView(expenses, onRetry: () => ref.invalidate(getJson(recordsPath('expense'))), builder: (all) {
        final month = all.where((e) => e.data.s('date').startsWith(key)).toList()..sort((a, b) => b.data.s('date').compareTo(a.data.s('date')));
        final prevKey = DateFormat('yyyy-MM').format(DateTime(_month.year, _month.month - 1));
        final prevTotal = all.where((e) => e.data.s('date').startsWith(prevKey)).fold(0.0, (s, e) => s + e.data.d('amount'));
        final total = month.fold(0.0, (s, e) => s + e.data.d('amount'));
        final byCat = <String, double>{};
        for (final e in month) {
          byCat.update(e.data.s('category', 'Other'), (v) => v + e.data.d('amount'), ifAbsent: () => e.data.d('amount'));
        }
        final cats = byCat.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
        final overall = budgets.where((b) => b.s('title') == 'Total').firstOrNull?.data.d('amount');
        final days = DateUtils.getDaysInMonth(_month.year, _month.month);
        final perDay = List<double>.filled(days, 0);
        for (final e in month) {
          final d = DateTime.tryParse(e.data.s('date'));
          if (d != null) perDay[d.day - 1] += e.data.d('amount');
        }
        return ListView(padding: Space.page.copyWith(bottom: 96), children: [
          Readable(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                IconButton(tooltip: 'Previous month', icon: const Icon(Icons.chevron_left), onPressed: () => setState(() => _month = DateTime(_month.year, _month.month - 1))),
                Expanded(child: Text(DateFormat('MMMM y').format(_month), style: context.text.titleMedium, textAlign: TextAlign.center)),
                IconButton(
                  tooltip: 'Next month',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: _month.isBefore(DateTime(DateTime.now().year, DateTime.now().month)) ? () => setState(() => _month = DateTime(_month.year, _month.month + 1)) : null,
                ),
              ]),
              AppCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Spent', style: context.text.labelMedium),
                  Text(money(total, cur), style: context.text.headlineMedium),
                  if (prevTotal > 0)
                    Text(
                      total >= prevTotal ? '${money(total - prevTotal, cur)} more than last month' : '${money(prevTotal - total, cur)} less than last month',
                      style: context.text.bodySmall,
                    ),
                  if (overall != null && overall > 0) ...[
                    const SizedBox(height: Space.sm),
                    MeterBar(value: (total / overall).clamp(0, 1), color: total > overall ? context.tones.danger : total > overall * 0.8 ? context.tones.warning : context.tones.success),
                    Text(total > overall ? 'Over the ${money(overall, cur)} budget by ${money(total - overall, cur)}' : '${money(overall - total, cur)} left of ${money(overall, cur)}', style: context.text.bodySmall),
                  ],
                  if (month.isNotEmpty) ...[
                    const SizedBox(height: Space.md),
                    SizedBox(height: 64, child: _Bars(values: perDay, label: (i) => '${i + 1} ${DateFormat('MMM').format(_month)}: ${money(perDay[i], cur)}')),
                  ],
                ]),
              ),
              if (month.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: Space.xl),
                  child: EmptyState(
                    icon: Icons.account_balance_wallet_outlined,
                    title: 'Nothing spent this month',
                    message: 'Add what you spend as you go. Categories and budgets show where the money goes.',
                    actionLabel: 'Add an expense',
                    onAction: () => editExpense(context, ref),
                  ),
                )
              else ...[
                const SectionHeader('By category'),
                AppCard(
                  child: Column(children: [
                    for (final c in cats)
                      Builder(builder: (context) {
                        final b = budgets.where((x) => x.s('title') == c.key).firstOrNull?.data.d('amount');
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(children: [
                            Icon(expenseIcon(c.key), size: 20),
                            const SizedBox(width: Space.sm),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Row(children: [
                                  Expanded(child: Text(c.key, style: context.text.bodyMedium)),
                                  Text(money(c.value, cur), style: context.text.labelLarge),
                                ]),
                                const SizedBox(height: 4),
                                MeterBar(
                                  value: b != null && b > 0 ? (c.value / b).clamp(0, 1) : c.value / cats.first.value,
                                  color: b != null && c.value > b ? context.tones.danger : null,
                                  height: 6,
                                ),
                                Text(b == null ? '${(c.value / total * 100).round()}% of spending' : '${money(c.value, cur)} of ${money(b, cur)} budget', style: context.text.labelSmall),
                              ]),
                            ),
                          ]),
                        );
                      }),
                  ]),
                ),
                const SectionHeader('All expenses'),
                for (final e in month)
                  Bleed(child: ListTile(
                    contentPadding: tileInset,
                    leading: Icon(expenseIcon(e.data.s('category'))),
                    title: Text(e.s('title').isEmpty ? e.data.s('category') : e.s('title')),
                    subtitle: Text('${e.data.s('category')} · ${Fmt.day(parseDate(e.data.s('date')))}'),
                    trailing: Text(money(e.data.d('amount'), cur), style: context.text.titleSmall),
                    onTap: () => editExpense(context, ref, e),
                  )),
              ],
            ]),
          ),
        ]);
      }),
    );
  }

  Future<void> _currency(BuildContext context, String now) async {
    final c = TextEditingController(text: now);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Currency symbol'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: c, decoration: const InputDecoration(hintText: 'e.g. ₹, \$, €, £'), maxLength: 4),
          Wrap(spacing: 6, children: [for (final s in const ['₹', '\$', '€', '£', '¥']) ActionChip(label: Text(s), onPressed: () => c.text = s)]),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Save'))],
      ),
    );
    if (v != null && context.mounted) await guard(context, () => savePref(ref, {'currency': v}));
  }

  Future<void> _budgets(BuildContext context, List<Json> budgets, String cur) async {
    final names = ['Total', ...expenseCategories.map((c) => c.$1)];
    final ctrls = {for (final n in names) n: TextEditingController(text: budgets.where((b) => b.s('title') == n).firstOrNull?.data.d('amount').round().toString() ?? '')};
    await showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Monthly budgets', style: ctx.text.titleLarge),
          Text('Leave a box empty for no budget.', style: ctx.text.bodySmall),
          const SizedBox(height: Space.md),
          for (final n in names)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.sm),
              child: TextField(
                controller: ctrls[n],
                decoration: InputDecoration(labelText: n == 'Total' ? 'Whole month' : n, prefixText: cur.isEmpty ? null : '$cur '),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
              ),
            ),
          PrimaryButton(
            label: 'Save budgets',
            onPressed: () async {
              final ok = await guard(ctx, () async {
                for (final n in names) {
                  final v = double.tryParse(ctrls[n]!.text.trim());
                  final existing = budgets.where((b) => b.s('title') == n).firstOrNull;
                  if (v == null || v <= 0) {
                    if (existing != null) await deleteRecord(ref, existing);
                  } else if (existing?.data.d('amount') != v) {
                    await saveRecord(ref, id: existing?.s('id'), kind: 'budget', title: n, data: {'amount': v});
                  }
                }
              });
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ]));
  }
}

Future<void> editExpense(BuildContext context, WidgetRef ref, [Json? e]) async {
  final d = e?.data ?? const <String, dynamic>{};
  final amount = TextEditingController(text: d['amount'] == null ? '' : fmtMoney(d.d('amount')));
  final note = TextEditingController(text: e?.s('title'));
  var cat = d.s('category', 'Food');
  var date = DateTime.tryParse(d.s('date')) ?? DateUtils.dateOnly(DateTime.now());
  final cur = currencyOf(ref);
  await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(e == null ? 'New expense' : 'Edit expense', style: ctx.text.titleLarge),
          const SizedBox(height: Space.md),
          TextField(
            controller: amount,
            autofocus: e == null,
            decoration: InputDecoration(labelText: 'Amount', prefixText: cur.isEmpty ? null : '$cur '),
            style: ctx.text.headlineSmall,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
          ),
          const SizedBox(height: Space.md),
          Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
            for (final c in expenseCategories) ChoiceChip(avatar: Icon(c.$2, size: 18), label: Text(c.$1), selected: cat == c.$1, onSelected: (_) => setState(() => cat = c.$1)),
          ]),
          const SizedBox(height: Space.md),
          TextField(controller: note, decoration: const InputDecoration(labelText: 'What for (optional)'), textCapitalization: TextCapitalization.sentences),
          Bleed(child: ListTile(
            contentPadding: tileInset,
            leading: const Icon(Icons.event_outlined),
            title: Text(Fmt.dayLong(date)),
            onTap: () async {
              final p = await showDatePicker(context: ctx, initialDate: date, firstDate: DateTime(2000), lastDate: DateTime.now());
              if (p != null) setState(() => date = p);
            },
          )),
          const SizedBox(height: Space.sm),
          PrimaryButton(
            label: 'Save',
            onPressed: () async {
              final v = double.tryParse(amount.text.trim().replaceAll(',', ''));
              if (v == null || v <= 0) return toast(ctx, 'Enter an amount above 0.');
              final ok = await guard(ctx, () => saveRecord(ref, id: e?.s('id'), kind: 'expense', title: note.text.trim(), data: {'amount': v, 'category': cat, 'date': Fmt.isoDate(date)}));
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
          if (e != null)
            TextButton(
              onPressed: () async {
                if (await confirmDelete(ctx, ref, e, what: 'this expense') && ctx.mounted) Navigator.pop(ctx);
              },
              child: Text('Delete expense', style: TextStyle(color: ctx.colors.error)),
            ),
        ]);
      }));
}

String fmtMoney(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

class _Bars extends StatelessWidget {
  const _Bars({required this.values, required this.label});
  final List<double> values;
  final String Function(int) label;

  @override
  Widget build(BuildContext context) {
    final max = values.fold(0.0, math.max);
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth / values.length;
      return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 0; i < values.length; i++)
          Tooltip(
            message: label(i),
            child: Container(
              width: math.max(1, w - 2),
              margin: const EdgeInsets.symmetric(horizontal: 1),
              height: max == 0 ? 2 : math.max(2, box.maxHeight * values[i] / max),
              decoration: BoxDecoration(color: values[i] == 0 ? context.colors.surfaceContainerHigh : context.colors.primary, borderRadius: BorderRadius.circular(2)),
            ),
          ),
      ]);
    });
  }
}

/// Home widget.
class SpendingWidget extends ConsumerWidget {
  const SpendingWidget({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = watchRecords(ref, 'expense').valueOrNull ?? const <Json>[];
    final budgets = watchRecords(ref, 'budget').valueOrNull ?? const <Json>[];
    final cur = currencyOf(ref);
    final key = DateFormat('yyyy-MM').format(DateTime.now());
    final total = all.where((e) => e.data.s('date').startsWith(key)).fold(0.0, (s, e) => s + e.data.d('amount'));
    final budget = budgets.where((b) => b.s('title') == 'Total').firstOrNull?.data.d('amount');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader('Spending this month', actionLabel: 'Add', onAction: () => editExpense(context, ref)),
      AppCard(
        onTap: () => pushPage(context, const ExpensesScreen()),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(money(total, cur), style: context.text.headlineSmall),
          if (budget != null && budget > 0) ...[
            const SizedBox(height: Space.xs),
            MeterBar(value: (total / budget).clamp(0, 1), color: total > budget ? context.tones.danger : null, height: 6),
            Text(total > budget ? 'Over budget' : '${money(budget - total, cur)} left this month', style: context.text.bodySmall),
          ] else
            Text('Set a monthly budget in Expenses.', style: context.text.bodySmall),
        ]),
      ),
    ]);
  }
}

// =============================================================================================
// Habit challenges
// =============================================================================================

const habitsLong = '/me/habits?days=400';

int habitStreak(Json h) {
  final days = ((h['days'] as List?) ?? const []).cast<String>().toSet();
  var d = DateUtils.dateOnly(DateTime.now());
  if (!days.contains(Fmt.isoDate(d))) d = d.subtract(const Duration(days: 1));
  var n = 0;
  while (days.contains(Fmt.isoDate(d))) {
    n++;
    d = d.subtract(const Duration(days: 1));
  }
  return n;
}

({int done, int elapsed, int best, int current, bool finished}) challengeStats(Json c, Json? habit) {
  final days = ((habit?['days'] as List?) ?? const []).cast<String>().toSet();
  final start = DateTime.tryParse(c.data.s('start')) ?? DateTime.now();
  final length = c.data.i('length', 30);
  final today = DateUtils.dateOnly(DateTime.now());
  final elapsed = math.min(length, today.difference(start).inDays + 1).clamp(0, length);
  var done = 0, best = 0, run = 0;
  for (var i = 0; i < elapsed; i++) {
    if (days.contains(Fmt.isoDate(start.add(Duration(days: i))))) {
      done++;
      run++;
      best = math.max(best, run);
    } else if (i < elapsed - 1) {
      run = 0;
    }
  }
  return (done: done, elapsed: elapsed, best: best, current: run, finished: today.difference(start).inDays + 1 > length);
}

class ChallengesScreen extends ConsumerWidget {
  const ChallengesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final habits = asJsonList(ref.watch(getJson(habitsLong)).valueOrNull);
    final challenges = watchRecords(ref, 'challenge');
    return Scaffold(
      appBar: AppBar(title: const Text('Habits and challenges')),
      floatingActionButton: FloatingActionButton.extended(heroTag: null, onPressed: () => _start(context, ref, habits), icon: const Icon(Icons.emoji_events_outlined), label: const Text('Challenge')),
      body: AsyncView(challenges, onRetry: () => ref.invalidate(getJson(recordsPath('challenge'))), builder: (list) {
        final active = list.where((c) => !challengeStats(c, habits.where((h) => h.s('id') == c.data.s('habitId')).firstOrNull).finished).toList();
        final past = list.where((c) => !active.contains(c)).toList();
        return ListView(padding: Space.page.copyWith(bottom: 96), children: [
          Readable(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('A challenge is a habit done every day for 7, 30 or 90 days. Tick the day in Habits; the challenge keeps score, streaks and milestones.', style: context.text.bodySmall),
              const SizedBox(height: Space.sm),
              OutlinedButton.icon(
                onPressed: () => pushPage(context, const _HabitsPage()),
                icon: const Icon(Icons.check_circle_outline),
                label: Text(habits.isEmpty ? 'Set up your habits' : 'Tick off today in Habits (${habits.length})'),
              ),
              const SectionHeader('Active challenges'),
              if (active.isEmpty)
                EmptyState(icon: Icons.emoji_events_outlined, title: 'No challenge running', message: 'Pick a habit and commit to 7, 30 or 90 days.', compact: true, actionLabel: 'Start a challenge', onAction: () => _start(context, ref, habits))
              else
                for (final c in active) _ChallengeCard(challenge: c, habit: habits.where((h) => h.s('id') == c.data.s('habitId')).firstOrNull),
              if (past.isNotEmpty) ...[
                const SectionHeader('Finished'),
                for (final c in past) _ChallengeCard(challenge: c, habit: habits.where((h) => h.s('id') == c.data.s('habitId')).firstOrNull),
              ],
            ]),
          ),
        ]);
      }),
    );
  }

  Future<void> _start(BuildContext context, WidgetRef ref, List<Json> habits) async {
    if (habits.isEmpty) {
      toast(context, 'Add a habit first, then start a challenge for it.');
      pushPage(context, const _HabitsPage());
      return;
    }
    var habit = habits.first.s('id');
    var length = 30;
    await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('New challenge', style: ctx.text.titleLarge),
            const SizedBox(height: Space.md),
            Text('Habit', style: ctx.text.titleSmall),
            Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [for (final h in habits) ChoiceChip(label: Text(h.s('name')), selected: habit == h.s('id'), onSelected: (_) => setState(() => habit = h.s('id')))]),
            const SizedBox(height: Space.md),
            SegmentedButton<int>(
              segments: const [ButtonSegment(value: 7, label: Text('7 days')), ButtonSegment(value: 30, label: Text('30 days')), ButtonSegment(value: 90, label: Text('90 days'))],
              selected: {length},
              onSelectionChanged: (s) => setState(() => length = s.first),
            ),
            const SizedBox(height: Space.md),
            Text('Starts today, ends ${Fmt.dayLong(DateTime.now().add(Duration(days: length - 1)))}.', style: ctx.text.bodySmall),
            const SizedBox(height: Space.md),
            PrimaryButton(
              label: 'Start',
              onPressed: () async {
                final name = habits.firstWhere((h) => h.s('id') == habit).s('name');
                final ok = await guard(ctx, () => saveRecord(ref, kind: 'challenge', title: '$length days of $name', data: {'habitId': habit, 'length': length, 'start': Fmt.isoDate(DateTime.now())}));
                if (ok && ctx.mounted) Navigator.pop(ctx);
              },
            ),
          ]);
        }));
  }
}

class _HabitsPage extends ConsumerWidget {
  const _HabitsPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Reuse the habits screen; refresh the long history used for challenges when leaving.
    return PopScope(
      onPopInvokedWithResult: (_, _) => ref.invalidate(getJson(habitsLong)),
      child: const HabitsScreen(),
    );
  }
}

class _ChallengeCard extends ConsumerWidget {
  const _ChallengeCard({required this.challenge, required this.habit});
  final Json challenge;
  final Json? habit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = challengeStats(challenge, habit);
    final length = challenge.data.i('length', 30);
    final start = DateTime.tryParse(challenge.data.s('start')) ?? DateTime.now();
    final days = ((habit?['days'] as List?) ?? const []).cast<String>().toSet();
    final rate = s.elapsed == 0 ? 0.0 : s.done / s.elapsed;
    final milestones = [for (final p in const [0.25, 0.5, 0.75, 1.0]) (p, (length * p).round())];
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.sm),
      child: AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(challenge.s('title'), style: context.text.titleSmall)),
            PopupMenuButton<String>(
              tooltip: 'Challenge options',
              onSelected: (_) => confirmDelete(context, ref, challenge, what: 'this challenge'),
              itemBuilder: (_) => const [PopupMenuItem(value: 'delete', child: Text('Delete challenge'))],
            ),
          ]),
          if (habit == null) Text('The habit was deleted.', style: context.text.bodySmall),
          Text(
            s.finished
                ? 'Finished · ${s.done} of $length days (${(rate * 100).round()}%) · best streak ${s.best}'
                : 'Day ${s.elapsed} of $length · ${s.done} done · streak ${s.current} · best ${s.best}',
            style: context.text.bodySmall,
          ),
          const SizedBox(height: Space.sm),
          MeterBar(value: s.done / length, color: s.finished && s.done == length ? context.tones.success : null),
          const SizedBox(height: Space.sm),
          Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
            for (final (p, n) in milestones)
              StatusBadge(
                p == 1 ? 'All $n days' : '$n days',
                icon: s.done >= n ? Icons.emoji_events : Icons.emoji_events_outlined,
                tone: s.done >= n ? Tone.success : Tone.neutral,
                dense: true,
              ),
          ]),
          const SizedBox(height: Space.sm),
          Semantics(
            label: '${s.done} of $length days done',
            child: Wrap(spacing: 3, runSpacing: 3, children: [
              for (var i = 0; i < length; i++)
                Builder(builder: (context) {
                  final d = start.add(Duration(days: i));
                  final done = days.contains(Fmt.isoDate(d));
                  final future = d.isAfter(DateTime.now());
                  return Container(
                    width: length > 30 ? 9 : 14,
                    height: length > 30 ? 9 : 14,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(3),
                      color: done ? context.tones.success : future ? context.colors.surfaceContainer : context.colors.surfaceContainerHigh,
                      border: done || future ? null : Border.all(color: context.colors.outlineVariant),
                    ),
                  );
                }),
            ]),
          ),
        ]),
      ),
    );
  }
}
