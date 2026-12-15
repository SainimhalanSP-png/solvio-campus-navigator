import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:webcrypto/webcrypto.dart';
import 'package:solvio/personal/academic.dart';
import 'package:solvio/personal/flashcards.dart';
import 'package:solvio/personal/goals.dart';
import 'package:solvio/personal/practice.dart';
import 'package:solvio/personal/timeblock.dart';
import 'package:solvio/personal/vault_crypto.dart';

void main() {
  group('spaced repetition', () {
    test('good answers space a card out further each time', () {
      var data = <String, dynamic>{};
      final gaps = <int>[];
      for (var i = 0; i < 4; i++) {
        final s = schedule(data, 2);
        gaps.add(s.interval);
        data = {'ease': s.ease, 'interval': s.interval, 'reps': s.reps};
      }
      expect(gaps.first, 1);
      for (var i = 1; i < gaps.length; i++) {
        expect(gaps[i], greaterThan(gaps[i - 1]));
      }
    });

    test('"again" resets the card and lowers its ease, never below 1.3', () {
      var data = <String, dynamic>{'ease': 1.35, 'interval': 20, 'reps': 5};
      final s = schedule(data, 0);
      expect(s.reps, 0);
      expect(s.interval, 0);
      expect(s.ease, 1.3);
      expect(s.due.difference(DateTime.now()).inMinutes, lessThanOrEqualTo(10));
    });

    test('due cards: no date or a past date', () {
      final cards = [
        <String, dynamic>{'id': '1'},
        <String, dynamic>{'id': '2', 'dueAt': DateTime.now().subtract(const Duration(hours: 1)).toIso8601String()},
        <String, dynamic>{'id': '3', 'dueAt': DateTime.now().add(const Duration(days: 2)).toIso8601String()},
      ];
      expect(cardsDue(cards).map((c) => c['id']), ['1', '2']);
    });
  });

  group('time blocking', () {
    test('work goes into free time, around classes and meals, with breaks', () {
      final work = [Suggestion('Assignment', 'assignment', 60, 9), Suggestion('Revise', 'exam', 90, 8), Suggestion('Cards', 'cards', 20, 5)];
      final busy = [(start: 9 * 60, end: 10 * 60), (start: 12 * 60 + 30, end: 13 * 60 + 30)];
      final p = plan(work: work, busy: busy, dayStart: 8 * 60, dayEnd: 18 * 60, focus: 50, shortBreak: 10);
      for (final b in p) {
        for (final x in busy) {
          expect(b.start < x.end && b.end > x.start, isFalse, reason: '${b.label} clashes with a busy slot');
        }
        expect(b.end - b.start, lessThanOrEqualTo(50 * 3));
      }
      final worked = p.where((b) => b.kind != 'break').fold(0, (s, b) => s + b.end - b.start);
      expect(worked, 60 + 90 + 20);
      expect(p.first.label, 'Assignment', reason: 'most urgent first');
      expect(p.any((b) => b.kind == 'break'), isTrue);
      for (var i = 1; i < p.length; i++) {
        expect(p[i].start, greaterThanOrEqualTo(p[i - 1].end));
      }
    });

    test('nothing is placed past the end of the day', () {
      final p = plan(work: [Suggestion('Long', 'study', 600, 1)], busy: const [], dayStart: 20 * 60, dayEnd: 21 * 60, focus: 50, shortBreak: 10);
      expect(p.every((b) => b.end <= 21 * 60), isTrue);
    });
  });

  group('academics', () {
    test('grade bands pick the highest band reached', () {
      final scale = scaleOf({
        'scale': [
          {'letter': 'F', 'minPercent': 0, 'points': 0},
          {'letter': 'A', 'minPercent': 80, 'points': 10},
          {'letter': 'B', 'minPercent': 60, 'points': 8},
        ],
      });
      expect(bandFor(scale, 85)?.letter, 'A');
      expect(bandFor(scale, 60)?.letter, 'B');
      expect(bandFor(scale, 12)?.letter, 'F');
    });

    test('mastery counts each level as a step', () {
      final units = [
        {
          'data': {
            'topics': [
              {'name': 'a', 'status': 'mastered'},
              {'name': 'b', 'status': 'not_started'},
            ],
          },
        },
      ];
      expect(masteryOf(units), closeTo(0.5, 0.001));
    });

    test('goal progress from milestones or a number', () {
      expect(goalProgress({'data': {'milestones': [{'done': true}, {'done': false}]}}), 0.5);
      expect(goalProgress({'data': {'measure': 'number', 'start': 7, 'target': 9, 'current': 8}}), 0.5);
      expect(goalProgress({'data': {'done': true}}), 1);
    });

    test('short answers are checked ignoring case and spacing', () {
      final q = {'data': {'type': 'short', 'answer': 'Paris  '}};
      expect(isRight(q, ' paris'), isTrue);
      expect(isRight(q, 'Lyon'), isFalse);
      expect(isRight({'data': {'type': 'choice', 'answer': 2}}, 2), isTrue);
    });
  });

  group('vault encryption', () {
    late VaultKey key;
    setUpAll(() async => key = await VaultKey.derive('correct horse battery', List<int>.filled(16, 7)));

    test('PBKDF2-HMAC-SHA256 matches the published test vectors', () async {
      Future<String> derive(int rounds) async {
        final k = await Pbkdf2SecretKey.importRawKey(utf8.encode('password'));
        final bits = await k.deriveBits(256, Hash.sha256, utf8.encode('salt'), rounds);
        return bits.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      }

      expect(await derive(1), '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b');
      expect(await derive(4096), 'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a');
    });

    test('AES-256-GCM round trip, with a fresh nonce every time', () async {
      final plain = Uint8List.fromList(utf8.encode('passport number X1234567'));
      final a = await key.seal(plain);
      final b = await key.seal(plain);
      expect(formatOf(a), 2);
      expect(a.sublist(3, 15), isNot(equals(b.sublist(3, 15))), reason: 'nonces must differ');
      expect(a.length, 3 + 12 + plain.length + 16);
      expect(utf8.decode(await key.open(a)), 'passport number X1234567');
      expect(utf8.decode(a, allowMalformed: true).contains('X1234567'), isFalse);
    });

    test('1,000 seals never repeat a nonce', () async {
      final seen = <String>{};
      for (var i = 0; i < 1000; i++) {
        seen.add(base64Encode((await key.seal(Uint8List(1))).sublist(3, 15)));
      }
      expect(seen.length, 1000);
    });

    test('large files round trip', () async {
      final big = Uint8List.fromList(List<int>.generate(3 * 1024 * 1024, (i) => i % 251));
      expect(await key.open(await key.seal(big)), big);
    });

    test('tampering anywhere and the wrong passphrase are both caught', () async {
      final box = await key.seal(Uint8List.fromList([1, 2, 3, 4]));
      for (final at in [5, 16, box.length - 1]) {
        final bad = Uint8List.fromList(box)..[at] ^= 1;
        await expectLater(key.open(bad), throwsA(isA<VaultException>()), reason: 'byte $at');
      }
      final other = await VaultKey.derive('wrong passphrase', List<int>.filled(16, 7));
      await expectLater(other.open(box), throwsA(isA<VaultException>()));
      // A different salt with the right passphrase is a different key too.
      final salted = await VaultKey.derive('correct horse battery', List<int>.filled(16, 8));
      await expectLater(salted.open(box), throwsA(isA<VaultException>()));
    });

    test('old (v1) vault items still open with the old key, and are recognised', () async {
      final salt = List<int>.filled(16, 3);
      final (enc, mac) = await legacyKeyBytesForTest('old pass phrase', salt);
      final oldBox = sealLegacyForTest(enc, mac, Uint8List.fromList(utf8.encode('from 2026')));
      expect(formatOf(oldBox), 1);
      final old = await VaultKey.deriveLegacy('old pass phrase', salt);
      expect(utf8.decode(await old.open(oldBox)), 'from 2026');
      await expectLater(key.open(oldBox), throwsA(isA<VaultException>()));
      await expectLater(old.seal(Uint8List(1)), throwsA(isA<VaultException>()), reason: 'old keys never write');
    });

    test('text helpers', () async {
      final s = await key.sealText({'name': 'CV.pdf', 'size': 3});
      expect(formatOfText(s), 2);
      expect((await key.openText(s))['name'], 'CV.pdf');
    });
  });
}
