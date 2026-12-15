import 'dart:convert';
import 'dart:typed_data';

import 'vault_crypto.dart';

/// The personal backup file, version 2.
///
/// A JSON document holding everything in a personal space:
/// - settings, courses (with marks and weekly classes) and day-by-day attendance;
/// - tasks, notes, habits (with every ticked day) and focus sessions;
/// - every personal record (journal, expenses, flashcards, goals, projects, library, vault entries…);
/// - the files themselves (journal attachments, documents, and the vault's encrypted files, still encrypted).
///
/// Optionally the whole document is encrypted with a passphrase (AES-256-GCM, PBKDF2 key, see vault_crypto):
///   "SVB" | 0x02 | salt (16) | rounds (4, big-endian) | sealed JSON
/// Old version-1 files (plain JSON, no files or attendance) are upgraded on import by [migrateBackup].
const backupVersion = 2;
const backupFormat = 'solvio-personal-backup';
const _magic = [0x53, 0x56, 0x42, 0x02]; // "SVB" v2

class BackupException implements Exception {
  const BackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

bool isEncryptedBackup(Uint8List bytes) =>
    bytes.length > 24 && bytes[0] == _magic[0] && bytes[1] == _magic[1] && bytes[2] == _magic[2] && bytes[3] == _magic[3];

/// Serialises [backup]; encrypted when [passphrase] is given.
Future<Uint8List> encodeBackup(Map<String, dynamic> backup, {String? passphrase, int rounds = kdfRounds}) async {
  final json = Uint8List.fromList(utf8.encode(jsonEncode(backup)));
  if (passphrase == null || passphrase.isEmpty) return json;
  final salt = randomBytes(16);
  final key = await VaultKey.derive(passphrase, salt, rounds: rounds);
  final sealed = await key.seal(json);
  final header = Uint8List(4 + 16 + 4)
    ..setAll(0, _magic)
    ..setAll(4, salt);
  ByteData.sublistView(header).setUint32(20, rounds);
  return Uint8List.fromList([...header, ...sealed]);
}

/// Reads a backup file (plain or encrypted, version 1 or 2) and returns it upgraded to the current version.
Future<Map<String, dynamic>> decodeBackup(Uint8List bytes, {String? passphrase}) async {
  Uint8List json = bytes;
  if (isEncryptedBackup(bytes)) {
    if (passphrase == null || passphrase.isEmpty) throw const BackupException('This backup is encrypted. Enter its passphrase.');
    final salt = bytes.sublist(4, 20);
    final rounds = ByteData.sublistView(bytes, 20, 24).getUint32(0);
    if (rounds < 100000 || rounds > 10000000) throw const BackupException("This backup's header is damaged.");
    final key = await VaultKey.derive(passphrase, salt, rounds: rounds);
    try {
      json = await key.open(Uint8List.sublistView(bytes, 24));
    } on VaultException {
      throw const BackupException('Wrong passphrase, or the backup file was changed.');
    }
  }
  Map<String, dynamic> map;
  try {
    map = (jsonDecode(utf8.decode(json)) as Map).cast<String, dynamic>();
  } catch (_) {
    throw const BackupException("That file isn't a Solvio personal backup.");
  }
  return migrateBackup(map);
}

/// Upgrades older backups to the current layout. Newer ones than this app understands are refused, rather
/// than half-restored.
Map<String, dynamic> migrateBackup(Map<String, dynamic> b) {
  // Version 1: {kind: personal-backup, version: 1, overview, records, tasks, notes, habits}.
  if (b['kind'] == 'personal-backup' && (b['version'] ?? 1) == 1) {
    return {
      'format': backupFormat,
      'version': backupVersion,
      'exportedAt': b['exportedAt'],
      'migratedFrom': 1,
      'settings': null,
      'overview': b['overview'],
      'attendance': const [],
      'tasks': b['tasks'] ?? const [],
      'notes': b['notes'] ?? const [],
      'habits': b['habits'] ?? const [],
      'sessions': const [],
      'records': b['records'] ?? const [],
      'files': const [],
    };
  }
  if (b['format'] != backupFormat) throw const BackupException("That file isn't a Solvio personal backup.");
  final v = (b['version'] as num?)?.toInt() ?? 0;
  if (v > backupVersion) throw const BackupException('This backup was made by a newer version of Solvio. Update the app, then restore it.');
  if (v < 2) throw const BackupException('This backup is in an unknown format.');
  return b;
}

/// Records in an order where every item comes after the item it belongs to (decks before cards, books before
/// notes on them), so links can be remapped as they're created. Items whose parent isn't in the backup keep
/// their place at the end; cycles can't hang the restore.
List<Map<String, dynamic>> orderRecords(List<Map<String, dynamic>> records) {
  final byId = {for (final r in records) '${r['id']}': r};
  final out = <Map<String, dynamic>>[];
  final state = <String, int>{}; // 1 visiting, 2 done
  void visit(Map<String, dynamic> r) {
    final id = '${r['id']}';
    if (state[id] == 2) return;
    if (state[id] == 1) return; // cycle: stop here
    state[id] = 1;
    final parent = r['refId'] == null ? null : byId['${r['refId']}'];
    if (parent != null) visit(parent);
    state[id] = 2;
    out.add(r);
  }

  for (final r in records) {
    visit(r);
  }
  return out;
}

/// The ids inside a record's details that point at other things, rewritten to their new ids after a restore.
Map<String, dynamic> remapRecordData(String kind, Map<String, dynamic> data, Map<String, String> ids) {
  String m(Object? v) => ids['$v'] ?? '$v';
  String node(Object? v) {
    final s = '$v';
    final i = s.indexOf(':');
    return i < 0 ? m(s) : '${s.substring(0, i + 1)}${m(s.substring(i + 1))}';
  }

  final d = Map<String, dynamic>.from(data);
  switch (kind) {
    case 'challenge':
      if (d['habitId'] != null) d['habitId'] = m(d['habitId']);
    case 'project':
      if (d['courseId'] != null) d['courseId'] = m(d['courseId']);
    case 'link':
      d['from'] = node(d['from']);
      d['to'] = node(d['to']);
    case 'vault':
      if (d['fileId'] != null) d['fileId'] = m(d['fileId']);
    case 'journal':
      final files = d['attachments'];
      if (files is List) {
        d['attachments'] = [
          for (final f in files)
            if (f is Map) {...f.cast<String, dynamic>(), 'id': m(f['id'])} else f,
        ];
      }
  }
  return d;
}

/// Kinds that are never copied by a restore: pointers to server backups belong to the old account.
const skipOnRestore = {'backup'};
