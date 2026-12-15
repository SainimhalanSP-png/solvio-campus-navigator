import 'package:flutter_test/flutter_test.dart';
import 'package:solvio/personal/personal_search.dart';
import 'package:solvio/personal/reading.dart';
import 'package:solvio/personal/reschedule.dart';
import 'package:solvio/personal/weekly_review.dart';
import 'package:solvio/productivity/note_links.dart';

Map<String, dynamic> block(String id, String date, String start, String end, {bool done = false, String kind = 'study'}) =>
    {'id': id, 'title': id, 'data': {'date': date, 'start': start, 'end': end, 'kind': kind, 'done': done}};

void main() {
  group('smart rescheduling', () {
    final now = DateTime(2026, 12, 14, 14, 3); // Monday 14:03

    test('missed blocks and overdue tasks get the earliest free slot, around busy times', () {
      final moves = proposeMoves(
        now: now,
        blocks: [
          block('missed', '2026-12-13', '10:00', '11:00'),
          block('done', '2026-12-13', '12:00', '13:00', done: true),
          block('break', '2026-12-13', '13:00', '13:10', kind: 'break'),
          block('later', '2026-12-14', '18:00', '19:00'), // still ahead: not moved
          block('ancient', '2026-11-01', '10:00', '11:00'), // older than two weeks
        ],
        tasks: [
          {'id': 't1', 'title': 'Essay', 'dueAt': '2026-12-12T10:00:00', 'priority': 'high', 'done': false},
          {'id': 't2', 'title': 'Done', 'dueAt': '2026-12-12T10:00:00', 'done': true},
          {'id': 't3', 'title': 'Future', 'dueAt': '2026-12-20T10:00:00', 'done': false},
        ],
        busy: {'2026-12-14': [(14 * 60 + 30, 16 * 60)]},
      );
      expect(moves.map((m) => m.id), ['t1', 'missed']);
      // First free start after 14:03 + gap is 14:15, but 14:15–15:00 clashes with 14:30–16:00: goes after it.
      expect(moves[0].start, 16 * 60 + 10);
      expect(moves[0].end - moves[0].start, 45);
      expect(moves[1].start >= moves[0].end + 10, isTrue);
      expect(moves[1].end - moves[1].start, 60);
    });

    test('a full day pushes work to the next day, starting at the day start', () {
      final moves = proposeMoves(
        now: DateTime(2026, 12, 14, 21, 30),
        blocks: [block('m', '2026-12-14', '09:00', '10:00')],
        tasks: const [],
        busy: const {},
      );
      expect(moves.single.day, DateTime(2026, 12, 15));
      expect(moves.single.start, 8 * 60);
    });
  });

  test('weekly review numbers', () {
    final monday = DateTime(2026, 12, 7);
    final s = weekStats(
      monday: monday,
      sessions: [
        {'startedAt': '2026-12-08T09:00:00', 'minutes': 50},
        {'startedAt': '2026-12-01T09:00:00', 'minutes': 20},
      ],
      tasks: [
        {'done': true, 'doneAt': '2026-12-09T10:00:00'},
        {'done': false, 'dueAt': '2026-12-10T10:00:00'},
      ],
      habits: [
        {'targetPerWeek': 5, 'days': ['2026-12-07', '2026-12-08', '2026-12-20']},
      ],
      blocks: [block('a', '2026-12-08', '09:00', '10:00', done: true), block('b', '2026-12-09', '09:00', '10:00')],
      journal: [
        {'data': {'date': '2026-12-08', 'mood': 4}},
        {'data': {'date': '2026-12-09', 'mood': 2}},
      ],
    );
    expect(s['focusMinutes'], 50);
    expect(s['focusPrevious'], 20);
    expect([s['tasksDone'], s['tasksMissed']], [1, 1]);
    expect([s['blocksDone'], s['blocksPlanned']], [1, 2]);
    expect([s['habitHits'], s['habitTarget']], [2, 5]);
    expect(s['moodAverage'], 3.0);
    expect(mondayOf(DateTime(2026, 12, 13)), DateTime(2026, 12, 7));
  });

  test('global personal search: every word must match, titles rank higher, vault never shows', () {
    final hits = searchPersonal(
      'photo synthesis',
      notes: [
        {'id': 'n1', 'title': 'Biology', 'body': 'Photo synthesis happens in chloroplasts'},
        {'id': 'n2', 'title': 'Photo synthesis', 'body': 'summary'},
        {'id': 'n3', 'title': 'Photo album', 'body': ''},
      ],
      records: [
        {'id': 'c1', 'kind': 'card', 'title': 'Q', 'refId': 'd1', 'data': {'front': 'What is photo synthesis?', 'back': 'Light to sugar'}},
        {'id': 'd1', 'kind': 'deck', 'title': 'Bio deck', 'data': {}},
        {'id': 'v1', 'kind': 'vault', 'title': 'photo synthesis', 'data': {'meta': 'x'}},
      ],
      files: [
        {'id': 'f1', 'fileName': 'photo synthesis.pdf'},
        {'id': 'f2', 'fileName': 'solvio-vault-photo synthesis.bin'},
      ],
    );
    expect(hits.first.item['id'], 'n2');
    expect(hits.map((h) => h.item['id']).toSet(), {'n1', 'n2', 'c1', 'f1'});
    expect(hits.firstWhere((h) => h.type == 'card').parent?['title'], 'Bio deck');
    expect(snippetOf('${'a' * 100} needle ${'b' * 100}', 'needle').contains('needle'), isTrue);
  });

  test('linked notes: links, backlinks, renames', () {
    final notes = [
      {'id': '1', 'title': 'Cells', 'body': 'See [[Mitosis]] and [[ mitosis ]] and [[Genes]]'},
      {'id': '2', 'title': 'Mitosis', 'body': 'Part of [[Cells]]'},
      {'id': '3', 'title': 'Other', 'body': 'nothing'},
    ];
    expect(linksIn(notes[0]['body']!), ['Mitosis', 'Genes']);
    expect(backlinksTo('mitosis', notes).map((n) => n['id']), ['1']);
    expect(backlinksTo('Cells', notes, selfId: '1').map((n) => n['id']), ['2']);
    expect(noteTitled('MITOSIS', notes)?['id'], '2');
    expect(renameLinks('Mitosis', 'Cell division', notes), {'1': 'See [[Cell division]] and [[Cell division]] and [[Genes]]'});
  });

  test('reading pace and finish estimate', () {
    final today = DateTime(2026, 12, 14);
    final st = readingStats([
      {'data': {'date': '2026-12-13', 'from': 0, 'to': 28, 'minutes': 60}},
      {'data': {'date': '2026-12-10', 'from': 28, 'to': 56, 'minutes': 60}},
      {'data': {'date': '2026-10-01', 'from': 56, 'to': 60, 'minutes': 0}},
    ], total: 200, progress: 60, today: today);
    expect(st.minutes, 120);
    expect(st.perHour, closeTo(30, 0.01));
    expect(st.perDay, 4);
    expect(st.daysLeft, 35);
  });
}
