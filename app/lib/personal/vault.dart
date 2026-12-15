import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart' show apiProvider;
import '../core/theme.dart';
import '../ui/components.dart';
import 'records.dart';
import 'vault_crypto.dart';

/// Document vault: certificates, resumes, ID documents, project files and other records, encrypted
/// on this device before upload. The passphrase never leaves the phone and can't be recovered.

const vaultCategories = <(String, IconData)>[
  ('Certificates', Icons.workspace_premium_outlined),
  ('Resumes', Icons.badge_outlined),
  ('ID documents', Icons.perm_identity),
  ('Project files', Icons.folder_zip_outlined),
  ('Records', Icons.receipt_long_outlined),
  ('Other', Icons.lock_outline),
];

const _maxBytes = 12 * 1024 * 1024;

IconData vaultIcon(String c) => vaultCategories.firstWhere((x) => x.$1 == c, orElse: () => vaultCategories.last).$2;

class VaultScreen extends ConsumerStatefulWidget {
  const VaultScreen({super.key});

  @override
  ConsumerState<VaultScreen> createState() => _VaultState();
}

class _VaultState extends ConsumerState<VaultScreen> {
  VaultKey? _key;
  final _pass = TextEditingController();
  final _pass2 = TextEditingController();
  var _busy = false;
  String? _error;
  final _metas = <String, Map<String, dynamic>>{};
  String? _category;

  @override
  void dispose() {
    _pass.dispose();
    _pass2.dispose();
    _key = null; // locked as soon as you leave
    super.dispose();
  }

  Json? get _setup => watchRecords(ref, 'layout').valueOrNull?.where((r) => r.s('title') == 'vault').firstOrNull;

  Future<void> _create() async {
    if (_pass.text.length < 8) return setState(() => _error = 'Use at least 8 characters.');
    if (_pass.text != _pass2.text) return setState(() => _error = "The two passphrases don't match.");
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final salt = randomBytes(16);
      final key = await VaultKey.derive(_pass.text, salt);
      final check = await key.sealText({'vault': 'ok'});
      await saveRecord(ref, kind: 'layout', title: 'vault', data: {'v': 2, 'kdf': 'pbkdf2-sha256', 'cipher': 'aes-256-gcm', 'salt': base64Encode(salt), 'check': check, 'rounds': kdfRounds});
      _pass.clear();
      _pass2.clear();
      if (mounted) setState(() => _key = key);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unlock(Json setup) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final salt = base64Decode(setup.data.s('salt'));
      if (setup.data.i('v') >= 2) {
        final key = await VaultKey.derive(_pass.text, salt, rounds: setup.data.i('rounds', kdfRounds));
        await key.openText(setup.data.s('check'));
        _pass.clear();
        if (mounted) setState(() => _key = key);
      } else {
        // A vault from the first version: check the passphrase with the old scheme, then re-encrypt everything.
        final old = await VaultKey.deriveLegacy(_pass.text, salt);
        await old.openText(setup.data.s('check'));
        final key = await _upgrade(setup, old, _pass.text);
        _pass.clear();
        if (mounted) setState(() => _key = key);
      }
    } on VaultException {
      if (mounted) setState(() => _error = 'That passphrase is not right.');
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Re-encrypts every item and file of an old vault with AES-256-GCM and a new salt, then replaces the
  /// vault's settings. Old files are deleted only after their new copies are saved.
  Future<VaultKey> _upgrade(Json setup, VaultKey old, String passphrase) async {
    setState(() => _error = 'Upgrading the vault to stronger encryption…');
    final api = ref.read(apiProvider);
    final salt = randomBytes(16);
    final key = await VaultKey.derive(passphrase, salt);
    final items = asJsonList(await api.get(recordsPath('vault')));
    for (final r in items) {
      final meta = await old.openText(r.data.s('meta'));
      String? fileId = r.data.so('fileId');
      final oldFile = fileId;
      if (oldFile != null) {
        final plain = await old.open(await api.bytes('/me/files/$oldFile/content'));
        final hex = randomBytes(8).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
        final up = await api.upload('/me/files', fileName: 'solvio-vault-$hex.bin', bytes: await key.seal(plain)) as Map;
        fileId = '${up['id']}';
      }
      await saveRecord(ref, id: r.s('id'), kind: 'vault', data: {'meta': await key.sealText(meta), 'fileId': ?fileId});
      if (oldFile != null) await api.delete('/me/files/$oldFile');
    }
    await saveRecord(ref, id: setup.s('id'), kind: 'layout', title: 'vault',
        data: {'v': 2, 'kdf': 'pbkdf2-sha256', 'cipher': 'aes-256-gcm', 'salt': base64Encode(salt), 'check': await key.sealText({'vault': 'ok'}), 'rounds': kdfRounds});
    if (mounted) setState(() => _error = null);
    return key;
  }

  Future<void> _decryptMetas(List<Json> items) async {
    final key = _key;
    if (key == null) return;
    var changed = false;
    for (final r in items) {
      if (_metas.containsKey(r.s('id'))) continue;
      try {
        _metas[r.s('id')] = await key.openText(r.data.s('meta'));
      } catch (_) {
        _metas[r.s('id')] = {'name': 'Unreadable item', 'category': 'Other'};
      }
      changed = true;
    }
    if (changed && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final layouts = watchRecords(ref, 'layout');
    final setup = _setup;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Vault'),
        actions: [
          if (_key != null) IconButton(tooltip: 'Lock', icon: const Icon(Icons.lock_outline), onPressed: () => setState(() {
                    _key = null;
                    _metas.clear();
                  })),
        ],
      ),
      floatingActionButton: _key == null
          ? null
          : FloatingActionButton.extended(heroTag: null, onPressed: () => _add(context), icon: const Icon(Icons.add), label: const Text('Add')),
      body: AsyncView(layouts, onRetry: () => ref.invalidate(getJson(recordsPath('layout'))), builder: (_) {
        if (_key == null) return setup == null ? _setupView(context) : _lockedView(context, setup);
        return _contents(context);
      }),
    );
  }

  Widget _setupView(BuildContext context) => ListView(padding: Space.page, children: [
        Readable(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: Space.lg),
            Icon(Icons.enhanced_encryption_outlined, size: 56, color: context.colors.primary),
            const SizedBox(height: Space.md),
            Text('Set up your vault', style: context.text.headlineSmall, textAlign: TextAlign.center),
            const SizedBox(height: Space.sm),
            Text(
              'Keep certificates, resumes, ID documents and project files encrypted. They are locked on this phone with a passphrase before they are uploaded, so not even the server can read them.',
              style: context.text.bodyMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: Space.lg),
            TextField(controller: _pass, obscureText: true, decoration: const InputDecoration(labelText: 'Vault passphrase', helperText: 'At least 8 characters. Different from your sign-in password.')),
            const SizedBox(height: Space.md),
            TextField(controller: _pass2, obscureText: true, decoration: const InputDecoration(labelText: 'Type it again'), onSubmitted: (_) => _create()),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Text(_error!, style: TextStyle(color: context.colors.error))),
            const SizedBox(height: Space.md),
            AppCard(
              color: context.tones.warning.withValues(alpha: 0.12),
              child: Row(children: [
                Icon(Icons.warning_amber_rounded, color: context.tones.warning),
                const SizedBox(width: Space.md),
                const Expanded(child: Text("If you forget the passphrase, nobody can open the vault — not even you. Write it down somewhere safe.")),
              ]),
            ),
            const SizedBox(height: Space.md),
            PrimaryButton(label: _busy ? 'Setting up…' : 'Create vault', icon: Icons.lock_outline, onPressed: _busy ? null : _create),
          ]),
        ),
      ]);

  Widget _lockedView(BuildContext context, Json setup) => ListView(padding: Space.page, children: [
        Readable(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: Space.xl),
            Icon(Icons.lock_outline, size: 56, color: context.colors.primary),
            const SizedBox(height: Space.md),
            Text('Vault locked', style: context.text.headlineSmall, textAlign: TextAlign.center),
            const SizedBox(height: Space.lg),
            TextField(
              controller: _pass,
              obscureText: true,
              autofocus: true,
              decoration: InputDecoration(labelText: 'Passphrase', errorText: _error),
              onSubmitted: (_) => _unlock(setup),
            ),
            const SizedBox(height: Space.md),
            PrimaryButton(label: _busy ? 'Unlocking…' : 'Unlock', icon: Icons.lock_open, onPressed: _busy ? null : () => _unlock(setup)),
            const SizedBox(height: Space.lg),
            TextButton(onPressed: () => _reset(context, setup), child: Text('Forgot it? Erase the vault', style: TextStyle(color: context.colors.error))),
          ]),
        ),
      ]);

  Widget _contents(BuildContext context) {
    final items = watchRecords(ref, 'vault').valueOrNull ?? const <Json>[];
    WidgetsBinding.instance.addPostFrameCallback((_) => _decryptMetas(items));
    final shown = items.where((r) => _category == null || _metas[r.s('id')]?['category'] == _category).toList();
    return ListView(padding: Space.page.copyWith(bottom: 96), children: [
      Readable(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.verified_user_outlined, size: 18, color: context.tones.success),
            const SizedBox(width: Space.xs),
            Expanded(child: Text('Unlocked on this phone. Locks when you leave.', style: context.text.bodySmall)),
          ]),
          const SizedBox(height: Space.sm),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              Padding(padding: const EdgeInsets.only(right: 6), child: ChoiceChip(label: Text('All (${items.length})'), selected: _category == null, onSelected: (_) => setState(() => _category = null))),
              for (final c in vaultCategories)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(avatar: Icon(c.$2, size: 18), label: Text(c.$1), selected: _category == c.$1, onSelected: (_) => setState(() => _category = c.$1)),
                ),
            ]),
          ),
          const SizedBox(height: Space.md),
          if (items.isEmpty)
            EmptyState(icon: Icons.lock_outline, title: 'Your vault is empty', message: 'Add a document, or a secure note for numbers you need to keep private.', actionLabel: 'Add something', onAction: () => _add(context))
          else
            for (final r in shown)
              Builder(builder: (context) {
                final m = _metas[r.s('id')];
                return Bleed(child: ListTile(
                  contentPadding: tileInset,
                  leading: IconTile(vaultIcon(m?['category'] as String? ?? 'Other')),
                  title: Text(m == null ? 'Decrypting…' : '${m['name']}'),
                  subtitle: Text([
                    m?['category'] ?? '',
                    if (r.data.so('fileId') != null) Fmt.bytes(((m?['size'] as num?) ?? 0).toInt()) else 'Secure note',
                    if (r.t('createdAt') != null) Fmt.day(r.t('createdAt')!),
                  ].where((x) => '$x'.isNotEmpty).join(' · ')),
                  onTap: m == null ? null : () => _open(context, r, m),
                ));
              }),
        ]),
      ),
    ]);
  }

  Future<void> _add(BuildContext context) async {
    final kind = await showAppSheet<String>(context, scroll: false, builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.upload_file), title: const Text('A document or photo'), subtitle: const Text('Up to 12 MB'), onTap: () => Navigator.pop(ctx, 'file')),
          ListTile(leading: const Icon(Icons.sticky_note_2_outlined), title: const Text('A secure note'), subtitle: const Text('ID numbers, account details, anything private'), onTap: () => Navigator.pop(ctx, 'note')),
        ]),
      ),
    );
    if (kind == null || !context.mounted) return;
    Uint8List? bytes;
    String name = '';
    if (kind == 'file') {
      final picked = await FilePicker.platform.pickFiles(withData: true);
      final f = picked?.files.single;
      if (f == null || f.bytes == null) return;
      if (f.bytes!.length > _maxBytes) {
        if (context.mounted) toast(context, 'That file is over 12 MB.');
        return;
      }
      bytes = f.bytes;
      name = f.name;
    }
    if (!context.mounted) return;
    final title = TextEditingController(text: name);
    final note = TextEditingController();
    var cat = name.toLowerCase().contains('cv') || name.toLowerCase().contains('resume') ? 'Resumes' : 'Certificates';
    await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(kind == 'file' ? 'Add to vault' : 'New secure note', style: ctx.text.titleLarge),
            const SizedBox(height: Space.md),
            TextField(controller: title, decoration: const InputDecoration(labelText: 'Name')),
            const SizedBox(height: Space.md),
            Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
              for (final c in vaultCategories) ChoiceChip(avatar: Icon(c.$2, size: 18), label: Text(c.$1), selected: cat == c.$1, onSelected: (_) => setState(() => cat = c.$1)),
            ]),
            const SizedBox(height: Space.md),
            TextField(controller: note, decoration: InputDecoration(labelText: kind == 'file' ? 'Notes (optional)' : 'Note'), minLines: kind == 'file' ? 1 : 4, maxLines: 10),
            const SizedBox(height: Space.md),
            PrimaryButton(
              label: 'Encrypt and save',
              icon: Icons.lock_outline,
              onPressed: () async {
                if (title.text.trim().isEmpty) return toast(ctx, 'Give it a name.');
                final key = _key;
                if (key == null) return;
                final ok = await guard(ctx, () async {
                  String? fileId;
                  if (bytes != null) {
                    final sealed = await key.seal(bytes);
                    final hex = randomBytes(8).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
                    final up = await ref.read(apiProvider).upload('/me/files', fileName: 'solvio-vault-$hex.bin', bytes: sealed) as Map;
                    fileId = '${up['id']}';
                  }
                  final meta = await key.sealText({
                    'name': title.text.trim(),
                    'category': cat,
                    'note': note.text,
                    if (bytes != null) ...{'fileName': name, 'size': bytes.length},
                  });
                  await saveRecord(ref, kind: 'vault', title: 'Encrypted item', data: {'meta': meta, 'fileId': ?fileId});
                });
                if (ok && ctx.mounted) Navigator.pop(ctx);
              },
            ),
          ]);
        }));
  }

  Future<void> _open(BuildContext context, Json r, Map<String, dynamic> m) async {
    final key = _key;
    if (key == null) return;
    final fileId = r.data.so('fileId');
    Uint8List? plain;
    if (fileId != null) {
      final ok = await guard(context, () async {
        final box = await ref.read(apiProvider).bytes('/me/files/$fileId/content');
        plain = await key.open(box);
      });
      if (!ok || !context.mounted) return;
    }
    final fileName = '${m['fileName'] ?? m['name']}';
    final lower = fileName.toLowerCase();
    final isImage = ['.png', '.jpg', '.jpeg', '.gif', '.webp'].any(lower.endsWith);
    final isText = ['.txt', '.md', '.csv', '.json'].any(lower.endsWith);
    if (!context.mounted) return;
    await showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${m['name']}', style: ctx.text.titleLarge),
          Text('${m['category']}${plain != null ? ' · $fileName · ${Fmt.bytes(plain!.length)}' : ''}', style: ctx.text.bodySmall),
          const SizedBox(height: Space.md),
          if ('${m['note'] ?? ''}'.isNotEmpty) SelectableText('${m['note']}', style: ctx.text.bodyLarge),
          if (plain != null && isImage) ...[const SizedBox(height: Space.md), ClipRRect(borderRadius: BorderRadius.circular(Radii.md), child: Image.memory(plain!, errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined), fit: BoxFit.contain))],
          if (plain != null && isText) ...[const SizedBox(height: Space.md), SelectableText(utf8.decode(plain!, allowMalformed: true))],
          const SizedBox(height: Space.md),
          if (plain != null)
            PrimaryButton(
              label: 'Save a copy to this device',
              icon: Icons.download_outlined,
              onPressed: () async {
                final path = await FilePicker.platform.saveFile(fileName: fileName, bytes: plain);
                if (ctx.mounted && path != null) toast(ctx, 'Saved a decrypted copy');
              },
            ),
          TextButton(
            onPressed: () async {
              if (!await confirm(ctx, title: 'Delete ${m['name']}?', message: "It's removed from the vault for good.", action: 'Delete', destructive: true)) return;
              if (!ctx.mounted) return;
              final ok = await guard(ctx, () async {
                if (fileId != null) await ref.read(apiProvider).delete('/me/files/$fileId');
                await deleteRecord(ref, r);
              });
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
            child: Text('Delete', style: TextStyle(color: ctx.colors.error)),
          ),
        ]));
  }

  Future<void> _reset(BuildContext context, Json setup) async {
    if (!await confirm(context, title: 'Erase the vault?', message: 'Everything in it is deleted for good. Then you can set a new passphrase.', action: 'Erase', destructive: true)) return;
    if (!context.mounted) return;
    await guard(context, () async {
      final items = asJsonList(await ref.read(apiProvider).get(recordsPath('vault')));
      for (final r in items) {
        final fid = r.data.so('fileId');
        if (fid != null) await ref.read(apiProvider).delete('/me/files/$fid');
        await deleteRecord(ref, r);
      }
      await deleteRecord(ref, setup);
    });
  }
}
