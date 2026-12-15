import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../ui/components.dart';
import 'personal_screens.dart' show pushPage;
import 'records.dart';

/// Practice exams built from the person's own question bank: pick topics, a number of questions and a
/// time limit; flag questions while answering; then review every mistake. Wrong answers can go
/// straight into the mistake notebook.
///
/// A question ("question" record) has: text, type (choice | short), options, answer (option index or
/// text), explanation, topic. An attempt ("attempt" record) keeps the score and each answer.

class PracticeScreen extends ConsumerStatefulWidget {
  const PracticeScreen({super.key});

  @override
  ConsumerState<PracticeScreen> createState() => _PracticeState();
}

class _PracticeState extends ConsumerState<PracticeScreen> {
  var _tab = 0;

  @override
  Widget build(BuildContext context) {
    final questions = watchRecords(ref, 'question');
    final attempts = watchRecords(ref, 'attempt').valueOrNull ?? const <Json>[];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Practice exams'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: SegmentedButton<int>(
              segments: const [ButtonSegment(value: 0, label: Text('Start')), ButtonSegment(value: 1, label: Text('Questions')), ButtonSegment(value: 2, label: Text('History'))],
              selected: {_tab},
              onSelectionChanged: (s) => setState(() => _tab = s.first),
            ),
          ),
        ),
      ),
      floatingActionButton: _tab == 1 ? FloatingActionButton.extended(heroTag: null, onPressed: () => editQuestion(context, ref), icon: const Icon(Icons.add), label: const Text('Question')) : null,
      body: AsyncView(questions, onRetry: () => ref.invalidate(getJson(recordsPath('question'))), builder: (qs) {
        return ListView(padding: Space.page.copyWith(bottom: 96), children: [
          Readable(child: switch (_tab) {
            0 => _Start(questions: qs, onAdd: () => setState(() => _tab = 1)),
            1 => _Bank(questions: qs),
            _ => _History(attempts: attempts),
          }),
        ]);
      }),
    );
  }
}

List<String> topicsOf(List<Json> qs) => {for (final q in qs) if (q.data.s('topic').trim().isNotEmpty) q.data.s('topic').trim()}.toList()..sort();

class _Start extends ConsumerStatefulWidget {
  const _Start({required this.questions, required this.onAdd});
  final List<Json> questions;
  final VoidCallback onAdd;

  @override
  ConsumerState<_Start> createState() => _StartState();
}

class _StartState extends ConsumerState<_Start> {
  final _topics = <String>{};
  var _count = 10;
  var _minutes = 15;
  var _shuffle = true;

  @override
  Widget build(BuildContext context) {
    final qs = widget.questions;
    if (qs.isEmpty) {
      return EmptyState(
        icon: Icons.quiz_outlined,
        title: 'Build your question bank',
        message: 'Add questions you want to be tested on: multiple choice or short answer, with an explanation. Then run timed practice exams from them.',
        actionLabel: 'Add questions',
        onAction: widget.onAdd,
      );
    }
    final topics = topicsOf(qs);
    final pool = qs.where((q) => _topics.isEmpty || _topics.contains(q.data.s('topic').trim())).toList();
    final n = math.min(_count, pool.length);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (topics.isNotEmpty) ...[
        Text('Topics', style: context.text.titleSmall),
        const SizedBox(height: Space.xs),
        Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
          FilterChip(label: const Text('All'), selected: _topics.isEmpty, onSelected: (_) => setState(_topics.clear)),
          for (final t in topics) FilterChip(label: Text(t), selected: _topics.contains(t), onSelected: (v) => setState(() => v ? _topics.add(t) : _topics.remove(t))),
        ]),
        const SizedBox(height: Space.md),
      ],
      Text('Questions: $n of ${pool.length}', style: context.text.titleSmall),
      Slider(value: _count.toDouble().clamp(1, math.max(1, pool.length).toDouble()), min: 1, max: math.max(1, pool.length).toDouble(), divisions: math.max(1, pool.length - 1), label: '$n', onChanged: (v) => setState(() => _count = v.round())),
      Text(_minutes == 0 ? 'No time limit' : 'Time limit: $_minutes min', style: context.text.titleSmall),
      Slider(value: _minutes.toDouble(), max: 180, divisions: 36, label: _minutes == 0 ? 'None' : '$_minutes min', onChanged: (v) => setState(() => _minutes = v.round())),
      Bleed(child: SwitchListTile(contentPadding: tileInset, title: const Text('Shuffle questions'), value: _shuffle, onChanged: (v) => setState(() => _shuffle = v))),
      const SizedBox(height: Space.md),
      PrimaryButton(
        label: 'Start exam',
        icon: Icons.play_arrow,
        onPressed: pool.isEmpty
            ? null
            : () async {
                final pick = [...pool];
                if (_shuffle) pick.shuffle();
                pushPage(context, ExamScreen(questions: pick.take(n).toList(), minutes: _minutes, topics: _topics.toList()));
              },
      ),
    ]);
  }
}

class _Bank extends ConsumerWidget {
  const _Bank({required this.questions});
  final List<Json> questions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (questions.isEmpty) {
      return EmptyState(icon: Icons.help_outline, title: 'No questions yet', message: 'Questions you add are only for you.', actionLabel: 'Add a question', onAction: () => editQuestion(context, ref));
    }
    final byTopic = <String, List<Json>>{};
    for (final q in questions) {
      byTopic.putIfAbsent(q.data.s('topic').trim().isEmpty ? 'No topic' : q.data.s('topic').trim(), () => []).add(q);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final e in byTopic.entries) ...[
        SectionHeader('${e.key} (${e.value.length})'),
        for (final q in e.value)
          Bleed(child: ListTile(
            contentPadding: tileInset,
            leading: Icon(q.data.s('type') == 'short' ? Icons.short_text : Icons.radio_button_checked),
            title: Text(q.data.s('text'), maxLines: 2, overflow: TextOverflow.ellipsis),
            onTap: () => editQuestion(context, ref, q),
          )),
      ],
    ]);
  }
}

class _History extends StatelessWidget {
  const _History({required this.attempts});
  final List<Json> attempts;

  @override
  Widget build(BuildContext context) {
    if (attempts.isEmpty) return const EmptyState(icon: Icons.history, title: 'No exams taken yet', message: 'Your scores and time taken show here.');
    return Column(children: [
      for (final a in attempts)
        Bleed(child: ListTile(
          contentPadding: tileInset,
          leading: ProgressRing(value: a.data.d('percent') / 100, size: 40, stroke: 4, center: Text('${a.data.d('percent').round()}', style: context.text.labelSmall)),
          title: Text('${a.data.i('correct')} of ${a.data.i('total')} correct'),
          subtitle: Text([
            if (a.t('createdAt') != null) Fmt.dayLong(a.t('createdAt')!),
            '${(a.data.i('seconds') / 60).ceil()} min',
            if (a.data.l('topics').isNotEmpty || (a.data['topics'] as List?)?.isNotEmpty == true) (a.data['topics'] as List).join(', '),
          ].join(' · ')),
        )),
    ]);
  }
}

Future<void> editQuestion(BuildContext context, WidgetRef ref, [Json? q]) async {
  final d = q?.data ?? const <String, dynamic>{};
  final text = TextEditingController(text: d.s('text'));
  final topic = TextEditingController(text: d.s('topic'));
  final explain = TextEditingController(text: d.s('explanation'));
  final short = TextEditingController(text: d.s('type') == 'short' ? d.s('answer') : '');
  var type = d.s('type', 'choice');
  final options = [for (final o in (d['options'] as List?) ?? const ['', '', '', '']) TextEditingController(text: '$o')];
  var correct = d.s('type', 'choice') == 'choice' ? d.i('answer') : 0;
  await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(q == null ? 'New question' : 'Edit question', style: ctx.text.titleLarge),
          const SizedBox(height: Space.md),
          SegmentedButton<String>(
            segments: const [ButtonSegment(value: 'choice', label: Text('Multiple choice')), ButtonSegment(value: 'short', label: Text('Short answer'))],
            selected: {type},
            onSelectionChanged: (s) => setState(() => type = s.first),
          ),
          const SizedBox(height: Space.md),
          TextField(controller: text, decoration: const InputDecoration(labelText: 'Question'), minLines: 2, maxLines: 6),
          const SizedBox(height: Space.md),
          TextField(controller: topic, decoration: const InputDecoration(labelText: 'Topic', hintText: 'e.g. Thermodynamics')),
          const SizedBox(height: Space.md),
          if (type == 'choice') ...[
            Text('Options — pick the right one', style: ctx.text.titleSmall),
            RadioGroup<int>(
              groupValue: correct,
              onChanged: (v) => setState(() => correct = v ?? 0),
              child: Column(children: [
                for (var i = 0; i < options.length; i++)
                  Row(children: [
                    Radio<int>(value: i),
                    Expanded(child: TextField(controller: options[i], decoration: InputDecoration(hintText: 'Option ${String.fromCharCode(65 + i)}'))),
                    if (options.length > 2)
                      IconButton(tooltip: 'Remove option', icon: const Icon(Icons.close), onPressed: () => setState(() {
                            options.removeAt(i);
                            if (correct >= options.length) correct = 0;
                          })),
                  ]),
              ]),
            ),
            if (options.length < 6) TextButton.icon(onPressed: () => setState(() => options.add(TextEditingController())), icon: const Icon(Icons.add), label: const Text('Add option')),
          ] else
            TextField(controller: short, decoration: const InputDecoration(labelText: 'Answer', helperText: 'Checked ignoring case and extra spaces')),
          const SizedBox(height: Space.md),
          TextField(controller: explain, decoration: const InputDecoration(labelText: 'Explanation (optional)', helperText: 'Shown when you review'), minLines: 1, maxLines: 5),
          const SizedBox(height: Space.md),
          PrimaryButton(
            label: 'Save',
            onPressed: () async {
              if (text.text.trim().isEmpty) return toast(ctx, 'Write the question.');
              final opts = options.map((o) => o.text.trim()).toList();
              if (type == 'choice' && (opts.where((o) => o.isNotEmpty).length < 2 || opts[correct].isEmpty)) return toast(ctx, 'Give at least two options, including the right one.');
              if (type == 'short' && short.text.trim().isEmpty) return toast(ctx, 'Give the answer.');
              final ok = await guard(
                ctx,
                () => saveRecord(ref, id: q?.s('id'), kind: 'question', title: text.text.trim(), data: {
                  'text': text.text.trim(),
                  'type': type,
                  'topic': topic.text.trim(),
                  'explanation': explain.text.trim(),
                  if (type == 'choice') ...{'options': opts.where((o) => o.isNotEmpty).toList(), 'answer': correct - opts.sublist(0, correct).where((o) => o.isEmpty).length} else 'answer': short.text.trim(),
                }),
              );
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
          if (q != null)
            TextButton(
              onPressed: () async {
                if (await confirmDelete(ctx, ref, q, what: 'this question') && ctx.mounted) Navigator.pop(ctx);
              },
              child: Text('Delete question', style: TextStyle(color: ctx.colors.error)),
            ),
        ]);
      }));
}

bool isRight(Json q, Object? answer) {
  if (answer == null) return false;
  if (q.data.s('type') == 'short') {
    String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    return norm('$answer') == norm(q.data.s('answer'));
  }
  return answer == q.data.i('answer');
}

class ExamScreen extends ConsumerStatefulWidget {
  const ExamScreen({super.key, required this.questions, required this.minutes, this.topics = const []});
  final List<Json> questions;
  final int minutes;
  final List<String> topics;

  @override
  ConsumerState<ExamScreen> createState() => _ExamState();
}

class _ExamState extends ConsumerState<ExamScreen> {
  final _answers = <int, Object>{};
  final _flagged = <int>{};
  final _short = <int, TextEditingController>{};
  var _i = 0;
  late final DateTime _start = DateTime.now();
  Timer? _tick;
  var _finished = false;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _finished) return;
      if (widget.minutes > 0 && _left.inSeconds <= 0) {
        _finish(auto: true);
      } else {
        setState(() {});
      }
    });
  }

  Duration get _left => Duration(minutes: widget.minutes) - DateTime.now().difference(_start);

  @override
  void dispose() {
    _tick?.cancel();
    for (final c in _short.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _finish({bool auto = false}) async {
    if (_finished) return;
    if (!auto) {
      final unanswered = widget.questions.length - _answers.length;
      if (unanswered > 0 && !await confirm(context, title: 'Hand in now?', message: '$unanswered question${unanswered == 1 ? ' is' : 's are'} unanswered.', action: 'Hand in')) return;
    }
    _tick?.cancel();
    setState(() => _finished = true);
    final correct = [for (var i = 0; i < widget.questions.length; i++) isRight(widget.questions[i], _answers[i])].where((r) => r).length;
    final total = widget.questions.length;
    if (!mounted) return;
    await guard(
      context,
      () => saveRecord(ref, kind: 'attempt', title: 'Practice exam', data: {
        'total': total,
        'correct': correct,
        'percent': total == 0 ? 0 : correct / total * 100,
        'seconds': DateTime.now().difference(_start).inSeconds,
        'topics': widget.topics,
        'answers': [for (var i = 0; i < total; i++) {'id': widget.questions[i].s('id'), 'answer': _answers[i], 'right': isRight(widget.questions[i], _answers[i])}],
      }),
    );
    if (mounted && auto) toast(context, "Time's up — handed in.");
  }

  @override
  Widget build(BuildContext context) {
    final qs = widget.questions;
    if (_finished) return _Results(questions: qs, answers: _answers, flagged: _flagged, seconds: DateTime.now().difference(_start).inSeconds);
    final q = qs[_i];
    final left = _left;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await confirm(context, title: 'Leave the exam?', message: 'Your answers will not be saved.', action: 'Leave', destructive: true) && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('Question ${_i + 1} of ${qs.length}'),
          actions: [
            if (widget.minutes > 0)
              Center(
                child: Padding(
                  padding: const EdgeInsets.only(right: Space.md),
                  child: Semantics(
                    label: '${left.inMinutes} minutes left',
                    child: Text(
                      '${left.inMinutes}:${(left.inSeconds % 60).toString().padLeft(2, '0')}',
                      style: context.text.titleMedium?.copyWith(color: left.inSeconds < 60 ? context.tones.danger : null, fontFeatures: const [FontFeature.tabularFigures()]),
                    ),
                  ),
                ),
              ),
            IconButton(
              tooltip: _flagged.contains(_i) ? 'Unflag question' : 'Flag to come back to',
              icon: Icon(_flagged.contains(_i) ? Icons.flag : Icons.outlined_flag, color: _flagged.contains(_i) ? context.tones.warning : null),
              onPressed: () => setState(() => _flagged.contains(_i) ? _flagged.remove(_i) : _flagged.add(_i)),
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(children: [
              OutlinedButton(onPressed: _i == 0 ? null : () => setState(() => _i--), child: const Text('Back')),
              const SizedBox(width: Space.sm),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (var j = 0; j < qs.length; j++)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: InkWell(
                          onTap: () => setState(() => _i = j),
                          customBorder: const CircleBorder(),
                          child: Semantics(
                            button: true,
                            label: 'Question ${j + 1}${_answers.containsKey(j) ? ', answered' : ''}${_flagged.contains(j) ? ', flagged' : ''}',
                            child: Container(
                              width: 32,
                              height: 32,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _answers.containsKey(j) ? context.colors.primaryContainer : null,
                                border: Border.all(color: j == _i ? context.colors.primary : _flagged.contains(j) ? context.tones.warning : context.colors.outlineVariant, width: j == _i ? 2 : 1),
                              ),
                              child: Text('${j + 1}', style: context.text.labelSmall),
                            ),
                          ),
                        ),
                      ),
                  ]),
                ),
              ),
              const SizedBox(width: Space.sm),
              _i == qs.length - 1
                  ? FilledButton(onPressed: _finish, child: const Text('Hand in'))
                  : FilledButton(onPressed: () => setState(() => _i++), child: const Text('Next')),
            ]),
          ),
        ),
        body: ListView(padding: Space.page, children: [
          Readable(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (q.data.s('topic').isNotEmpty) Text(q.data.s('topic').toUpperCase(), style: context.text.labelSmall),
              const SizedBox(height: Space.xs),
              Text(q.data.s('text'), style: context.text.titleLarge),
              const SizedBox(height: Space.lg),
              if (q.data.s('type') == 'short')
                TextField(
                  controller: _short.putIfAbsent(_i, () => TextEditingController(text: '${_answers[_i] ?? ''}')),
                  decoration: const InputDecoration(labelText: 'Your answer'),
                  onChanged: (v) => setState(() => v.trim().isEmpty ? _answers.remove(_i) : _answers[_i] = v),
                )
              else
                RadioGroup<int>(
                  groupValue: _answers[_i] as int?,
                  onChanged: (v) => setState(() => _answers[_i] = v!),
                  child: Column(children: [
                    for (final (k, o) in ((q.data['options'] as List?) ?? const []).indexed)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Space.xs),
                        child: RadioListTile<int>(
                          value: k,
                          title: Text('$o'),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md), side: BorderSide(color: context.colors.outlineVariant)),
                        ),
                      ),
                  ]),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Results extends ConsumerWidget {
  const _Results({required this.questions, required this.answers, required this.flagged, required this.seconds});
  final List<Json> questions;
  final Map<int, Object> answers;
  final Set<int> flagged;
  final int seconds;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final right = [for (var i = 0; i < questions.length; i++) isRight(questions[i], answers[i])];
    final score = right.where((r) => r).length;
    final pct = questions.isEmpty ? 0.0 : score / questions.length;
    String shown(Json q, Object? a) {
      if (a == null) return 'No answer';
      if (q.data.s('type') == 'short') return '$a';
      final opts = (q.data['options'] as List?) ?? const [];
      return a is int && a < opts.length ? '${opts[a]}' : '$a';
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Results')),
      body: ListView(padding: Space.page.copyWith(bottom: 96), children: [
        Readable(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(
              child: ProgressRing(
                value: pct,
                size: 120,
                stroke: 12,
                color: pct >= 0.7 ? context.tones.success : pct >= 0.4 ? context.tones.warning : context.tones.danger,
                center: Column(mainAxisSize: MainAxisSize.min, children: [Text('$score/${questions.length}', style: context.text.headlineSmall), Text('${(pct * 100).round()}%')]),
              ),
            ),
            const SizedBox(height: Space.sm),
            Text('Finished in ${(seconds / 60).floor()} min ${seconds % 60} s', textAlign: TextAlign.center),
            const SectionHeader('Review'),
            for (var i = 0; i < questions.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.sm),
                child: AppCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Icon(right[i] ? Icons.check_circle : Icons.cancel, color: right[i] ? context.tones.success : context.tones.danger, semanticLabel: right[i] ? 'Right' : 'Wrong'),
                      const SizedBox(width: Space.sm),
                      Expanded(child: Text('${i + 1}. ${questions[i].data.s('text')}', style: context.text.titleSmall)),
                      if (flagged.contains(i)) Icon(Icons.flag, size: 18, color: context.tones.warning, semanticLabel: 'Flagged'),
                    ]),
                    if (!right[i]) ...[
                      const SizedBox(height: Space.xs),
                      Text('Your answer: ${shown(questions[i], answers[i])}', style: context.text.bodySmall),
                      Text('Right answer: ${shown(questions[i], questions[i].data['answer'])}', style: context.text.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
                    ],
                    if (questions[i].data.s('explanation').isNotEmpty) ...[
                      const SizedBox(height: Space.xs),
                      Text(questions[i].data.s('explanation'), style: context.text.bodySmall),
                    ],
                    if (!right[i])
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () => guard(
                            context,
                            () => saveRecord(ref, kind: 'mistake', title: questions[i].data.s('text'), tags: questions[i].data.s('topic'), data: {
                              'what': 'Answered: ${shown(questions[i], answers[i])}',
                              'fix': 'Right answer: ${shown(questions[i], questions[i].data['answer'])}. ${questions[i].data.s('explanation')}'.trim(),
                              'source': 'Practice exam',
                            }),
                          ).then((ok) {
                            if (ok && context.mounted) toast(context, 'Added to your mistake notebook');
                          }),
                          icon: const Icon(Icons.bookmark_add_outlined),
                          label: const Text('Add to mistake notebook'),
                        ),
                      ),
                  ]),
                ),
              ),
            PrimaryButton(label: 'Done', onPressed: () async => Navigator.pop(context)),
          ]),
        ),
      ]),
    );
  }
}
