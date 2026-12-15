import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../ui/components.dart';
import 'reading.dart';
import 'records.dart';

/// Personal library: books, PDFs, articles, courses and other resources, with reading progress and
/// bookmarks.

const libraryTypes = <(String, String, IconData, String)>[
  ('book', 'Book', Icons.menu_book_outlined, 'pages'),
  ('pdf', 'PDF', Icons.picture_as_pdf_outlined, 'pages'),
  ('article', 'Article', Icons.article_outlined, 'sections'),
  ('course', 'Course', Icons.school_outlined, 'lessons'),
  ('video', 'Video', Icons.play_circle_outline, 'minutes'),
  ('other', 'Other', Icons.bookmark_outline, 'parts'),
];

(String, String, IconData, String) libType(String t) => libraryTypes.firstWhere((x) => x.$1 == t, orElse: () => libraryTypes.last);

const _statuses = [('want', 'Want to read'), ('reading', 'In progress'), ('done', 'Finished')];

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryState();
}

class _LibraryState extends ConsumerState<LibraryScreen> {
  String? _status;
  var _q = '';

  @override
  Widget build(BuildContext context) {
    return RecordListPage(
      title: 'Library',
      kind: 'library',
      emptyIcon: Icons.local_library_outlined,
      empty: 'Save the books, PDFs, articles and courses you are working through. Track how far you are and bookmark the important parts.',
      onAdd: (context, ref) => editLibraryItem(context, ref),
      filter: (r) =>
          (_status == null || r.data.s('status', 'want') == _status) &&
          (_q.isEmpty || '${r.s('title')} ${r.data.s('author')} ${r.s('tags')}'.toLowerCase().contains(_q.toLowerCase())),
      header: (context, ref, all) {
        if (all.isEmpty) return const SizedBox.shrink();
        int count(String s) => all.where((r) => r.data.s('status', 'want') == s).length;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SearchField(hint: 'Search title, author or tag', onChanged: (v) => setState(() => _q = v.trim())),
          const SizedBox(height: Space.md),
          Row(children: [
            for (final (i, s) in _statuses.indexed) ...[
              if (i > 0) const SizedBox(width: Space.sm),
              Expanded(
                child: Semantics(
                  selected: _status == s.$1,
                  button: true,
                  label: '${s.$2}: ${count(s.$1)}',
                  excludeSemantics: true,
                  child: AppCard(
                    color: _status == s.$1 ? context.colors.primaryContainer : null,
                    onTap: () => setState(() => _status = _status == s.$1 ? null : s.$1),
                    padding: const EdgeInsets.all(Space.md),
                    child: Column(children: [Text('${count(s.$1)}', style: context.text.headlineSmall), Text(s.$2, style: context.text.labelSmall, textAlign: TextAlign.center)]),
                  ),
                ),
              ),
            ],
          ]),
          const SizedBox(height: Space.md),
        ]);
      },
      sort: (a, b) {
        int rank(Json r) => switch (r.data.s('status', 'want')) { 'reading' => 0, 'want' => 1, _ => 2 };
        return rank(a).compareTo(rank(b));
      },
      itemBuilder: (context, ref, r) {
        final d = r.data;
        final type = libType(d.s('type', 'book'));
        final total = d.d('total');
        final at = d.d('progress');
        return AppCard(
          onTap: () => _open(context, ref, r),
          child: Row(children: [
            IconTile(type.$3),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(r.s('title'), style: context.text.titleSmall),
                Text([type.$2, if (d.s('author').isNotEmpty) d.s('author')].join(' · '), style: context.text.bodySmall),
                if (total > 0) ...[
                  const SizedBox(height: Space.xs),
                  MeterBar(value: (at / total).clamp(0, 1), height: 6, color: at >= total ? context.tones.success : null),
                  Text('${at.round()} of ${total.round()} ${type.$4}', style: context.text.labelSmall),
                ] else
                  Text(_statuses.firstWhere((s) => s.$1 == d.s('status', 'want'), orElse: () => _statuses.first).$2, style: context.text.labelSmall),
              ]),
            ),
          ]),
        );
      },
    );
  }

  Future<void> _open(BuildContext context, WidgetRef ref, Json r) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => LibraryItemScreen(id: r.s('id'))));
}

class LibraryItemScreen extends ConsumerWidget {
  const LibraryItemScreen({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final r = (watchRecords(ref, 'library').valueOrNull ?? const <Json>[]).where((x) => x.s('id') == id).firstOrNull;
    if (r == null) return Scaffold(appBar: AppBar(), body: const LoadingSkeleton(cards: 2));
    final d = r.data;
    final type = libType(d.s('type', 'book'));
    final total = d.d('total');
    final at = d.d('progress');
    final marks = [for (final b in d.l('bookmarks')) b];
    Future<void> save(Map<String, dynamic> data) => guard(context, () => saveRecord(ref, id: id, kind: 'library', data: {...d, ...data}));
    return Scaffold(
      appBar: AppBar(title: Text(r.s('title')), actions: [IconButton(tooltip: 'Edit', icon: const Icon(Icons.edit_outlined), onPressed: () => editLibraryItem(context, ref, r))]),
      floatingActionButton: FloatingActionButton.extended(heroTag: null, 
        onPressed: () async {
          final label = TextEditingController();
          final where = TextEditingController(text: at > 0 ? '${at.round()}' : '');
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Add a bookmark'),
              content: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(controller: where, decoration: InputDecoration(labelText: 'Where (${type.$4.replaceFirst(RegExp(r's$'), '')})'), keyboardType: TextInputType.number),
                TextField(controller: label, decoration: const InputDecoration(labelText: 'Note'), autofocus: true),
              ]),
              actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add'))],
            ),
          );
          if (ok == true) await save({'bookmarks': [...marks, {'at': where.text.trim(), 'label': label.text.trim(), 'added': Fmt.isoDate(DateTime.now())}]});
        },
        icon: const Icon(Icons.bookmark_add_outlined),
        label: const Text('Bookmark'),
      ),
      body: ListView(padding: Space.page.copyWith(bottom: 96), children: [
        Readable(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text([type.$2, if (d.s('author').isNotEmpty) d.s('author')].join(' · '), style: context.text.bodyMedium),
            const SizedBox(height: Space.md),
            SegmentedButton<String>(
              segments: [for (final s in _statuses) ButtonSegment(value: s.$1, label: Text(s.$2))],
              selected: {d.s('status', 'want')},
              onSelectionChanged: (s) => save({'status': s.first, if (s.first == 'done' && total > 0) 'progress': total}),
            ),
            if (total > 0) ...[
              const SizedBox(height: Space.lg),
              Text('${at.round()} of ${total.round()} ${type.$4} · ${(at / total * 100).clamp(0, 100).round()}%', style: context.text.titleSmall),
              MeterBar(value: (at / total).clamp(0, 1)),
              const SizedBox(height: Space.sm),
              Row(children: [
                for (final step in const [-10, -1, 1, 10])
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: OutlinedButton(
                        onPressed: () {
                          final v = (at + step).clamp(0, total);
                          save({'progress': v, 'status': v >= total ? 'done' : 'reading'});
                        },
                        child: Text(step > 0 ? '+$step' : '$step'),
                      ),
                    ),
                  ),
              ]),
            ],
            if (d.s('url').isNotEmpty) ...[
              const SizedBox(height: Space.md),
              OutlinedButton.icon(onPressed: () => openLink(context, d.s('url')), icon: const Icon(Icons.open_in_new), label: const Text('Open link')),
            ],
            if (d.s('notes').isNotEmpty) ...[const SectionHeader('Notes'), Text(d.s('notes'))],
            ReadingTracker(item: r, unit: type.$4),
            const SectionHeader('Bookmarks'),
            if (marks.isEmpty)
              const EmptyState(icon: Icons.bookmark_border, title: 'No bookmarks', message: 'Mark the pages or moments worth coming back to.', compact: true)
            else
              for (final (i, b) in marks.indexed)
                Bleed(child: ListTile(
                  contentPadding: tileInset,
                  leading: const Icon(Icons.bookmark_outline),
                  title: Text(b.s('label').isEmpty ? 'Bookmark' : b.s('label')),
                  subtitle: Text([if (b.s('at').isNotEmpty) '${type.$4.replaceFirst(RegExp(r's$'), '')} ${b.s('at')}', b.s('added')].join(' · ')),
                  trailing: IconButton(tooltip: 'Remove bookmark', icon: const Icon(Icons.close), onPressed: () => save({'bookmarks': [...marks]..removeAt(i)})),
                )),
          ]),
        ),
      ]),
    );
  }
}

Future<void> editLibraryItem(BuildContext context, WidgetRef ref, [Json? r]) async {
  final d = r?.data ?? const <String, dynamic>{};
  final title = TextEditingController(text: r?.s('title'));
  final author = TextEditingController(text: d.s('author'));
  final total = TextEditingController(text: d.d('total') > 0 ? '${d.d('total').round()}' : '');
  final url = TextEditingController(text: d.s('url'));
  final notes = TextEditingController(text: d.s('notes'));
  final tags = TextEditingController(text: r?.s('tags'));
  var type = d.s('type', 'book');
  await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(r == null ? 'Add to library' : 'Edit', style: ctx.text.titleLarge),
          const SizedBox(height: Space.md),
          Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
            for (final t in libraryTypes) ChoiceChip(avatar: Icon(t.$3, size: 18), label: Text(t.$2), selected: type == t.$1, onSelected: (_) => setState(() => type = t.$1)),
          ]),
          const SizedBox(height: Space.md),
          TextField(controller: title, decoration: const InputDecoration(labelText: 'Title')),
          const SizedBox(height: Space.md),
          TextField(controller: author, decoration: const InputDecoration(labelText: 'Author or source')),
          const SizedBox(height: Space.md),
          TextField(controller: total, decoration: InputDecoration(labelText: 'Number of ${libType(type).$4} (optional)', helperText: 'For tracking progress'), keyboardType: TextInputType.number),
          const SizedBox(height: Space.md),
          TextField(controller: url, decoration: const InputDecoration(labelText: 'Link (optional)'), keyboardType: TextInputType.url),
          const SizedBox(height: Space.md),
          TextField(controller: notes, decoration: const InputDecoration(labelText: 'Notes'), minLines: 2, maxLines: 6),
          const SizedBox(height: Space.md),
          TextField(controller: tags, decoration: const InputDecoration(labelText: 'Tags', helperText: 'Separate with commas')),
          const SizedBox(height: Space.md),
          PrimaryButton(
            label: 'Save',
            onPressed: () async {
              if (title.text.trim().isEmpty) return toast(ctx, 'Give it a title.');
              if (url.text.trim().isNotEmpty && !(Uri.tryParse(url.text.trim())?.hasScheme ?? false)) return toast(ctx, 'Links start with https://');
              final ok = await guard(
                ctx,
                () => saveRecord(ref, id: r?.s('id'), kind: 'library', title: title.text.trim(), tags: tags.text.trim(), data: {
                  ...d,
                  'type': type,
                  'author': author.text.trim(),
                  'total': num.tryParse(total.text.trim()) ?? 0,
                  'url': url.text.trim(),
                  'notes': notes.text.trim(),
                  'status': d.s('status', 'want'),
                  'progress': d.d('progress'),
                }),
              );
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
          if (r != null)
            TextButton(
              onPressed: () async {
                if (await confirmDelete(ctx, ref, r) && ctx.mounted) {
                  Navigator.pop(ctx);
                  Navigator.pop(context);
                }
              },
              child: Text('Delete', style: TextStyle(color: ctx.colors.error)),
            ),
        ]);
      }));
}
