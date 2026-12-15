import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../ui/components.dart';
import '../ui/media.dart';

IconData _iconFor(String type, String name) {
  if (type.startsWith('image/')) return Icons.image_outlined;
  if (type == 'application/pdf' || name.toLowerCase().endsWith('.pdf')) return Icons.picture_as_pdf_outlined;
  if (type.startsWith('text/')) return Icons.description_outlined;
  return Icons.insert_drive_file_outlined;
}

/// Personal file locker on the institution's own server. Files are private unless shared into a
/// group chat, and then only that group's members can open them.
class FilesScreen extends ConsumerWidget {
  const FilesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final files = ref.watch(getJson('/me/files'));
    return Scaffold(
      appBar: AppBar(title: const Text('Files')),
      floatingActionButton: FloatingActionButton.extended(heroTag: null, onPressed: () => uploadToLocker(context, ref), icon: const Icon(Icons.upload_file), label: const Text('Upload')),
      body: AsyncView(files, onRetry: () => ref.invalidate(getJson('/me/files')), builder: (raw) {
        // Encrypted vault items live in the locker too, but only the Vault can open them.
        final list = asJsonList(raw).where((f) => !f.s('fileName').startsWith('solvio-vault-') && !f.s('fileName').startsWith('solvio-backup-')).toList();
        final total = list.fold<int>(0, (a, f) => a + f.i('sizeBytes'));
        if (list.isEmpty) {
          return EmptyState(
            icon: Icons.folder_open,
            title: 'Your locker is empty',
            message: 'Keep lecture slides and notes here. Upload a PDF or text file and get a quick summary of it.',
            actionLabel: 'Upload a file',
            onAction: () => uploadToLocker(context, ref),
          );
        }
        return ListView(padding: Space.page.copyWith(bottom: 96), children: [
          Readable(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('${list.length} file${list.length == 1 ? '' : 's'} · ${Fmt.bytes(total)}', style: context.text.labelLarge),
              const SizedBox(height: Space.md),
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: Space.xs),
                child: Column(children: [
                  for (final f in list)
                    ListTile(
                      leading: IconTile(_iconFor(f.s('contentType'), f.s('fileName'))),
                      title: Text(f.s('fileName'), maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text('${Fmt.bytes(f.i('sizeBytes'))} · ${Fmt.relative((f.t('createdAt') ?? DateTime.now()))}${f.so('summary') != null ? ' · summarised' : ''}'),
                      onTap: () => openLockerFile(context, ref, {'id': f.s('id'), 'name': f.s('fileName'), 'type': f.s('contentType'), 'size': f.i('sizeBytes'), 'mine': true}),
                    ),
                ]),
              ),
            ]),
          ),
        ]);
      }),
    );
  }
}

Future<Json?> uploadToLocker(BuildContext context, WidgetRef ref) async {
  final r = await FilePicker.platform.pickFiles(withData: true);
  final f = r?.files.single;
  if (f == null || f.bytes == null) return null;
  Json? saved;
  if (!context.mounted) return null;
  await guard(context, () async {
    saved = await ref.act((api) async => (await api.upload('/me/files', fileName: f.name, bytes: f.bytes!)) as Json, refresh: ['/me/files']);
  }, success: 'Uploaded ${f.name}');
  return saved;
}

/// Pick a file to share: from the locker, or upload a new one.
Future<Json?> pickLockerFile(BuildContext context) {
  return showAppSheet<Json>(context, builder: (ctx) => Consumer(builder: (ctx, ref, _) {
        final files = ref.watch(getJson('/me/files'));
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Share a file', style: ctx.text.titleLarge),
          const SizedBox(height: Space.sm),
          Bleed(child: ListTile(
            contentPadding: tileInset,
            leading: const Icon(Icons.upload_file),
            title: const Text('Upload a new file'),
            onTap: () async {
              final f = await uploadToLocker(ctx, ref);
              if (f != null && ctx.mounted) Navigator.pop(ctx, f);
            },
          )),
          const Divider(),
          AsyncView(files, compact: true, builder: (raw) => Column(children: [
                for (final f in asJsonList(raw))
                  Bleed(child: ListTile(
                    contentPadding: tileInset,
                    leading: Icon(_iconFor(f.s('contentType'), f.s('fileName'))),
                    title: Text(f.s('fileName')),
                    subtitle: Text(Fmt.bytes(f.i('sizeBytes'))),
                    onTap: () => Navigator.pop(ctx, f),
                  )),
              ])),
        ]);
      }));
}

/// File details: image or text preview, summary (owner only), delete.
Future<void> openLockerFile(BuildContext context, WidgetRef ref, Json file) {
  final id = file.s('id');
  final type = file.s('type');
  final mine = file.b('mine');
  return showAppSheet(context, builder: (ctx) => _FileSheet(id: id, name: file.s('name'), type: type, size: file.i('size'), mine: mine));
}

class _FileSheet extends ConsumerStatefulWidget {
  const _FileSheet({required this.id, required this.name, required this.type, required this.size, required this.mine});
  final String id, name, type;
  final int size;
  final bool mine;

  @override
  ConsumerState<_FileSheet> createState() => _FileSheetState();
}

class _FileSheetState extends ConsumerState<_FileSheet> {
  late final Future<dynamic> _content = ref.read(apiProvider).bytes('/me/files/${widget.id}/content');
  Json? _summary;
  bool _busy = false;

  Future<void> _view() => openFileViewer(context, id: widget.id, name: widget.name, type: widget.type, size: widget.size);

  bool get _isText => widget.type.startsWith('text/') || widget.name.endsWith('.md') || widget.name.endsWith('.txt');
  bool get _canSummarise => widget.mine && (_isText || widget.type == 'application/pdf' || widget.name.toLowerCase().endsWith('.pdf'));

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        IconTile(_iconFor(widget.type, widget.name)),
        const SizedBox(width: Space.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.name, style: context.text.titleMedium),
            Text(Fmt.bytes(widget.size), style: context.text.bodySmall),
          ]),
        ),
      ]),
      const SizedBox(height: Space.md),
      if (widget.type.startsWith('image/') || _isText)
        FutureBuilder<dynamic>(
          future: _content,
          builder: (_, snap) {
            if (!snap.hasData) return const PageLoader(label: 'Reading the file…', padding: EdgeInsets.symmetric(vertical: 40));
            if (widget.type.startsWith('image/')) {
              return Semantics(
                label: 'Photo. Tap to see it full size.',
                child: GestureDetector(
                  onTap: _view,
                  child: ClipRRect(borderRadius: BorderRadius.circular(Radii.md), child: Image.memory(snap.data, errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined), fit: BoxFit.contain, height: 280)),
                ),
              );
            }
            final text = utf8.decode(snap.data as List<int>, allowMalformed: true);
            return Container(
              constraints: const BoxConstraints(maxHeight: 240),
              padding: const EdgeInsets.all(Space.md),
              decoration: BoxDecoration(color: context.colors.surfaceContainerHighest.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(Radii.md)),
              child: SingleChildScrollView(child: Text(text.length > 4000 ? '${text.substring(0, 4000)}…' : text, style: context.text.bodySmall)),
            );
          },
        ),
      if (_summary != null) ...[
        const SectionHeader('Summary', subtitle: 'Picked out on your institution\'s server — no outside AI service sees your file'),
        Wrap(spacing: Space.sm, children: [
          StatusBadge('${_summary!.i('wordCount')} words'),
          StatusBadge('~${_summary!.i('readingMinutes')} min read'),
        ]),
        const SizedBox(height: Space.sm),
        for (final p in ((_summary!['keyPoints'] as List?) ?? const []).cast<String>())
          Padding(
            padding: const EdgeInsets.only(bottom: Space.sm),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: const EdgeInsets.only(top: 7, right: 8), child: Icon(Icons.circle, size: 6, color: context.colors.primary)),
              Expanded(child: Text(p)),
            ]),
          ),
        if (((_summary!['keyTerms'] as List?) ?? const []).isNotEmpty) ...[
          const SizedBox(height: Space.sm),
          Text('Key terms', style: context.text.titleSmall),
          const SizedBox(height: Space.xs),
          Wrap(spacing: 6, runSpacing: 6, children: [for (final t in ((_summary!['keyTerms'] as List?) ?? const []).cast<String>()) Chip(label: Text(t))]),
        ],
      ],
      const SizedBox(height: Space.lg),
      PrimaryButton(
        label: kindOf(widget.name, widget.type) == FileKind.image ? 'View full size' : 'Open',
        icon: Icons.visibility_outlined,
        onPressed: _view,
      ),
      const SizedBox(height: Space.sm),
      if (_canSummarise && _summary == null)
        PrimaryButton(
          tonal: true,
          label: _busy ? 'Reading…' : 'Summarise',
          icon: Icons.auto_awesome_outlined,
          onPressed: () async {
            setState(() => _busy = true);
            await guard(context, () async {
              final s = await ref.read(apiProvider).post('/me/files/${widget.id}/summary') as Json;
              if (mounted) setState(() => _summary = s);
            });
            if (mounted) setState(() => _busy = false);
          },
        ),
      if (widget.mine)
        TextButton.icon(
          onPressed: () async {
            if (!await confirm(context, title: 'Delete ${widget.name}?', message: 'It will also disappear from any group you shared it in.', action: 'Delete', destructive: true)) return;
            if (!context.mounted) return;
            final ok = await guard(context, () => ref.act((api) => api.delete('/me/files/${widget.id}'), refresh: ['/me/files']));
            if (ok && context.mounted) Navigator.pop(context);
          },
          icon: Icon(Icons.delete_outline, color: context.tones.danger),
          label: Text('Delete', style: TextStyle(color: context.tones.danger)),
        ),
    ]);
  }
}
