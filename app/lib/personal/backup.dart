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
import 'backup_format.dart';
import 'records.dart';

/// Files bigger than this are split into parts when a backup is kept on the server (its upload limit is 15 MB).
const _partBytes = 12 * 1024 * 1024;

typedef Progress = void Function(String step);

/// Collects the whole personal space into a version-2 backup.
Future<Map<String, dynamic>> collectBackup(ApiClient api, {Progress? progress}) async {
  progress?.call('Reading your courses, tasks and notes…');
  final parts = await Future.wait([
    api.get('/personal/settings'),
    api.get('/personal/overview'),
    api.get('/personal/attendance/all'),
    api.get('/me/tasks'),
    api.get('/me/notes'),
    api.get('/me/habits', {'days': 3660}),
    api.get('/me/study-sessions', {'days': 3660}),
    api.get('/personal/records'),
    api.get('/me/files'),
  ]);
  final records = asJsonList(parts[7]).where((r) => !skipOnRestore.contains(r.s('kind'))).toList();
  final fileList = asJsonList(parts[8]).where((f) => !f.s('fileName').startsWith('solvio-backup-')).toList();
  final files = <Map<String, dynamic>>[];
  for (var i = 0; i < fileList.length; i++) {
    final f = fileList[i];
    progress?.call('Copying files (${i + 1} of ${fileList.length})…');
    final bytes = await api.bytes('/me/files/${f.s('id')}/content');
    files.add({'id': f.s('id'), 'fileName': f.s('fileName'), 'contentType': f.so('contentType'), 'courseId': f.so('courseId'), 'data': base64Encode(bytes)});
  }
  return {
    'format': backupFormat,
    'version': backupVersion,
    'app': 'Solvio',
    'exportedAt': DateTime.now().toUtc().toIso8601String(),
    'settings': parts[0],
    'overview': parts[1],
    'attendance': parts[2],
    'tasks': parts[3],
    'notes': parts[4],
    'habits': parts[5],
    'sessions': parts[6],
    'records': records,
    'files': files,
  };
}

int backupItemCount(Map<String, dynamic> b) {
  var n = 0;
  for (final t in asJsonList((b['overview'] as Map?)?['terms'])) {
    n += t.l('courses').length;
  }
  for (final k in ['tasks', 'notes', 'habits', 'records', 'files']) {
    n += (b[k] as List?)?.length ?? 0;
  }
  return n;
}

/// Restores [b] into this account, adding to what is already there. Returns a short summary.
Future<String> restoreBackup(ApiClient api, Map<String, dynamic> b, {Progress? progress, bool applySettings = true}) async {
  final ids = <String, String>{};
  var added = 0;
  final skipped = <String>[];

  // Settings (grading, attendance target, credits).
  final st = (b['settings'] as Map?)?.cast<String, dynamic>();
  if (applySettings && st != null) {
    progress?.call('Restoring settings…');
    await api.put('/personal/settings', {
      'gradeScale': st['gradeScale'], 'maxGradePoints': st['maxGradePoints'], 'attendanceTarget': st['attendanceTarget'], 'degreeCredits': st['degreeCredits'],
    });
  }

  // A vault is restored only into an account that doesn't have one yet (two passphrases can't share one vault).
  final existing = asJsonList(await api.get(recordsPath('layout')));
  final hasVault = existing.any((r) => r.s('title') == 'vault');
  final vaultFiles = {
    for (final r in asJsonList(b['records']))
      if (r.s('kind') == 'vault' && r.data.so('fileId') != null) r.data.s('fileId'),
  };

  // Files first, so attachments and vault entries can point at their new copies.
  final files = asJsonList(b['files']).where((f) => !(hasVault && vaultFiles.contains(f.s('id')))).toList();
  for (var i = 0; i < files.length; i++) {
    final f = files[i];
    progress?.call('Restoring files (${i + 1} of ${files.length})…');
    final res = await api.upload('/me/files', fileName: f.s('fileName'), bytes: base64Decode(f.s('data'))) as Map;
    ids[f.s('id')] = '${res['id']}';
    added++;
  }

  progress?.call('Restoring courses…');
  for (final t in asJsonList((b['overview'] as Map?)?['terms'])) {
    for (final c in t.l('courses')) {
      final a = c.m('attendance');
      final res = await api.post('/personal/courses', {
        'termName': c.s('termName'), 'termOrder': c.i('termOrder', 1), 'code': c.s('code'), 'name': c.s('name'), 'credits': c.d('credits', 3),
        'teacher': c.so('teacher'), 'room': c.so('room'), 'color': c.so('color'), 'notes': c.so('notes'), 'finalGrade': c.so('finalGrade'),
        'attended': a.i('attended'), 'held': a.i('held'), 'remaining': a.i('remaining'),
      }) as Map;
      final id = '${res['id']}';
      ids[c.s('id')] = id;
      added++;
      for (final x in c.l('assessments')) {
        await api.post('/personal/courses/$id/assessments', {
          'name': x.s('name'), 'maxMarks': x.d('maxMarks', 100), 'weight': x.d('weight'), 'score': x['score'], 'dueDate': x.so('dueDate') ?? '',
          'type': x.s('type', 'other'), 'submitted': x.b('submitted'),
        });
      }
      for (final k in c.l('classes')) {
        await api.post('/personal/courses/$id/classes', {'weekday': k.i('weekday'), 'start': k.s('start'), 'end': k.s('end'), 'room': k.so('room'), 'kind': k.so('kind')});
      }
    }
  }

  // Day-by-day attendance, one date at a time.
  final byDate = <String, List<Map<String, dynamic>>>{};
  for (final d in asJsonList(b['attendance'])) {
    final course = ids[d.s('courseId')];
    if (course == null) continue;
    byDate.putIfAbsent(d.s('date'), () => []).add({'courseId': course, 'held': d.i('held'), 'attended': d.i('attended')});
  }
  if (byDate.isNotEmpty) progress?.call('Restoring attendance (${byDate.length} days)…');
  for (final e in byDate.entries) {
    await api.put('/personal/attendance', {'date': e.key, 'entries': e.value});
  }

  progress?.call('Restoring tasks, notes and habits…');
  for (final t in asJsonList(b['tasks'])) {
    final res = await api.post('/me/tasks', {
      'title': t.s('title'), 'notes': t.so('notes'), 'dueAt': t.so('dueAt') ?? '', 'priority': t.s('priority', 'medium'), 'done': t.b('done'),
      'courseId': ids[t.s('courseId')] ?? '',
    }) as Map;
    ids[t.s('id')] = '${res['id']}';
    added++;
  }
  for (final n in asJsonList(b['notes'])) {
    final res = await api.post('/me/notes', {'title': n.s('title'), 'body': n.s('body'), 'courseId': ids[n.s('courseId')], 'pinned': n.b('pinned')}) as Map;
    ids[n.s('id')] = '${res['id']}';
    added++;
  }
  for (final h in asJsonList(b['habits'])) {
    final res = await api.post('/me/habits', {'name': h.s('name'), 'icon': h.so('icon'), 'targetPerWeek': h.i('targetPerWeek', 5)}) as Map;
    ids[h.s('id')] = '${res['id']}';
    for (final d in (h['days'] as List? ?? const [])) {
      await api.post('/me/habits/${res['id']}/toggle', {'day': d});
    }
    added++;
  }
  for (final s in asJsonList(b['sessions'])) {
    await api.post('/me/study-sessions', {'startedAt': s.so('startedAt'), 'minutes': s.i('minutes'), 'courseId': ids[s.s('courseId')], 'label': s.so('label')});
  }

  // Records, parents first.
  final records = orderRecords(asJsonList(b['records']).where((r) => !skipOnRestore.contains(r.s('kind'))).toList());
  for (var i = 0; i < records.length; i++) {
    final r = records[i];
    final kind = r.s('kind');
    final isVault = kind == 'vault' || (kind == 'layout' && r.s('title') == 'vault');
    if (isVault && hasVault) {
      if (!skipped.contains('vault')) skipped.add('vault');
      continue;
    }
    if (i % 25 == 0) progress?.call('Restoring your items (${i + 1} of ${records.length})…');
    final data = remapRecordData(kind, r.m('data'), ids);
    final body = {
      'kind': kind, 'title': r.so('title'), 'data': data, 'tags': r.so('tags'),
      'refId': r.so('refId') == null ? null : ids[r.s('refId')] ?? r.s('refId'), 'dueAt': r.so('dueAt'),
    };
    // Layouts (home widgets, preferences) replace this account's own instead of piling up copies.
    final same = kind == 'layout' ? existing.where((x) => x.s('title') == r.s('title')).firstOrNull : null;
    try {
      final res = (same != null ? await api.put('/personal/records/${same.s('id')}', body) : await api.post('/personal/records', body)) as Map;
      ids[r.s('id')] = '${res['id']}';
      added++;
    } on ApiException catch (e) {
      // One bad item (for example one whose parent was deleted before the backup) mustn't stop the rest.
      skipped.add('${r.so('title') ?? kind}: ${e.message}');
    }
  }
  final note = skipped.isEmpty
      ? ''
      : skipped.contains('vault')
          ? ' The vault was skipped because this account already has one.'
          : ' ${skipped.length} item${skipped.length == 1 ? ' was' : 's were'} skipped.';
  return 'Restored $added items.$note';
}

/// Backups kept on your own server, encrypted, so another phone or the web app can restore them.
Future<void> uploadServerBackup(WidgetRef ref, Uint8List encrypted, int items, {Progress? progress}) async {
  final api = ref.read(apiProvider);
  final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(RegExp(r'[^0-9]'), '').substring(0, 14);
  final parts = <String>[];
  for (var off = 0, i = 0; off < encrypted.length; off += _partBytes, i++) {
    progress?.call('Uploading part ${i + 1} of ${(encrypted.length / _partBytes).ceil()}…');
    final chunk = Uint8List.sublistView(encrypted, off, (off + _partBytes).clamp(0, encrypted.length));
    final res = await api.upload('/me/files', fileName: 'solvio-backup-$stamp-$i.bin', bytes: chunk) as Map;
    parts.add('${res['id']}');
  }
  await saveRecord(ref, kind: 'backup', title: 'Backup ${Fmt.dayLong(DateTime.now())}', data: {'parts': parts, 'size': encrypted.length, 'items': items});
}

Future<Uint8List> downloadServerBackup(ApiClient api, Json record, {Progress? progress}) async {
  final parts = (record.data['parts'] as List).map((e) => '$e').toList();
  final out = BytesBuilder(copy: false);
  for (var i = 0; i < parts.length; i++) {
    progress?.call('Downloading part ${i + 1} of ${parts.length}…');
    out.add(await api.bytes('/me/files/${parts[i]}/content'));
  }
  return out.toBytes();
}

Future<void> deleteServerBackup(WidgetRef ref, Json record) async {
  final api = ref.read(apiProvider);
  for (final id in (record.data['parts'] as List? ?? const [])) {
    try {
      await api.delete('/me/files/$id');
    } on ApiException catch (e) {
      if (e.status != 404) rethrow;
    }
  }
  await deleteRecord(ref, record);
}

// ---------------------------------------------------------------------------------------------------------
// Screen
// ---------------------------------------------------------------------------------------------------------

class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  String? _busy;

  Future<void> _run(Future<void> Function(Progress p) work) async {
    setState(() => _busy = 'Starting…');
    try {
      await work((s) {
        if (mounted) setState(() => _busy = s);
      });
    } on BackupException catch (e) {
      if (mounted) toast(context, e.message);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<String?> _askPassphrase({required bool create, String? title}) async {
    final a = TextEditingController(), b = TextEditingController();
    String? error;
    return showAppSheet<String>(context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Text(title ?? (create ? 'Choose a backup passphrase' : 'Backup passphrase'), style: ctx.text.titleLarge),
            const SizedBox(height: Space.sm),
            if (create)
              Text("The backup is encrypted on this phone with it. Nobody can restore it without it, not even you, so write it down somewhere safe.",
                  style: ctx.text.bodyMedium),
            const SizedBox(height: Space.md),
            TextField(controller: a, obscureText: true, autofocus: true, decoration: InputDecoration(labelText: 'Passphrase', errorText: error)),
            if (create) ...[
              const SizedBox(height: Space.sm),
              TextField(controller: b, obscureText: true, decoration: const InputDecoration(labelText: 'Type it again')),
            ],
            const SizedBox(height: Space.md),
            FilledButton(
              onPressed: () {
                if (create && a.text.length < 10) return set(() => error = 'Use at least 10 characters.');
                if (create && a.text != b.text) return set(() => error = "The two don't match.");
                if (a.text.isEmpty) return;
                Navigator.pop(ctx, a.text);
              },
              child: const Text('Continue'),
            ),
          ]);
        }));
  }

  Future<void> _saveToFile({required bool encrypt}) async {
    final pass = encrypt ? await _askPassphrase(create: true) : null;
    if (encrypt && pass == null) return;
    Uint8List? bytes;
    await _run((p) async {
      final b = await collectBackup(ref.read(apiProvider), progress: p);
      p(encrypt ? 'Encrypting…' : 'Packing…');
      bytes = await encodeBackup(b, passphrase: pass);
    });
    if (bytes == null || !mounted) return;
    final name = 'solvio-backup-${Fmt.isoDate(DateTime.now())}.${encrypt ? 'solvio' : 'json'}';
    final path = await FilePicker.platform.saveFile(dialogTitle: 'Save backup', fileName: name, bytes: bytes);
    if (path != null && mounted) toast(context, 'Backup saved (${Fmt.bytes(bytes!.length)})');
  }

  Future<void> _saveToServer() async {
    final pass = await _askPassphrase(create: true);
    if (pass == null) return;
    await _run((p) async {
      final b = await collectBackup(ref.read(apiProvider), progress: p);
      p('Encrypting…');
      final bytes = await encodeBackup(b, passphrase: pass);
      await uploadServerBackup(ref, bytes, backupItemCount(b), progress: p);
      if (mounted) toast(context, 'Encrypted backup kept on your server');
    });
  }

  Future<void> _restore(Uint8List bytes) async {
    String? pass;
    if (isEncryptedBackup(bytes)) {
      pass = await _askPassphrase(create: false);
      if (pass == null) return;
    }
    Map<String, dynamic>? backup;
    await _run((p) async {
      p('Opening the backup…');
      backup = await decodeBackup(bytes, passphrase: pass);
    });
    if (backup == null || !mounted) return;
    final when = DateTime.tryParse('${backup!['exportedAt']}');
    final ok = await confirm(
      context,
      title: 'Restore this backup?',
      message: '${backupItemCount(backup!)} items${when == null ? '' : ' from ${Fmt.dayLong(when.toLocal())}'}'
          '${backup!['migratedFrom'] == 1 ? ' (an older backup: it has no files or day-by-day attendance)' : ''}. '
          "Everything in it is added to this account and its grading settings are applied. Nothing here is deleted, so restoring twice makes copies.",
      action: 'Restore',
    );
    if (!ok) return;
    await _run((p) async {
      final summary = await restoreBackup(ref.read(apiProvider), backup!, progress: p);
      ref.invalidate(getJson);
      if (mounted) toast(context, summary);
    });
  }

  Future<void> _restoreFromFile() async {
    final picked = await FilePicker.platform.pickFiles(withData: true);
    final f = picked?.files.single;
    if (f?.bytes == null) return;
    await _restore(f!.bytes!);
  }

  @override
  Widget build(BuildContext context) {
    final server = watchRecords(ref, 'backup');
    final busy = _busy != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Backup and restore')),
      body: ListView(padding: Space.page, children: [
        if (busy)
          AppCard(
            child: Row(children: [
              const BookLoader(size: 28),
              const SizedBox(width: Space.md),
              Expanded(child: Semantics(liveRegion: true, child: Text(_busy!))),
            ]),
          ),
        const SectionHeader('What a backup holds'),
        Text(
            'Everything in your personal space: courses, marks, classes and day-by-day attendance; tasks, notes, habits and focus '
            'history; journal, expenses, flashcards, goals, projects, library and every other item, with the links between them; '
            'and your files and attachments. Vault files stay encrypted with your vault passphrase.',
            style: context.text.bodyMedium),
        const SectionHeader('On your server, for your other devices'),
        Text('Encrypted on this phone with a backup passphrase, then kept on your own Solvio server. Sign in on another phone or the web app and restore it there.',
            style: context.text.bodySmall),
        const SizedBox(height: Space.sm),
        PrimaryButton(label: 'Back up to my server', icon: Icons.cloud_upload_outlined, onPressed: busy ? null : _saveToServer),
        const SizedBox(height: Space.sm),
        AsyncView(server, compact: true, builder: (list) {
          if (list.isEmpty) return const EmptyState(icon: Icons.cloud_off_outlined, title: 'No server backups yet', compact: true);
          return AppCard(
            padding: const EdgeInsets.symmetric(vertical: Space.xs),
            child: Column(children: [
              for (final r in list)
                ListTile(
                  leading: const Icon(Icons.lock_outline),
                  title: Text(r.s('title')),
                  subtitle: Text('${r.data.i('items')} items · ${Fmt.bytes(r.data.i('size'))} · encrypted'),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      tooltip: 'Restore this backup',
                      icon: const Icon(Icons.settings_backup_restore),
                      onPressed: busy
                          ? null
                          : () async {
                              Uint8List? bytes;
                              await _run((p) async => bytes = await downloadServerBackup(ref.read(apiProvider), r, progress: p));
                              if (bytes != null) await _restore(bytes!);
                            },
                    ),
                    IconButton(
                      tooltip: 'Delete this backup',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: busy
                          ? null
                          : () async {
                              if (!await confirm(context, title: 'Delete this backup?', message: 'It is removed from your server. This cannot be undone.', action: 'Delete', destructive: true)) return;
                              await _run((p) async => deleteServerBackup(ref, r));
                            },
                    ),
                  ]),
                ),
            ]),
          );
        }),
        const SectionHeader('As a file'),
        PrimaryButton(label: 'Save an encrypted backup file', icon: Icons.enhanced_encryption_outlined, tonal: true, onPressed: busy ? null : () => _saveToFile(encrypt: true)),
        const SizedBox(height: Space.sm),
        OutlinedButton.icon(
          onPressed: busy ? null : () => _saveToFile(encrypt: false),
          icon: const Icon(Icons.download_outlined),
          label: const Text('Save a plain (unencrypted) file'),
        ),
        const SizedBox(height: Space.xs),
        Text('A plain file can be read by anyone who gets it. Use it only if you keep it somewhere private.', style: context.text.labelSmall),
        const SectionHeader('Restore'),
        OutlinedButton.icon(onPressed: busy ? null : _restoreFromFile, icon: const Icon(Icons.upload_file_outlined), label: const Text('Restore from a file')),
        const SizedBox(height: Space.xs),
        Text('Works with encrypted (.solvio) and plain (.json) backups, including ones from older versions of Solvio.', style: context.text.labelSmall),
      ]),
    );
  }
}
