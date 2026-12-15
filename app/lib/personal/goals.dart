import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../ui/components.dart';
import 'home.dart' show daysUntil;
import 'personal_screens.dart' show pushPage;
import 'records.dart';

/// Short- and long-term goals with milestones, deadlines and progress. Progress comes from ticked
/// milestones, or from a number (pages read, savings, GPA…) against a target.

const goalCategories = <(String, String, IconData)>[
  ('academic', 'Academic', Icons.school_outlined),
  ('career', 'Career', Icons.work_outline),
  ('health', 'Health', Icons.favorite_border),
  ('money', 'Money', Icons.savings_outlined),
  ('skills', 'Skills', Icons.psychology_outlined),
  ('personal', 'Personal', Icons.self_improvement),
];

(String, String, IconData) goalCategory(String c) => goalCategories.firstWhere((x) => x.$1 == c, orElse: () => goalCategories.last);

double goalProgress(Json g) {
  final d = g.data;
  if (d.b('done')) return 1;
  if (d.s('measure') == 'number') {
    final target = d.d('target');
    final start = d.d('start');
    if (target == start) return 0;
    return ((d.d('current') - start) / (target - start)).clamp(0, 1).toDouble();
  }
  final ms = d.l('milestones');
  if (ms.isEmpty) return 0;
  return ms.where((m) => m.b('done')).length / ms.length;
}

class GoalsScreen extends ConsumerStatefulWidget {
  const GoalsScreen({super.key, this.category});
  final String? category;

  @override
  ConsumerState<GoalsScreen> createState() => _GoalsState();
}

class _GoalsState extends ConsumerState<GoalsScreen> {
  late String? _category = widget.category;
  var _horizon = 'all';
  var _showDone = false;

  @override
  Widget build(BuildContext context) {
    return RecordListPage(
      title: _category == 'academic' ? 'Academic goals' : 'Goals',
      kind: 'goal',
      addLabel: 'Goal',
      emptyIcon: Icons.flag_outlined,
      empty: _category == 'academic'
          ? 'Set academic goals like "CGPA of 8.5 by the final year" or "Clear the Maths backlog", with milestones and a deadline.'
          : 'Set short-term and long-term goals with milestones, a deadline and a way to measure progress.',
      onAdd: (context, ref) => editGoal(context, ref, category: _category),
      filter: (g) =>
          (_category == null || g.data.s('category') == _category) &&
          (_horizon == 'all' || g.data.s('horizon', 'short') == _horizon) &&
          (_showDone || !g.data.b('done')),
      sort: (a, b) => (a.due ?? DateTime(9999)).compareTo(b.due ?? DateTime(9999)),
      header: (context, ref, all) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            Padding(padding: const EdgeInsets.only(right: 6), child: ChoiceChip(label: const Text('All'), selected: _category == null, onSelected: (_) => setState(() => _category = null))),
            for (final c in goalCategories)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(avatar: Icon(c.$3, size: 18), label: Text(c.$2), selected: _category == c.$1, onSelected: (_) => setState(() => _category = c.$1)),
              ),
          ]),
        ),
        const SizedBox(height: Space.sm),
        Row(children: [
          Expanded(
            child: SegmentedButton<String>(
              segments: const [ButtonSegment(value: 'all', label: Text('All')), ButtonSegment(value: 'short', label: Text('Short-term')), ButtonSegment(value: 'long', label: Text('Long-term'))],
              selected: {_horizon},
              onSelectionChanged: (s) => setState(() => _horizon = s.first),
            ),
          ),
        ]),
        Bleed(child: SwitchListTile(contentPadding: tileInset, title: Text('Show achieved (${all.where((g) => g.data.b('done')).length})'), value: _showDone, onChanged: (v) => setState(() => _showDone = v))),
      ]),
      itemBuilder: (context, ref, g) => GoalCard(goal: g),
    );
  }
}

class GoalCard extends StatelessWidget {
  const GoalCard({super.key, required this.goal, this.dense = false});
  final Json goal;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final d = goal.data;
    final p = goalProgress(goal);
    final cat = goalCategory(d.s('category'));
    final due = goal.due;
    final overdue = due != null && due.isBefore(DateTime.now()) && !d.b('done');
    final next = d.l('milestones').where((m) => !m.b('done')).firstOrNull;
    return AppCard(
      onTap: () => pushPage(context, GoalScreen(id: goal.s('id'))),
      child: Row(children: [
        ProgressRing(value: p, size: dense ? 40 : 52, stroke: dense ? 4 : 6, color: d.b('done') ? context.tones.success : null, center: Text('${(p * 100).round()}%', style: context.text.labelSmall)),
        const SizedBox(width: Space.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(goal.s('title'), style: context.text.titleSmall),
            Text(
              [
                cat.$2,
                d.s('horizon', 'short') == 'long' ? 'Long-term' : 'Short-term',
                if (d.b('done')) 'Achieved' else if (due != null) (overdue ? 'was due ${Fmt.day(due)}' : 'due ${daysUntil(due)}'),
              ].join(' · '),
              style: context.text.bodySmall?.copyWith(color: overdue ? context.tones.danger : null),
            ),
            if (!dense && next != null) Text('Next: ${next.s('title')}', style: context.text.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        ),
        if (overdue) Icon(Icons.schedule, color: context.tones.danger, semanticLabel: 'Overdue'),
        if (d.b('done')) Icon(Icons.emoji_events_outlined, color: context.tones.success, semanticLabel: 'Achieved'),
      ]),
    );
  }
}

class GoalScreen extends ConsumerWidget {
  const GoalScreen({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = (watchRecords(ref, 'goal').valueOrNull ?? const <Json>[]).where((x) => x.s('id') == id).firstOrNull;
    if (g == null) return Scaffold(appBar: AppBar(), body: const LoadingSkeleton(cards: 2));
    final d = g.data;
    final ms = [for (final m in d.l('milestones')) Map<String, dynamic>.from(m)];
    Future<void> save(Map<String, dynamic> data) => guard(context, () => saveRecord(ref, id: id, kind: 'goal', data: {...d, ...data}));
    final p = goalProgress(g);
    return Scaffold(
      appBar: AppBar(title: Text(g.s('title')), actions: [IconButton(tooltip: 'Edit goal', icon: const Icon(Icons.edit_outlined), onPressed: () => editGoal(context, ref, goal: g))]),
      body: ListView(padding: Space.page.copyWith(bottom: 96), children: [
        Readable(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: ProgressRing(value: p, size: 110, stroke: 10, color: d.b('done') ? context.tones.success : null, center: Text('${(p * 100).round()}%', style: context.text.headlineSmall))),
            const SizedBox(height: Space.md),
            if (d.s('why').isNotEmpty) Text(d.s('why'), style: context.text.bodyMedium, textAlign: TextAlign.center),
            if (g.due != null) Text('Deadline: ${Fmt.dayLong(g.due!)} (${daysUntil(g.due!)})', textAlign: TextAlign.center, style: context.text.bodySmall),
            const SizedBox(height: Space.md),
            if (d.s('measure') == 'number') ...[
              AppCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${fmt(d.d('current'))} of ${fmt(d.d('target'))} ${d.s('unit')}', style: context.text.titleMedium),
                  const SizedBox(height: Space.sm),
                  MeterBar(value: p),
                  const SizedBox(height: Space.sm),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final c = TextEditingController(text: fmt(d.d('current')));
                      final v = await showDialog<double>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Update progress'),
                          content: numberField(c, 'Now at (${d.s('unit')})'),
                          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, double.tryParse(c.text.trim())), child: const Text('Save'))],
                        ),
                      );
                      if (v != null) {
                        final reached = d.d('target') >= d.d('start') ? v >= d.d('target') : v <= d.d('target');
                        await save({'current': v, if (reached) 'done': true, 'history': [...(d['history'] as List? ?? const []), {'date': Fmt.isoDate(DateTime.now()), 'value': v}]});
                      }
                    },
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Update progress'),
                  ),
                ]),
              ),
            ],
            SectionHeader('Milestones', actionLabel: 'Add', onAction: () async {
              final c = TextEditingController();
              final t = await showDialog<String>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('New milestone'),
                  content: TextField(controller: c, autofocus: true, decoration: const InputDecoration(hintText: 'e.g. Finish chapter 4')),
                  actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Add'))],
                ),
              );
              if (t != null && t.isNotEmpty) await save({'milestones': [...ms, {'title': t, 'done': false}]});
            }),
            if (ms.isEmpty)
              const EmptyState(icon: Icons.linear_scale, title: 'No milestones', message: 'Break the goal into steps you can tick off.', compact: true)
            else
              for (final (i, m) in ms.indexed)
                Bleed(child: CheckboxListTile(
                  contentPadding: tileInset,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: m['done'] == true,
                  title: Text('${m['title']}'),
                  subtitle: m['doneOn'] == null ? null : Text('Done ${m['doneOn']}'),
                  secondary: IconButton(tooltip: 'Remove milestone', icon: const Icon(Icons.close), onPressed: () => save({'milestones': [...ms]..removeAt(i)})),
                  onChanged: (v) {
                    haptic(ref);
                    final next = [...ms];
                    next[i] = {...m, 'done': v, 'doneOn': v == true ? Fmt.isoDate(DateTime.now()) : null};
                    final all = next.every((x) => x['done'] == true) && d.s('measure') != 'number';
                    save({'milestones': next, if (all) 'done': true});
                    if (all) toast(context, 'Goal achieved! 🎉');
                  },
                )),
            const SizedBox(height: Space.lg),
            d.b('done')
                ? OutlinedButton.icon(onPressed: () => save({'done': false}), icon: const Icon(Icons.undo), label: const Text('Not achieved yet'))
                : FilledButton.tonalIcon(onPressed: () => save({'done': true, 'achievedOn': Fmt.isoDate(DateTime.now())}), icon: const Icon(Icons.emoji_events_outlined), label: const Text('Mark as achieved')),
          ]),
        ),
      ]),
    );
  }
}

String fmt(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

Future<void> editGoal(BuildContext context, WidgetRef ref, {Json? goal, String? category}) async {
  final d = goal?.data ?? const <String, dynamic>{};
  final title = TextEditingController(text: goal?.s('title'));
  final why = TextEditingController(text: d.s('why'));
  final unit = TextEditingController(text: d.s('unit'));
  final start = TextEditingController(text: d['start'] == null ? '0' : fmt(d.d('start')));
  final target = TextEditingController(text: d['target'] == null ? '' : fmt(d.d('target')));
  var cat = d.s('category', category ?? 'personal');
  var horizon = d.s('horizon', 'short');
  var measure = d.s('measure', 'milestones');
  DateTime? due = goal?.due;
  await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(goal == null ? 'New goal' : 'Edit goal', style: ctx.text.titleLarge),
          const SizedBox(height: Space.md),
          TextField(controller: title, autofocus: goal == null, decoration: const InputDecoration(labelText: 'Goal', hintText: 'e.g. Reach a CGPA of 8.5'), textCapitalization: TextCapitalization.sentences),
          const SizedBox(height: Space.md),
          TextField(controller: why, decoration: const InputDecoration(labelText: 'Why it matters (optional)'), maxLines: 3, minLines: 1),
          const SizedBox(height: Space.md),
          Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
            for (final c in goalCategories) ChoiceChip(avatar: Icon(c.$3, size: 18), label: Text(c.$2), selected: cat == c.$1, onSelected: (_) => setState(() => cat = c.$1)),
          ]),
          const SizedBox(height: Space.md),
          SegmentedButton<String>(
            segments: const [ButtonSegment(value: 'short', label: Text('Short-term')), ButtonSegment(value: 'long', label: Text('Long-term'))],
            selected: {horizon},
            onSelectionChanged: (s) => setState(() => horizon = s.first),
          ),
          const SizedBox(height: Space.md),
          SegmentedButton<String>(
            segments: const [ButtonSegment(value: 'milestones', label: Text('Milestones')), ButtonSegment(value: 'number', label: Text('A number'))],
            selected: {measure},
            onSelectionChanged: (s) => setState(() => measure = s.first),
          ),
          if (measure == 'number') ...[
            const SizedBox(height: Space.md),
            Row(children: [
              Expanded(child: numberField(start, 'Starting at')),
              const SizedBox(width: Space.md),
              Expanded(child: numberField(target, 'Target')),
              const SizedBox(width: Space.md),
              Expanded(child: TextField(controller: unit, decoration: const InputDecoration(labelText: 'Unit', hintText: 'pages, kg, ₹'))),
            ]),
          ],
          Bleed(child: ListTile(
            contentPadding: tileInset,
            leading: const Icon(Icons.event_outlined),
            title: Text(due == null ? 'No deadline' : Fmt.dayLong(due!)),
            subtitle: const Text('Deadline (optional)'),
            trailing: due == null ? null : IconButton(tooltip: 'Clear deadline', icon: const Icon(Icons.close), onPressed: () => setState(() => due = null)),
            onTap: () async {
              final now = DateTime.now();
              final p = await showDatePicker(context: ctx, initialDate: due ?? now.add(const Duration(days: 30)), firstDate: DateTime(now.year - 1), lastDate: DateTime(now.year + 15));
              if (p != null) setState(() => due = p);
            },
          )),
          const SizedBox(height: Space.md),
          PrimaryButton(
            label: 'Save',
            onPressed: () async {
              if (title.text.trim().isEmpty) return toast(ctx, 'Name the goal.');
              if (measure == 'number' && double.tryParse(target.text.trim()) == null) return toast(ctx, 'Give a target number.');
              final s = double.tryParse(start.text.trim()) ?? 0;
              final ok = await guard(
                ctx,
                () => saveRecord(ref, id: goal?.s('id'), kind: 'goal', title: title.text.trim(), dueAt: due == null ? null : DateTime(due!.year, due!.month, due!.day, 23, 59), clearDue: due == null, data: {
                  ...d,
                  'why': why.text.trim(),
                  'category': cat,
                  'horizon': horizon,
                  'measure': measure,
                  if (measure == 'number') ...{'start': s, 'target': double.parse(target.text.trim()), 'unit': unit.text.trim(), 'current': d['current'] ?? s},
                  'milestones': d['milestones'] ?? const [],
                }),
              );
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
          if (goal != null)
            TextButton(
              onPressed: () async {
                if (await confirmDelete(ctx, ref, goal, what: 'this goal') && ctx.mounted) {
                  Navigator.pop(ctx);
                  Navigator.pop(context);
                }
              },
              child: Text('Delete goal', style: TextStyle(color: ctx.colors.error)),
            ),
        ]);
      }));
}

/// Home and Learn widget: goals still in progress, closest deadline first.
class GoalsWidget extends ConsumerWidget {
  const GoalsWidget({super.key, this.category, this.compact = false});
  final String? category;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goals = (watchRecords(ref, 'goal').valueOrNull ?? const <Json>[]).where((g) => !g.data.b('done') && (category == null || g.data.s('category') == category)).toList()
      ..sort((a, b) => (a.due ?? DateTime(9999)).compareTo(b.due ?? DateTime(9999)));
    final title = category == 'academic' ? 'Academic goals' : 'Goals in progress';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (compact)
        Row(children: [
          Expanded(child: Text(title, style: context.text.titleSmall)),
          TextButton(onPressed: () => pushPage(context, GoalsScreen(category: category)), child: Text(goals.isEmpty ? 'Set one' : 'All')),
        ])
      else
        SectionHeader(title, actionLabel: 'All goals', onAction: () => pushPage(context, GoalsScreen(category: category))),
      if (goals.isEmpty)
        compact
            ? Text('No ${category == 'academic' ? 'academic ' : ''}goals yet.', style: context.text.bodySmall)
            : EmptyState(icon: Icons.flag_outlined, title: 'No goals yet', message: 'Something to aim for this month, or this year.', compact: true, actionLabel: 'Set a goal', onAction: () => editGoal(context, ref, category: category))
      else
        for (final g in goals.take(3)) Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: GoalCard(goal: g, dense: true)),
    ]);
  }
}
