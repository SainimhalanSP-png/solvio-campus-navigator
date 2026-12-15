import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/theme.dart';
import '../ui/components.dart';
import 'records.dart';

/// Simple personal collections that share one screen: formulas and definitions, vocabulary, the
/// mistake notebook, coding practice, certificates and online course progress.

enum FieldType { text, multiline, number, choice, url, date }

class Field {
  const Field(this.key, this.label, {this.type = FieldType.text, this.hint, this.choices = const []});
  final String key;
  final String label;
  final FieldType type;
  final String? hint;
  final List<String> choices;
}

class CollectionSpec {
  const CollectionSpec({
    required this.kind,
    required this.title,
    required this.caption,
    required this.icon,
    required this.titleLabel,
    required this.empty,
    this.fields = const [],
    this.doneKey,
    this.doneLabel,
    this.progress,
    this.subtitleKeys = const [],
  });

  final String kind;
  final String title;
  final String caption;
  final IconData icon;
  final String titleLabel;
  final String empty;
  final List<Field> fields;

  /// A yes/no field shown as a checkbox (mastered, fixed, solved).
  final String? doneKey;
  final String? doneLabel;

  /// (done, total) number fields shown as a progress bar.
  final (String, String)? progress;
  final List<String> subtitleKeys;
}

const collections = <CollectionSpec>[
  CollectionSpec(
    kind: 'formula',
    title: 'Formulas',
    caption: 'And definitions',
    icon: Icons.functions,
    titleLabel: 'Name',
    empty: 'Keep the formulas, laws and definitions you need to know by heart, grouped by subject.',
    fields: [Field('body', 'Formula or definition', type: FieldType.multiline, hint: 'F = m × a'), Field('subject', 'Subject'), Field('note', 'When to use it', type: FieldType.multiline)],
    subtitleKeys: ['body'],
  ),
  CollectionSpec(
    kind: 'vocab',
    title: 'Vocabulary',
    caption: 'Words to learn',
    icon: Icons.translate,
    titleLabel: 'Word or term',
    empty: 'Collect new words and terms with their meaning and an example sentence. Tick them off once they stick.',
    fields: [Field('meaning', 'Meaning', type: FieldType.multiline), Field('example', 'Example sentence', type: FieldType.multiline)],
    doneKey: 'mastered',
    doneLabel: 'I know this',
    subtitleKeys: ['meaning'],
  ),
  CollectionSpec(
    kind: 'mistake',
    title: 'Mistake notebook',
    caption: "Don't repeat them",
    icon: Icons.error_outline,
    titleLabel: 'The question or topic',
    empty: 'Write down what went wrong in tests and practice, and the right way to do it. Revisit them before exams.',
    fields: [Field('what', 'What I did wrong', type: FieldType.multiline), Field('fix', 'The right way', type: FieldType.multiline), Field('source', 'Where', hint: 'Midterm, practice exam…')],
    doneKey: 'fixed',
    doneLabel: 'Sorted out',
    subtitleKeys: ['fix'],
  ),
  CollectionSpec(
    kind: 'coding',
    title: 'Coding practice',
    caption: 'Problems solved',
    icon: Icons.code,
    titleLabel: 'Problem',
    empty: 'Track the coding problems you work on: where, how hard, and whether you solved them.',
    fields: [
      Field('platform', 'Site or book'),
      Field('difficulty', 'Difficulty', type: FieldType.choice, choices: ['Easy', 'Medium', 'Hard']),
      Field('language', 'Language'),
      Field('url', 'Link', type: FieldType.url),
      Field('notes', 'Approach', type: FieldType.multiline),
    ],
    doneKey: 'solved',
    doneLabel: 'Solved',
    subtitleKeys: ['platform', 'difficulty', 'language'],
  ),
  CollectionSpec(
    kind: 'certificate',
    title: 'Certificates',
    caption: 'And achievements',
    icon: Icons.workspace_premium_outlined,
    titleLabel: 'Title',
    empty: 'List certificates, awards and achievements, with who issued them and a link to verify. Keep the files in the Vault.',
    fields: [Field('issuer', 'Issued by'), Field('date', 'Date', type: FieldType.date), Field('credential', 'Credential ID'), Field('url', 'Link', type: FieldType.url)],
    subtitleKeys: ['issuer', 'date'],
  ),
  CollectionSpec(
    kind: 'course_progress',
    title: 'Online courses',
    caption: 'Completion',
    icon: Icons.ondemand_video,
    titleLabel: 'Course',
    empty: 'Track online courses you take outside class: lessons done out of the total.',
    fields: [Field('platform', 'Platform'), Field('done', 'Lessons done', type: FieldType.number), Field('total', 'Lessons in total', type: FieldType.number), Field('url', 'Link', type: FieldType.url)],
    progress: ('done', 'total'),
    subtitleKeys: ['platform'],
  ),
];

class CollectionScreen extends ConsumerStatefulWidget {
  const CollectionScreen({super.key, required this.spec});
  final CollectionSpec spec;

  @override
  ConsumerState<CollectionScreen> createState() => _CollectionState();
}

class _CollectionState extends ConsumerState<CollectionScreen> {
  var _q = '';
  var _hideDone = false;

  @override
  Widget build(BuildContext context) {
    final spec = widget.spec;
    return RecordListPage(
      title: spec.title,
      kind: spec.kind,
      empty: spec.empty,
      emptyIcon: spec.icon,
      onAdd: (context, ref) => editCollectionItem(context, ref, spec),
      filter: (r) {
        if (_hideDone && spec.doneKey != null && r.data.b(spec.doneKey!)) return false;
        if (_q.isEmpty) return true;
        final hay = '${r.s('title')} ${r.s('tags')} ${r.data.values.join(' ')}'.toLowerCase();
        return hay.contains(_q.toLowerCase());
      },
      header: (context, ref, all) {
        if (all.isEmpty) return const SizedBox.shrink();
        final done = spec.doneKey == null ? 0 : all.where((r) => r.data.b(spec.doneKey!)).length;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SearchField(hint: 'Search ${spec.title.toLowerCase()}', onChanged: (v) => setState(() => _q = v.trim())),
          if (spec.doneKey != null)
            Bleed(child: SwitchListTile(
              contentPadding: tileInset,
              title: Text('Hide ones marked "${spec.doneLabel}"'),
              subtitle: Text('$done of ${all.length} ${spec.doneLabel!.toLowerCase()}'),
              value: _hideDone,
              onChanged: (v) => setState(() => _hideDone = v),
            )),
          const SizedBox(height: Space.sm),
        ]);
      },
      itemBuilder: (context, ref, r) {
        final d = r.data;
        final sub = [for (final k in spec.subtitleKeys) if (d.s(k).trim().isNotEmpty) d.s(k).trim()].join(' · ');
        final url = spec.fields.where((f) => f.type == FieldType.url).map((f) => d.s(f.key)).where((u) => u.isNotEmpty).firstOrNull;
        final p = spec.progress;
        final total = p == null ? 0.0 : d.d(p.$2);
        return AppCard(
          onTap: () => editCollectionItem(context, ref, spec, r),
          padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.xs, Space.sm),
          child: Row(children: [
            if (spec.doneKey != null)
              Checkbox(
                value: d.b(spec.doneKey!),
                semanticLabel: '${spec.doneLabel}: ${r.s('title')}',
                onChanged: (v) {
                  haptic(ref);
                  guard(context, () => saveRecord(ref, id: r.s('id'), kind: spec.kind, data: {...d, spec.doneKey!: v ?? false}));
                },
              )
            else
              Padding(padding: const EdgeInsets.all(Space.sm), child: Icon(spec.icon, color: context.colors.primary)),
            const SizedBox(width: Space.xs),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(r.s('title'), style: context.text.titleSmall?.copyWith(decoration: spec.doneKey != null && d.b(spec.doneKey!) ? TextDecoration.lineThrough : null)),
                if (sub.isNotEmpty) Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: context.text.bodySmall),
                if (p != null && total > 0) ...[
                  const SizedBox(height: Space.xs),
                  MeterBar(value: (d.d(p.$1) / total).clamp(0, 1), color: d.d(p.$1) >= total ? context.tones.success : null, height: 6),
                  Text('${d.d(p.$1).round()} of ${total.round()} · ${(d.d(p.$1) / total * 100).clamp(0, 100).round()}%', style: context.text.labelSmall),
                ],
                if (r.tagList.isNotEmpty)
                  Wrap(spacing: 4, children: [for (final t in r.tagList) Text('#$t', style: context.text.labelSmall?.copyWith(color: context.colors.primary))]),
              ]),
            ),
            if (url != null) IconButton(tooltip: 'Open link', icon: const Icon(Icons.open_in_new), onPressed: () {
                  final u = Uri.tryParse(url);
                  if (u == null || !u.hasScheme) return toast(context, "That link doesn't look right. Edit it to fix it.");
                  launchUrl(u, mode: LaunchMode.externalApplication).catchError((_) => false);
                }),
          ]),
        );
      },
    );
  }
}

Future<void> editCollectionItem(BuildContext context, WidgetRef ref, CollectionSpec spec, [Json? r]) async {
  final d = r?.data ?? const <String, dynamic>{};
  final title = TextEditingController(text: r?.s('title'));
  final tags = TextEditingController(text: r?.s('tags'));
  final ctrls = {for (final f in spec.fields) if (f.type != FieldType.choice) f.key: TextEditingController(text: d[f.key] == null ? '' : '${d[f.key] is num ? (d[f.key] as num).round() : d[f.key]}')};
  final choices = {for (final f in spec.fields) if (f.type == FieldType.choice) f.key: d.so(f.key)};
  await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(r == null ? 'Add to ${spec.title.toLowerCase()}' : 'Edit', style: ctx.text.titleLarge),
          const SizedBox(height: Space.md),
          TextField(controller: title, autofocus: r == null, decoration: InputDecoration(labelText: spec.titleLabel), textCapitalization: TextCapitalization.sentences),
          for (final f in spec.fields) ...[
            const SizedBox(height: Space.md),
            switch (f.type) {
              FieldType.choice => Wrap(spacing: Space.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text('${f.label}: ', style: ctx.text.titleSmall),
                  for (final c in f.choices) ChoiceChip(label: Text(c), selected: choices[f.key] == c, onSelected: (v) => setState(() => choices[f.key] = v ? c : null)),
                ]),
              FieldType.date => TextField(
                  controller: ctrls[f.key],
                  readOnly: true,
                  decoration: InputDecoration(labelText: f.label, suffixIcon: const Icon(Icons.event_outlined)),
                  onTap: () async {
                    final now = DateTime.now();
                    final picked = await showDatePicker(context: ctx, initialDate: DateTime.tryParse(ctrls[f.key]!.text) ?? now, firstDate: DateTime(1990), lastDate: DateTime(now.year + 5));
                    if (picked != null) ctrls[f.key]!.text = picked.toIso8601String().substring(0, 10);
                  },
                ),
              _ => TextField(
                  controller: ctrls[f.key],
                  decoration: InputDecoration(labelText: f.label, hintText: f.hint),
                  minLines: f.type == FieldType.multiline ? 2 : 1,
                  maxLines: f.type == FieldType.multiline ? 6 : 1,
                  keyboardType: switch (f.type) { FieldType.number => TextInputType.number, FieldType.url => TextInputType.url, _ => null },
                ),
            },
          ],
          const SizedBox(height: Space.md),
          TextField(controller: tags, decoration: const InputDecoration(labelText: 'Tags (optional)', helperText: 'Separate with commas')),
          const SizedBox(height: Space.md),
          PrimaryButton(
            label: 'Save',
            onPressed: () async {
              if (title.text.trim().isEmpty) return toast(ctx, 'Fill in ${spec.titleLabel.toLowerCase()}.');
              final url = spec.fields.where((f) => f.type == FieldType.url).map((f) => ctrls[f.key]!.text.trim()).where((u) => u.isNotEmpty).firstOrNull;
              if (url != null && !(Uri.tryParse(url)?.hasScheme ?? false)) return toast(ctx, 'Links start with https://');
              final data = <String, dynamic>{
                ...d,
                for (final f in spec.fields)
                  if (f.type == FieldType.choice) f.key: choices[f.key] else if (f.type == FieldType.number) f.key: num.tryParse(ctrls[f.key]!.text.trim()) ?? 0 else f.key: ctrls[f.key]!.text.trim(),
              };
              final ok = await guard(ctx, () => saveRecord(ref, id: r?.s('id'), kind: spec.kind, title: title.text.trim(), tags: tags.text.trim(), data: data));
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
          if (r != null)
            TextButton(
              onPressed: () async {
                if (await confirmDelete(ctx, ref, r) && ctx.mounted) Navigator.pop(ctx);
              },
              child: Text('Delete', style: TextStyle(color: ctx.colors.error)),
            ),
        ]);
      }));
}
