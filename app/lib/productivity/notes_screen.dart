import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../ui/components.dart';
import 'note_links.dart';

/// Private notes. Stored on the institution's server under the owner's account only.
class NotesScreen extends ConsumerStatefulWidget {
  const NotesScreen({super.key});

  @override
  ConsumerState<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends ConsumerState<NotesScreen> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final notes = ref.watch(getJson('/me/notes'));
    return Scaffold(
      appBar: AppBar(title: const Text('Notes')),
      floatingActionButton: FloatingActionButton(heroTag: null, 
        tooltip: 'New note',
        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NoteEditor())),
        child: const Icon(Icons.add),
      ),
      body: AsyncView(notes, onRetry: () => ref.invalidate(getJson('/me/notes')), builder: (raw) {
        final all = asJsonList(raw);
        final q = _q.toLowerCase();
        final list = all.where((n) => q.isEmpty || n.s('title').toLowerCase().contains(q) || n.s('body').toLowerCase().contains(q)).toList()
          ..sort((a, b) => (b.b('pinned') ? 1 : 0) - (a.b('pinned') ? 1 : 0));
        return ListView(padding: Space.page.copyWith(bottom: 96), children: [
          Readable(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SearchField(hint: 'Search notes', onChanged: (v) => setState(() => _q = v)),
              const SizedBox(height: Space.md),
              if (all.isEmpty) const EmptyState(icon: Icons.sticky_note_2_outlined, title: 'No notes yet', message: 'Jot down anything — only you can see it.'),
              LayoutBuilder(builder: (context, c) {
                final cols = c.maxWidth > 600 ? 3 : 2;
                final w = (c.maxWidth - Space.md * (cols - 1)) / cols;
                return Wrap(spacing: Space.md, runSpacing: Space.md, children: [
                  for (final n in list)
                    SizedBox(
                      width: w,
                      child: AppCard(
                        padding: const EdgeInsets.all(Space.md),
                        color: n.b('pinned') ? context.tones.accent.withValues(alpha: 0.1) : null,
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => NoteEditor(note: n))),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [
                            Expanded(child: Text(n.s('title', 'Untitled'), style: context.text.titleSmall, maxLines: 2, overflow: TextOverflow.ellipsis)),
                            if (n.b('pinned')) Icon(Icons.push_pin, size: 16, color: context.tones.accent),
                          ]),
                          const SizedBox(height: Space.xs),
                          Text(n.s('body'), maxLines: 6, overflow: TextOverflow.ellipsis, style: context.text.bodySmall),
                          const SizedBox(height: Space.sm),
                          Text(Fmt.relative(n.t('updatedAt') ?? (n.t('createdAt') ?? DateTime.now())), style: context.text.labelSmall?.copyWith(color: context.colors.onSurfaceVariant)),
                        ]),
                      ),
                    ),
                ]);
              }),
            ]),
          ),
        ]);
      }),
    );
  }
}

/// Saves automatically a moment after you stop typing.
class NoteEditor extends ConsumerStatefulWidget {
  const NoteEditor({super.key, this.note});
  final Json? note;

  @override
  ConsumerState<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends ConsumerState<NoteEditor> {
  late final _title = TextEditingController(text: widget.note?.s('title'));
  late final _body = TextEditingController(text: widget.note?.s('body'));
  late String? _id = widget.note?.s('id');
  late bool _pinned = widget.note?.b('pinned') ?? false;
  late String _savedTitle = widget.note?.s('title') ?? '';
  Timer? _debounce;
  String _status = '';
  // Kept so a pending save can still finish after the editor closes.
  late final ProviderContainer _container;
  late final ApiClient _api;

  @override
  void initState() {
    super.initState();
    _container = ProviderScope.containerOf(context, listen: false);
    _api = ref.read(apiProvider);
  }

  @override
  void dispose() {
    if (_debounce?.isActive ?? false) {
      _debounce!.cancel();
      _save();
    }
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  void _changed() {
    setState(() => _status = 'Editing…');
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 900), _save);
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty && _body.text.trim().isEmpty) return;
    final body = {'title': _title.text.trim().isEmpty ? 'Untitled' : _title.text.trim(), 'body': _body.text, 'pinned': _pinned};
    try {
      final api = _api;
      if (_id == null) {
        final res = await api.post('/me/notes', body) as Json;
        _id = res.s('id');
      } else {
        await api.put('/me/notes/$_id', body);
      }
      // Renamed: keep [[links]] in other notes pointing here.
      final title = body['title'] as String;
      if (_savedTitle.isNotEmpty && normTitle(_savedTitle) != normTitle(title)) {
        final others = asJsonList(await api.get('/me/notes'));
        for (final e in renameLinks(_savedTitle, title, others).entries) {
          if (e.key != _id) await api.put('/me/notes/${e.key}', {'body': e.value});
        }
      }
      _savedTitle = title;
      _container.invalidate(getJson('/me/notes'));
      if (mounted) setState(() => _status = 'Saved');
    } catch (e) {
      if (mounted) setState(() => _status = 'Not saved — $e');
    }
  }

  /// Puts [[title]] at the cursor.
  void _insertLink(String title) {
    final sel = _body.selection;
    final at = sel.isValid ? sel.start : _body.text.length;
    final end = sel.isValid ? sel.end : at;
    final text = '[[$title]]';
    _body.value = TextEditingValue(
      text: _body.text.replaceRange(at, end, text),
      selection: TextSelection.collapsed(offset: at + text.length),
    );
    _changed();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_status, style: context.text.labelMedium),
        actions: [
          IconButton(
            tooltip: _pinned ? 'Unpin' : 'Pin',
            icon: Icon(_pinned ? Icons.push_pin : Icons.push_pin_outlined),
            onPressed: () {
              setState(() => _pinned = !_pinned);
              _changed();
            },
          ),
          if (_id != null)
            IconButton(
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                if (!await confirm(context, title: 'Delete this note?', action: 'Delete', destructive: true)) return;
                _debounce?.cancel();
                if (!context.mounted) return;
                final ok = await guard(context, () => ref.act((api) => api.delete('/me/notes/$_id'), refresh: ['/me/notes']));
                if (ok && context.mounted) Navigator.pop(context);
              },
            ),
        ],
      ),
      body: Readable(
        child: Padding(
          padding: const EdgeInsets.all(Space.lg),
          child: Column(children: [
            TextField(
              controller: _title,
              style: context.text.headlineSmall,
              decoration: const InputDecoration(hintText: 'Title', border: InputBorder.none, filled: false),
              onChanged: (_) => _changed(),
            ),
            Expanded(
              child: TextField(
                controller: _body,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                decoration: const InputDecoration(hintText: 'Start writing…  Link another note with [[its title]].', border: InputBorder.none, filled: false),
                onChanged: (_) => _changed(),
              ),
            ),
            _LinksBar(
              id: _id,
              title: _title.text,
              body: _body.text,
              onInsert: _insertLink,
            ),
          ]),
        ),
      ),
    );
  }
}


/// Under the note: the notes it links to (tap to open, or to create one that doesn't exist yet), the notes
/// that link back to it, and a button to insert a link.
class _LinksBar extends ConsumerWidget {
  const _LinksBar({required this.id, required this.title, required this.body, required this.onInsert});
  final String? id;
  final String title;
  final String body;
  final void Function(String title) onInsert;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notes = asJsonList(ref.watch(getJson('/me/notes')).valueOrNull);
    final out = linksIn(body);
    final back = title.trim().isEmpty ? const <Json>[] : backlinksTo(title, notes, selfId: id);
    void open(Json n) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => NoteEditor(note: n)));
    return Container(
      constraints: const BoxConstraints(maxHeight: 180),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: context.colors.outlineVariant))),
      padding: const EdgeInsets.only(top: Space.sm),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(out.isEmpty && back.isEmpty ? 'No linked notes' : 'Linked notes', style: context.text.labelMedium)),
            TextButton.icon(
              onPressed: () async {
                final picked = await showAppSheet<String>(context, scroll: false, builder: (ctx) => Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), child: _NotePicker(notes: notes.where((n) => n.s('id') != id).toList())));
                if (picked != null) onInsert(picked);
              },
              icon: const Icon(Icons.add_link, size: 18),
              label: const Text('Link a note'),
            ),
          ]),
          if (out.isNotEmpty)
            Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
              for (final t in out)
                Builder(builder: (context) {
                  final target = noteTitled(t, notes);
                  return ActionChip(
                    avatar: Icon(target == null ? Icons.add : Icons.north_east, size: 16),
                    label: Text(t),
                    tooltip: target == null ? 'Create the note "$t"' : 'Open "$t"',
                    onPressed: () async {
                      if (target != null) return open(target);
                      final res = await guard(context, () => ref.act((api) => api.post('/me/notes', {'title': t, 'body': ''}), refresh: ['/me/notes']));
                      if (!res || !context.mounted) return;
                      final created = noteTitled(t, asJsonList(await ref.read(getJson('/me/notes').future)));
                      if (created != null && context.mounted) open(created);
                    },
                  );
                }),
            ]),
          if (back.isNotEmpty) ...[
            const SizedBox(height: Space.xs),
            Text('Linked from ${back.length} note${back.length == 1 ? '' : 's'}', style: context.text.labelSmall),
            for (final n in back)
              Bleed(child: ListTile(
                dense: true,
                contentPadding: tileInset,
                leading: const Icon(Icons.subdirectory_arrow_left, size: 18),
                title: Text(n.s('title', 'Untitled')),
                onTap: () => open(n),
              )),
          ],
        ]),
      ),
    );
  }
}

class _NotePicker extends StatefulWidget {
  const _NotePicker({required this.notes});
  final List<Json> notes;

  @override
  State<_NotePicker> createState() => _NotePickerState();
}

class _NotePickerState extends State<_NotePicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final list = widget.notes.where((n) => q.isEmpty || n.s('title').toLowerCase().contains(q)).take(50).toList();
    final exact = widget.notes.any((n) => normTitle(n.s('title')) == normTitle(_q));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Text('Link a note', style: context.text.titleLarge),
      const SizedBox(height: Space.sm),
      TextField(autofocus: true, decoration: const InputDecoration(labelText: 'Note title', prefixIcon: Icon(Icons.search)), onChanged: (v) => setState(() => _q = v)),
      const SizedBox(height: Space.sm),
      Flexible(
        child: ListView(shrinkWrap: true, children: [
          if (_q.trim().isNotEmpty && !exact)
            ListTile(leading: const Icon(Icons.add), title: Text('Link to a new note "${_q.trim()}"'), onTap: () => Navigator.pop(context, _q.trim())),
          for (final n in list)
            ListTile(leading: const Icon(Icons.sticky_note_2_outlined), title: Text(n.s('title', 'Untitled')), onTap: () => Navigator.pop(context, n.s('title'))),
        ]),
      ),
    ]);
  }
}
