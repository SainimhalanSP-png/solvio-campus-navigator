import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import 'components.dart';
import 'media.dart';

/// The server's limit per file (campus.uploads.max-file-bytes).
const maxUploadBytes = 10 * 1024 * 1024;

/// What the person chose to send.
sealed class PickedAttachment {
  const PickedAttachment();
}

/// New content (from the phone, or copied from the personal space): upload it, then send.
class PickedBytes extends PickedAttachment {
  const PickedBytes(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

/// A file already in this account's file locker: send it as it is.
class PickedLockerFile extends PickedAttachment {
  const PickedLockerFile(this.id);
  final String id;
}

/// Asks what to attach: a photo or a file from the phone, one of this account's files, or (for
/// someone who also has a personal space signed in on this phone) a file from the personal space.
Future<PickedAttachment?> pickAttachment(BuildContext context, WidgetRef ref) async {
  final other = ref.read(otherAccountProvider);
  final personal = other != null && other.isPersonal ? other : null;
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const IconTile(Icons.photo_outlined), title: const Text('Photo'), subtitle: const Text('From your phone'), onTap: () => Navigator.pop(ctx, 'photo')),
        ListTile(
            leading: const IconTile(Icons.description_outlined),
            title: const Text('Document'),
            subtitle: const Text('PDF, Word or any file from your phone'),
            onTap: () => Navigator.pop(ctx, 'file')),
        ListTile(leading: const IconTile(Icons.folder_outlined), title: const Text('My files'), subtitle: const Text('Files you saved in Solvio'), onTap: () => Navigator.pop(ctx, 'locker')),
        if (personal != null)
          ListTile(
              leading: const IconTile(Icons.person_outline),
              title: const Text('My personal space'),
              subtitle: const Text('Search the files in your personal space'),
              onTap: () => Navigator.pop(ctx, 'personal')),
        const SizedBox(height: Space.sm),
      ]),
    ),
  );
  if (choice == null || !context.mounted) return null;
  switch (choice) {
    case 'photo':
    case 'file':
      final r = await FilePicker.platform.pickFiles(
        type: choice == 'photo' ? FileType.image : FileType.any,
        withData: true,
        compressionQuality: choice == 'photo' ? 70 : 0, // shrinks camera photos to fit the limit
      );
      final f = r?.files.single;
      if (f == null || f.bytes == null) return null;
      if (f.bytes!.length > maxUploadBytes) {
        if (context.mounted) toast(context, 'Files can be up to ${maxUploadBytes ~/ 1048576} MB');
        return null;
      }
      return PickedBytes(f.name, f.bytes!);
    case 'locker':
      final f = await Navigator.of(context).push<Json>(MaterialPageRoute(builder: (_) => const FileBrowserScreen(title: 'My files')));
      return f == null ? null : PickedLockerFile(f.s('id'));
    case 'personal':
      final api = ApiClient(baseUrl: ref.read(serverUrlProvider), token: personal!.token);
      final f = await Navigator.of(context).push<Json>(MaterialPageRoute(builder: (_) => FileBrowserScreen(title: 'My personal space', api: api)));
      if (f == null || !context.mounted) return null;
      Uint8List? bytes;
      await guard(context, () => withBusy(context, 'Getting the file…', () async => bytes = await fileBytes(api, f.s('id'))));
      return bytes == null ? null : PickedBytes(f.s('fileName'), bytes!);
  }
  return null;
}

/// A searchable list of an account's saved files. Tap the eye to look inside first; tap the file to pick it.
class FileBrowserScreen extends ConsumerStatefulWidget {
  const FileBrowserScreen({super.key, required this.title, this.api});
  final String title;

  /// Another signed-in account (the personal space); this account's files when null.
  final ApiClient? api;

  @override
  ConsumerState<FileBrowserScreen> createState() => _FileBrowserScreenState();
}

class _FileBrowserScreenState extends ConsumerState<FileBrowserScreen> {
  late Future<List<Json>> _files = _load();
  String _q = '';

  Future<List<Json>> _load() async => asJsonList(await (widget.api ?? ref.read<ApiClient>(apiProvider)).get('/me/files'))
      // Backups and the encrypted vault are stored as files too; they aren't anything to send.
      .where((f) => !f.s('fileName').startsWith('solvio-backup-') && !f.s('fileName').startsWith('solvio-vault-'))
      .toList();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.md, Space.sm),
          child: Readable(
            child: TextField(
              autofocus: false,
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search by name', isDense: true),
              onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
            ),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<Json>>(
            future: _files,
            builder: (context, snap) {
              if (snap.hasError) {
                return EmptyState(
                    icon: Icons.cloud_off_outlined,
                    title: "Couldn't load the files",
                    message: snap.error is ApiException ? (snap.error as ApiException).message : null,
                    actionLabel: 'Try again',
                    onAction: () => setState(() => _files = _load()));
              }
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              final all = snap.data!;
              final list = _q.isEmpty ? all : all.where((f) => f.s('fileName').toLowerCase().contains(_q)).toList();
              if (all.isEmpty) return const EmptyState(icon: Icons.folder_open_outlined, title: 'No files yet', message: 'Files you save in Solvio show up here.');
              if (list.isEmpty) return EmptyState(icon: Icons.search_off_outlined, title: 'Nothing called "$_q"');
              return ListView.builder(
                itemCount: list.length,
                itemBuilder: (context, i) {
                  final f = list[i];
                  final name = f.s('fileName'), type = f.s('contentType'), size = f.i('sizeBytes');
                  return Readable(
                    child: ListTile(
                      leading: IconTile(iconForFile(name, type)),
                      title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text([Fmt.bytes(size), if (f.t('createdAt') != null) Fmt.day(f.t('createdAt')!)].join(' · ')),
                      trailing: IconButton(
                        tooltip: 'Look inside',
                        icon: const Icon(Icons.visibility_outlined),
                        onPressed: () => openFileViewer(context, id: f.s('id'), name: name, type: type, size: size, api: widget.api),
                      ),
                      onTap: () => Navigator.pop(context, f),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}
