import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../ui/components.dart';

/// Small daily habits with a weekly target and a seven-day check grid.
class HabitsScreen extends ConsumerWidget {
  const HabitsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final habits = ref.watch(getJson('/me/habits'));
    final today = DateUtils.dateOnly(DateTime.now());
    final week = [for (var i = 6; i >= 0; i--) today.subtract(Duration(days: i))];
    return Scaffold(
      appBar: AppBar(title: const Text('Habits')),
      floatingActionButton: FloatingActionButton.extended(heroTag: null, onPressed: () => _add(context, ref), icon: const Icon(Icons.add), label: const Text('Habit')),
      body: AsyncView(habits, onRetry: () => ref.invalidate(getJson('/me/habits')), builder: (raw) {
        final list = asJsonList(raw);
        if (list.isEmpty) {
          return EmptyState(icon: Icons.check_circle_outline, title: 'No habits yet', message: 'Small and regular beats big and rare.', actionLabel: 'Add one', onAction: () => _add(context, ref));
        }
        return ListView(padding: Space.page.copyWith(bottom: 96), children: [
          Readable(
            child: Column(children: [
              for (final h in list)
                Builder(builder: (context) {
                  final days = ((h['days'] as List?) ?? const []).cast<String>().toSet();
                  final thisWeek = week.where((d) => days.contains(Fmt.isoDate(d))).length;
                  var streak = 0;
                  for (var d = today; days.contains(Fmt.isoDate(d)); d = d.subtract(const Duration(days: 1))) {
                    streak++;
                  }
                  final target = h.i('targetPerWeek', 7);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: Space.md),
                    child: AppCard(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(child: Text(h.s('name'), style: context.text.titleMedium)),
                          if (streak > 1) StatusBadge('$streak-day streak', icon: Icons.local_fire_department_outlined, tone: Tone.warning, dense: true),
                          PopupMenuButton<String>(
                            onSelected: (_) async {
                              if (await confirm(context, title: 'Delete "${h.s('name')}"?', action: 'Delete', destructive: true) && context.mounted) {
                                await guard(context, () => ref.act((api) => api.delete('/me/habits/${h.s('id')}'), refresh: ['/me/habits', '/me/habits?days=400']));
                              }
                            },
                            itemBuilder: (_) => const [PopupMenuItem(value: 'delete', child: Text('Delete'))],
                          ),
                        ]),
                        Text('$thisWeek of $target this week', style: context.text.bodySmall),
                        const SizedBox(height: Space.sm),
                        MeterBar(value: (thisWeek / target).clamp(0, 1), color: thisWeek >= target ? context.tones.success : context.colors.primary, height: 6),
                        const SizedBox(height: Space.md),
                        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                          for (final d in week)
                            Builder(builder: (context) {
                              final done = days.contains(Fmt.isoDate(d));
                              return Semantics(
                                button: true,
                                checked: done,
                                label: '${Fmt.day(d)} ${done ? 'done' : 'not done'}',
                                child: InkWell(
                                  customBorder: const CircleBorder(),
                                  onTap: () {
                                    haptic(ref);
                                    guard(context, () => ref.act((api) => api.post('/me/habits/${h.s('id')}/toggle', {'day': Fmt.isoDate(d)}), refresh: ['/me/habits', '/me/habits?days=400']));
                                  },
                                  child: Column(children: [
                                    Text(Fmt.weekdayShort(d.weekday).substring(0, 1), style: context.text.labelSmall),
                                    const SizedBox(height: 4),
                                    AnimatedContainer(
                                      duration: const Duration(milliseconds: 200),
                                      width: 34,
                                      height: 34,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: done ? context.tones.success : Colors.transparent,
                                        border: Border.all(color: done ? context.tones.success : context.colors.outlineVariant, width: DateUtils.isSameDay(d, today) ? 2 : 1),
                                      ),
                                      child: done ? const Icon(Icons.check, size: 18, color: Colors.white) : null,
                                    ),
                                  ]),
                                ),
                              );
                            }),
                        ]),
                      ]),
                    ),
                  );
                }),
            ]),
          ),
        ]);
      }),
    );
  }

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final name = TextEditingController();
    var target = 5;
    await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('New habit', style: ctx.text.titleLarge),
            const SizedBox(height: Space.md),
            TextField(controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'Habit', hintText: 'e.g. Review today\'s lecture notes')),
            const SizedBox(height: Space.md),
            Text('$target days a week', style: ctx.text.titleSmall),
            Slider(value: target.toDouble(), min: 1, max: 7, divisions: 6, label: '$target', onChanged: (v) => set(() => target = v.round())),
            const SizedBox(height: Space.md),
            PrimaryButton(
              label: 'Add habit',
              onPressed: () async {
                final ok = await guard(ctx, () => ref.act((api) => api.post('/me/habits', {'name': name.text.trim(), 'targetPerWeek': target}), refresh: ['/me/habits', '/me/habits?days=400']));
                if (ok && ctx.mounted) Navigator.pop(ctx);
              },
            ),
          ]);
        }));
  }
}
