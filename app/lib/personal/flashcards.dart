import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/theme.dart';
import '../ui/components.dart';
import 'personal_screens.dart' show pushPage;
import 'records.dart';

/// Flashcard decks with spaced repetition (the SM-2 method): each answer you rate sets when the card
/// comes back. Cards are records of kind "card" linked to their deck.

List<Json> cardsDue(List<Json> cards) {
  final now = DateTime.now();
  return cards.where((c) => c.due == null || !c.due!.isAfter(now)).toList();
}

/// Next schedule for a card after an answer rated 0 (again), 1 (hard), 2 (good) or 3 (easy).
({double ease, int interval, int reps, DateTime due}) schedule(Json data, int rating) {
  var ease = data.d('ease', 2.5);
  var interval = data.i('interval');
  var reps = data.i('reps');
  if (rating == 0) {
    reps = 0;
    interval = 0;
    ease = math.max(1.3, ease - 0.2);
    return (ease: ease, interval: 0, reps: 0, due: DateTime.now().add(const Duration(minutes: 10)));
  }
  final q = [0, 3, 4, 5][rating];
  ease = math.max(1.3, ease + (0.1 - (5 - q) * (0.08 + (5 - q) * 0.02)));
  reps++;
  interval = reps == 1 ? 1 : reps == 2 ? (rating == 3 ? 4 : 3) : (interval * ease * (rating == 1 ? 0.8 : rating == 3 ? 1.3 : 1)).round();
  interval = interval.clamp(1, 3650);
  final today = DateTime.now();
  return (ease: ease, interval: interval, reps: reps, due: DateTime(today.year, today.month, today.day, 4).add(Duration(days: interval)));
}

String intervalLabel(Json data, int rating) {
  final s = schedule(data, rating);
  if (rating == 0) return '10 min';
  return s.interval < 30 ? '${s.interval}d' : s.interval < 365 ? '${(s.interval / 30).round()}mo' : '${(s.interval / 365).toStringAsFixed(1)}y';
}

class DecksScreen extends ConsumerWidget {
  const DecksScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cards = watchRecords(ref, 'card').valueOrNull ?? const <Json>[];
    return RecordListPage(
      title: 'Flashcards',
      kind: 'deck',
      addLabel: 'Deck',
      emptyIcon: Icons.style_outlined,
      empty: 'Make a deck for a subject, add question-and-answer cards, and review the ones that are due each day. Cards you know well come back less often.',
      onAdd: (context, ref) => editDeck(context, ref),
      header: (context, ref, decks) {
        final due = cardsDue(cards).length;
        if (decks.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: Space.md),
          child: Text(due == 0 ? 'All caught up. ${cards.length} cards in ${decks.length} decks.' : '$due cards due across your decks.', style: context.text.bodyMedium),
        );
      },
      itemBuilder: (context, ref, deck) {
        final mine = cards.where((c) => c.s('refId') == deck.s('id')).toList();
        final due = cardsDue(mine).length;
        final learned = mine.where((c) => c.data.i('interval') >= 21).length;
        return AppCard(
          onTap: () => pushPage(context, DeckScreen(deck: deck)),
          child: Row(children: [
            IconTile(Icons.style_outlined, color: parseColor(deck.data.s('color')) ?? context.colors.primary),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(deck.s('title'), style: context.text.titleSmall),
                Text('${mine.length} cards · $learned well known', style: context.text.bodySmall),
              ]),
            ),
            if (due > 0) FilledButton.tonal(onPressed: () => pushPage(context, ReviewScreen(deck: deck)), child: Text('Review $due')),
          ]),
        );
      },
    );
  }
}

Color? parseColor(String hex) {
  final v = int.tryParse(hex.replaceFirst('#', ''), radix: 16);
  return v == null ? null : Color(0xFF000000 | v);
}

Future<void> editDeck(BuildContext context, WidgetRef ref, [Json? deck]) async {
  final name = TextEditingController(text: deck?.s('title'));
  final about = TextEditingController(text: deck?.data.s('about'));
  await showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(deck == null ? 'New deck' : 'Edit deck', style: ctx.text.titleLarge),
        const SizedBox(height: Space.md),
        TextField(controller: name, autofocus: deck == null, decoration: const InputDecoration(labelText: 'Deck name', hintText: 'e.g. Organic chemistry reactions'), textCapitalization: TextCapitalization.sentences),
        const SizedBox(height: Space.md),
        TextField(controller: about, decoration: const InputDecoration(labelText: 'About (optional)')),
        const SizedBox(height: Space.md),
        PrimaryButton(
          label: 'Save',
          onPressed: () async {
            if (name.text.trim().isEmpty) return toast(ctx, 'Give the deck a name.');
            final ok = await guard(ctx, () => saveRecord(ref, id: deck?.s('id'), kind: 'deck', title: name.text.trim(), data: {...?deck?.data, 'about': about.text.trim()}));
            if (ok && ctx.mounted) Navigator.pop(ctx);
          },
        ),
        if (deck != null)
          TextButton(
            onPressed: () async {
              if (await confirmDelete(ctx, ref, deck, what: 'this deck', note: 'Its cards are deleted too.', refresh: [recordsPath('card')]) && ctx.mounted) {
                Navigator.pop(ctx);
                Navigator.pop(context);
              }
            },
            child: Text('Delete deck', style: TextStyle(color: ctx.colors.error)),
          ),
      ]));
}

class DeckScreen extends ConsumerWidget {
  const DeckScreen({super.key, required this.deck});
  final Json deck;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cards = (watchRecords(ref, 'card').valueOrNull ?? const <Json>[]).where((c) => c.s('refId') == deck.s('id')).toList();
    final due = cardsDue(cards);
    return Scaffold(
      appBar: AppBar(title: Text(deck.s('title')), actions: [IconButton(tooltip: 'Edit deck', icon: const Icon(Icons.edit_outlined), onPressed: () => editDeck(context, ref, deck))]),
      floatingActionButton: FloatingActionButton.extended(heroTag: null, onPressed: () => editCard(context, ref, deck), icon: const Icon(Icons.add), label: const Text('Card')),
      body: ListView(padding: Space.page.copyWith(bottom: 96), children: [
        Readable(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            PrimaryButton(
              label: due.isEmpty ? 'Nothing due — practise anyway' : 'Review ${due.length} due',
              icon: Icons.play_arrow,
              onPressed: cards.isEmpty ? null : () async => pushPage(context, ReviewScreen(deck: deck, all: due.isEmpty)),
            ),
            const SizedBox(height: Space.sm),
            OutlinedButton.icon(onPressed: () => bulkAdd(context, ref, deck), icon: const Icon(Icons.playlist_add), label: const Text('Add many at once')),
            const SizedBox(height: Space.md),
            if (cards.isEmpty)
              EmptyState(icon: Icons.style_outlined, title: 'No cards yet', message: 'Put a question or term on the front and the answer on the back.', actionLabel: 'Add a card', onAction: () => editCard(context, ref, deck))
            else
              for (final c in cards)
                Bleed(child: ListTile(
                  contentPadding: tileInset,
                  title: Text(c.data.s('front'), maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(c.data.s('back'), maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Text(c.due == null || !c.due!.isAfter(DateTime.now()) ? 'Due' : 'in ${c.due!.difference(DateTime.now()).inDays + 1}d', style: context.text.labelMedium),
                  onTap: () => editCard(context, ref, deck, c),
                )),
          ]),
        ),
      ]),
    );
  }
}

Future<void> editCard(BuildContext context, WidgetRef ref, Json deck, [Json? card]) async {
  final front = TextEditingController(text: card?.data.s('front'));
  final back = TextEditingController(text: card?.data.s('back'));
  await showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(card == null ? 'New card' : 'Edit card', style: ctx.text.titleLarge),
        const SizedBox(height: Space.md),
        TextField(controller: front, autofocus: card == null, decoration: const InputDecoration(labelText: 'Front', hintText: 'Question or term'), minLines: 2, maxLines: 6),
        const SizedBox(height: Space.md),
        TextField(controller: back, decoration: const InputDecoration(labelText: 'Back', hintText: 'Answer'), minLines: 2, maxLines: 8),
        const SizedBox(height: Space.md),
        PrimaryButton(
          label: card == null ? 'Add and next' : 'Save',
          onPressed: () async {
            if (front.text.trim().isEmpty || back.text.trim().isEmpty) return toast(ctx, 'Fill in both sides.');
            final ok = await guard(
              ctx,
              () => saveRecord(ref, id: card?.s('id'), kind: 'card', title: front.text.trim(), refId: deck.s('id'), data: {...?card?.data, 'front': front.text.trim(), 'back': back.text.trim()}),
            );
            if (!ok || !ctx.mounted) return;
            if (card == null) {
              front.clear();
              back.clear();
              toast(ctx, 'Card added');
            } else {
              Navigator.pop(ctx);
            }
          },
        ),
        if (card != null)
          TextButton(
            onPressed: () async {
              if (await confirmDelete(ctx, ref, card, what: 'this card') && ctx.mounted) Navigator.pop(ctx);
            },
            child: Text('Delete card', style: TextStyle(color: ctx.colors.error)),
          ),
      ]));
}

/// Paste lines of "front | back" (or tab-separated, as copied from a spreadsheet).
Future<void> bulkAdd(BuildContext context, WidgetRef ref, Json deck) async {
  final text = TextEditingController();
  await showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Add many cards', style: ctx.text.titleLarge),
        Text('One card per line, front and back split by | or a tab.', style: ctx.text.bodySmall),
        const SizedBox(height: Space.md),
        TextField(controller: text, decoration: const InputDecoration(hintText: 'Mitochondria | Powerhouse of the cell'), minLines: 6, maxLines: 14),
        const SizedBox(height: Space.md),
        PrimaryButton(
          label: 'Add cards',
          onPressed: () async {
            final pairs = [
              for (final l in text.text.split('\n'))
                if (l.contains('|') || l.contains('\t'))
                  l.split(RegExp(r'\||\t')).map((p) => p.trim()).toList(),
            ].where((p) => p.length >= 2 && p[0].isNotEmpty && p[1].isNotEmpty).toList();
            if (pairs.isEmpty) return toast(ctx, 'No lines with a | or tab found.');
            final ok = await guard(ctx, () async {
              for (final p in pairs) {
                await saveRecord(ref, kind: 'card', title: p[0], refId: deck.s('id'), data: {'front': p[0], 'back': p.sublist(1).join(' | ')});
              }
            });
            if (ok && ctx.mounted) {
              Navigator.pop(ctx);
              toast(context, 'Added ${pairs.length} cards');
            }
          },
        ),
      ]));
}

class ReviewScreen extends ConsumerStatefulWidget {
  const ReviewScreen({super.key, required this.deck, this.all = false});
  final Json deck;
  final bool all;

  @override
  ConsumerState<ReviewScreen> createState() => _ReviewState();
}

class _ReviewState extends ConsumerState<ReviewScreen> {
  List<Json>? _queue;
  var _shown = false;
  var _done = 0;
  var _again = 0;
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Future<void> _rate(int r) async {
    final card = _queue!.first;
    final s = schedule(card.data, r);
    haptic(ref);
    setState(() {
      _queue!.removeAt(0);
      if (r == 0) {
        _queue!.add(card);
        _again++;
      } else {
        _done++;
      }
      _shown = false;
    });
    await guard(context, () => saveRecord(ref, id: card.s('id'), kind: 'card', refId: widget.deck.s('id'), dueAt: s.due, data: {...card.data, 'ease': s.ease, 'interval': s.interval, 'reps': s.reps, 'lastReviewed': DateTime.now().toIso8601String()}));
  }

  @override
  Widget build(BuildContext context) {
    final cards = (watchRecords(ref, 'card').valueOrNull ?? const <Json>[]).where((c) => c.s('refId') == widget.deck.s('id')).toList();
    _queue ??= cards.isEmpty ? null : ((widget.all ? [...cards] : cardsDue(cards))..shuffle());
    final q = _queue;
    return Scaffold(
      appBar: AppBar(title: Text(widget.deck.s('title'))),
      body: q == null
          ? const LoadingSkeleton(cards: 1)
          : q.isEmpty
              ? EmptyState(
                  icon: Icons.celebration_outlined,
                  title: 'Session done',
                  message: '$_done reviewed${_again > 0 ? ', $_again needed another go' : ''}. Cards come back when they are due.',
                  actionLabel: 'Back to deck',
                  onAction: () => Navigator.pop(context),
                )
              : KeyboardListener(
                  focusNode: _focus,
                  autofocus: true,
                  onKeyEvent: (e) {
                    if (e is! KeyDownEvent) return;
                    if (!_shown && (e.logicalKey == LogicalKeyboardKey.space || e.logicalKey == LogicalKeyboardKey.enter)) setState(() => _shown = true);
                    if (_shown) {
                      final k = {LogicalKeyboardKey.digit1: 0, LogicalKeyboardKey.digit2: 1, LogicalKeyboardKey.digit3: 2, LogicalKeyboardKey.digit4: 3}[e.logicalKey];
                      if (k != null) _rate(k);
                    }
                  },
                  child: Padding(
                    padding: Space.page,
                    child: Readable(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        LinearProgressIndicator(value: (_done) / (_done + q.length), semanticsLabel: '$_done of ${_done + q.length} done'),
                        const SizedBox(height: Space.sm),
                        Text('${q.length} left', style: context.text.labelMedium, textAlign: TextAlign.end),
                        Expanded(
                          child: GestureDetector(
                            onTap: () => setState(() => _shown = true),
                            child: AppCard(
                              child: Center(
                                child: SingleChildScrollView(
                                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                                    Text(q.first.data.s('front'), style: context.text.headlineSmall, textAlign: TextAlign.center),
                                    if (_shown) ...[
                                      const Divider(height: Space.xl * 2),
                                      Text(q.first.data.s('back'), style: context.text.titleMedium, textAlign: TextAlign.center),
                                    ],
                                  ]),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: Space.md),
                        if (!_shown)
                          PrimaryButton(label: 'Show answer', onPressed: () async => setState(() => _shown = true))
                        else
                          Row(children: [
                            for (final (i, l) in const ['Again', 'Hard', 'Good', 'Easy'].indexed) ...[
                              if (i > 0) const SizedBox(width: Space.xs),
                              Expanded(
                                child: SizedBox(
                                  height: 56,
                                  child: FilledButton.tonal(
                                    onPressed: () => _rate(i),
                                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [Text(l), Text(intervalLabel(q.first.data, i), style: context.text.labelSmall)]),
                                  ),
                                ),
                              ),
                            ],
                          ]),
                        const SizedBox(height: Space.md),
                      ]),
                    ),
                  ),
                ),
    );
  }
}

/// Home widget.
class CardsDueWidget extends ConsumerWidget {
  const CardsDueWidget({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cards = watchRecords(ref, 'card').valueOrNull ?? const <Json>[];
    final decks = watchRecords(ref, 'deck').valueOrNull ?? const <Json>[];
    final due = cardsDue(cards).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader('Flashcards due', actionLabel: 'Decks', onAction: () => pushPage(context, const DecksScreen())),
      AppCard(
        onTap: () => pushPage(context, const DecksScreen()),
        child: Row(children: [
          IconTile(Icons.style_outlined, color: due > 0 ? context.tones.warning : context.tones.success),
          const SizedBox(width: Space.md),
          Expanded(
            child: Text(
              decks.isEmpty ? 'Make a deck to start spaced repetition.' : due == 0 ? 'All caught up for today.' : '$due card${due == 1 ? '' : 's'} to review today.',
              style: context.text.bodyMedium,
            ),
          ),
          const Icon(Icons.chevron_right),
        ]),
      ),
    ]);
  }
}
