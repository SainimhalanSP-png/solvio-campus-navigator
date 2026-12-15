import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:solvio/personal/backup_format.dart';

void main() {
  final sample = {
    'format': backupFormat,
    'version': backupVersion,
    'records': [
      {'id': 'c1', 'kind': 'card', 'refId': 'd1', 'data': {'front': 'a', 'back': 'b'}},
      {'id': 'n1', 'kind': 'annotation', 'refId': 'b1', 'data': {}},
      {'id': 'd1', 'kind': 'deck', 'data': {}},
      {'id': 'b1', 'kind': 'library', 'refId': null, 'data': {}},
    ],
    'files': [
      {'id': 'f1', 'fileName': 'x.png', 'data': base64Encode([1, 2, 3])},
    ],
  };

  test('plain backups round trip', () async {
    final bytes = await encodeBackup(sample);
    expect(isEncryptedBackup(bytes), isFalse);
    expect((await decodeBackup(bytes))['records'], hasLength(4));
  });

  test('encrypted backups need the right passphrase and reject tampering', () async {
    final bytes = await encodeBackup(sample, passphrase: 'a long passphrase', rounds: 100000);
    expect(isEncryptedBackup(bytes), isTrue);
    expect(utf8.decode(bytes, allowMalformed: true).contains('x.png'), isFalse, reason: 'no plaintext file names');
    expect((await decodeBackup(bytes, passphrase: 'a long passphrase'))['files'], hasLength(1));
    await expectLater(decodeBackup(bytes, passphrase: 'wrong one'), throwsA(isA<BackupException>()));
    await expectLater(decodeBackup(bytes), throwsA(isA<BackupException>()));
    final bad = Uint8List.fromList(bytes)..[bytes.length - 5] ^= 1;
    await expectLater(decodeBackup(bad, passphrase: 'a long passphrase'), throwsA(isA<BackupException>()));
  });

  test('version 1 files are upgraded; newer versions and other files are refused', () async {
    final v1 = utf8.encode(jsonEncode({'kind': 'personal-backup', 'version': 1, 'tasks': [{'title': 't'}], 'records': []}));
    final up = await decodeBackup(Uint8List.fromList(v1));
    expect(up['version'], backupVersion);
    expect(up['migratedFrom'], 1);
    expect(up['tasks'], hasLength(1));
    expect(up['files'], isEmpty);
    expect(() => migrateBackup({'format': backupFormat, 'version': backupVersion + 1}), throwsA(isA<BackupException>()));
    await expectLater(decodeBackup(Uint8List.fromList(utf8.encode('{"hello": 1}'))), throwsA(isA<BackupException>()));
    await expectLater(decodeBackup(Uint8List.fromList([1, 2, 3])), throwsA(isA<BackupException>()));
  });

  test('records come out parents first, at any depth, and cycles do not hang', () {
    final deep = [
      {'id': 'c', 'refId': 'b'},
      {'id': 'b', 'refId': 'a'},
      {'id': 'a', 'refId': null},
      {'id': 'x', 'refId': 'y'},
      {'id': 'y', 'refId': 'x'},
      {'id': 'orphan', 'refId': 'gone'},
    ];
    final order = orderRecords(deep).map((r) => r['id']).toList();
    expect(order, hasLength(6));
    expect(order.indexOf('a') < order.indexOf('b') && order.indexOf('b') < order.indexOf('c'), isTrue);
    expect(order, containsAll(['x', 'y', 'orphan']));
  });

  test('ids inside details follow the restore', () {
    final ids = {'h1': 'H1', 'f1': 'F1', 'n1': 'N1', 'p1': 'P1', 'c1': 'C1'};
    expect(remapRecordData('challenge', {'habitId': 'h1'}, ids)['habitId'], 'H1');
    expect(remapRecordData('vault', {'meta': 'x', 'fileId': 'f1'}, ids)['fileId'], 'F1');
    expect(remapRecordData('project', {'courseId': 'c1'}, ids)['courseId'], 'C1');
    final link = remapRecordData('link', {'from': 'note:n1', 'to': 'project:p1'}, ids);
    expect([link['from'], link['to']], ['note:N1', 'project:P1']);
    final j = remapRecordData('journal', {'attachments': [{'id': 'f1', 'name': 'a.png'}]}, ids);
    expect((j['attachments'] as List).first, {'id': 'F1', 'name': 'a.png'});
  });
}
