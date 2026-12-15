import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/theme.dart';
import '../planner/planner_screen.dart';
import '../productivity/notes_screen.dart';
import '../ui/components.dart';
import '../ui/media.dart';
import 'academic.dart' show CourseSyllabusScreen;
import 'collections.dart';
import 'flashcards.dart' show DeckScreen;
import 'goals.dart' show GoalScreen;
import 'library.dart' show LibraryItemScreen;
import 'life.dart' show JournalEntryScreen, ExpensesScreen;
import 'personal_screens.dart' show pushPage;
import 'practice.dart' show PracticeScreen;
import 'records.dart';
import 'weekly_review.dart' show WeeklyReviewScreen;
import 'workspace.dart' show ProjectScreen;

/// One search over the whole personal space: notes, tasks, files, courses, projects, decks and cards,
/// journal, library and annotations, goals, practice questions, collections and weekly reviews.
/// Runs on the phone over the person's own data. Vault items are encrypted and never searched.

class Hit {
  Hit({required this.type, required this.title, required this.snippet, required this.score, required this.item, this.parent});
  final String type; // note, task, file, course, or a record kind
  final String title;
  final String snippet;
  final double score;
  final Json item;
  final Json? parent;
}

/// The words people read for each kind of item.
const typeLabels = <String, String>{
  'note': 'Note', 'task': 'Task', 'file': 'File', 'course': 'Course', 'journal': 'Journal', 'expense': 'Expense', 'goal': 'Goal',
  'deck': 'Deck', 'card': 'Flashcard', 'question': 'Question', 'library': 'Library', 'annotation': 'Highlight', 'project': 'Project',
  'concept': 'Concept', 'formula': 'Formula', 'vocab': 'Word', 'mistake': 'Mistake', 'coding': 'Coding problem', 'certificate': 'Certificate',
  'course_progress': 'Online course', 'unit': 'Syllabus unit', 'review': 'Weekly review', 'timeblock': 'Time block',
};

/// Kinds never shown in search: settings, encrypted items, internal links and pointers.
const _hidden = {'vault', 'layout', 'link', 'backup', 'attempt', 'exam', 'reading', 'target', 'budget', 'challenge'};

/// All text inside a record's details, flattened (for matching and snippets).
String recordText(Json r) {
  final b = StringBuffer();
  void walk(Object? v) {
    if (v is String) {
      if (v.length < 2000) b.write('$v ');
    } else if (v is Map) {
      for (final e in v.entries) {
        if (e.key == 'meta' || e.key == 'id' || e.key.toString().endsWith('Id')) continue;
        walk(e.value);
      }
    } else if (v is List) {
      for (final x in v) {
        walk(x);
      }
    }
  }

  walk(r['data']);
  return b.toString();
}

/// Pure (tested): scores every item against [query]. All words must match; title matches and whole-word
/// matches count more.
List<Hit> searchPersonal(String query, {List<Json> notes = const [], List<Json> tasks = const [], List<Json> files = const [], List<Json> courses = const [], List<Json> records = const []}) {
  final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return const [];
  final byId = {for (final r in records) r.s('id'): r};
  final out = <Hit>[];

  void consider(String type, String title, String body, Json item, {Json? parent}) {
    final t = title.toLowerCase(), all = '$t ${body.toLowerCase()}';
    var score = 0.0;
    for (final w in words) {
      if (!all.contains(w)) return;
      score += t.contains(w) ? 3 : 1;
      if (RegExp('\\b${RegExp.escape(w)}\\b').hasMatch(all)) score += 0.5;
    }
    if (t == query.toLowerCase().trim()) score += 5;
    out.add(Hit(type: type, title: title.isEmpty ? (typeLabels[type] ?? type) : title, snippet: snippetOf(body, words.first), score: score, item: item, parent: parent));
  }

  for (final n in notes) {
    consider('note', n.s('title'), n.s('body'), n);
  }
  for (final t in tasks) {
    consider('task', t.s('title'), t.s('notes'), t);
  }
  for (final f in files) {
    if (f.s('fileName').startsWith('solvio-vault-') || f.s('fileName').startsWith('solvio-backup-')) continue;
    consider('file', f.s('fileName'), f.s('contentType'), f);
  }
  for (final c in courses) {
    consider('course', [c.s('code'), c.s('name')].where((s) => s.isNotEmpty).join(' '), '${c.s('teacher')} ${c.s('notes')} ${c.s('termName')}', c);
  }
  for (final r in records) {
    final kind = r.s('kind');
    if (_hidden.contains(kind)) continue;
    consider(kind, r.s('title'), '${recordText(r)} ${r.s('tags')}', r, parent: r.so('refId') == null ? null : byId[r.s('refId')]);
  }
  out.sort((a, b) => b.score.compareTo(a.score));
  return out;
}

/// About 120 characters around the first match.
String snippetOf(String text, String word) {
  final clean = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (clean.isEmpty) return '';
  final i = clean.toLowerCase().indexOf(word.toLowerCase());
  if (i < 0) return clean.length > 120 ? '${clean.substring(0, 117)}…' : clean;
  final start = (i - 40).clamp(0, clean.length);
  final end = (i + 80).clamp(0, clean.length);
  return '${start > 0 ? '…' : ''}${clean.substring(start, end)}${end < clean.length ? '…' : ''}';
}

IconData hitIcon(String type) => switch (type) {
      'note' => Icons.sticky_note_2_outlined,
      'task' => Icons.task_alt,
      'file' => Icons.insert_drive_file_outlined,
      'course' => Icons.class_outlined,
      'journal' => Icons.auto_stories_outlined,
      'expense' => Icons.account_balance_wallet_outlined,
      'goal' => Icons.flag_outlined,
      'deck' || 'card' => Icons.style_outlined,
      'question' => Icons.quiz_outlined,
      'library' => Icons.local_library_outlined,
      'annotation' => Icons.format_quote,
      'project' => Icons.work_outline,
      'review' => Icons.rate_review_outlined,
      _ => Icons.circle_outlined,
    };

class PersonalSearchScreen extends ConsumerStatefulWidget {
  const PersonalSearchScreen({super.key});

  @override
  ConsumerState<PersonalSearchScreen> createState() => _PersonalSearchState();
}

class _PersonalSearchState extends ConsumerState<PersonalSearchScreen> {
  final _q = TextEditingController();
  String? _type;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  void _open(Hit h) {
    final i = h.item;
    if (h.type == 'file') {
      openFileViewer(context, id: i.s('id'), name: i.s('fileName'), type: i.s('contentType'), size: i.i('sizeBytes'));
      return;
    }
    final Widget? page = switch (h.type) {
      'note' => NoteEditor(note: i),
      'task' => const PlannerScreen(),
      'course' => CourseSyllabusScreen(course: i),
      'journal' => JournalEntryScreen(entry: i),
      'expense' => const ExpensesScreen(),
      'goal' => GoalScreen(id: i.s('id')),
      'deck' => DeckScreen(deck: i),
      'card' => h.parent == null ? null : DeckScreen(deck: h.parent!),
      'question' => const PracticeScreen(),
      'library' => LibraryItemScreen(id: i.s('id')),
      'annotation' => h.parent == null ? null : LibraryItemScreen(id: h.parent!.s('id')),
      'project' => ProjectScreen(id: i.s('id')),
      'review' => const WeeklyReviewScreen(),
      _ => collections.where((c) => c.kind == h.type).map((c) => CollectionScreen(spec: c)).firstOrNull,
    };
    if (page != null) pushPage(context, page);
  }

  @override
  Widget build(BuildContext context) {
    final notes = asJsonList(ref.watch(getJson('/me/notes')).valueOrNull);
    final tasks = asJsonList(ref.watch(getJson('/me/tasks')).valueOrNull);
    final files = asJsonList(ref.watch(getJson('/me/files')).valueOrNull);
    final records = asJsonList(ref.watch(getJson('/personal/records')).valueOrNull);
    final overview = (ref.watch(getJson(overviewPath)).valueOrNull as Map?)?.cast<String, dynamic>();
    final courses = [for (final t in overview?.l('terms') ?? const <Json>[]) ...t.l('courses')];
    final hits = searchPersonal(_q.text, notes: notes, tasks: tasks, files: files, courses: courses, records: records);
    final types = {for (final h in hits) h.type}.toList()..sort();
    final shown = _type == null ? hits : hits.where((h) => h.type == _type).toList();
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _q,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(hintText: 'Search notes, tasks, files, cards…', border: InputBorder.none, filled: false),
          onChanged: (_) => setState(() => _type = null),
        ),
        actions: [
          if (_q.text.isNotEmpty) IconButton(tooltip: 'Clear', icon: const Icon(Icons.close), onPressed: () => setState(() => _q.clear())),
        ],
      ),
      body: ListView(padding: Space.page.copyWith(bottom: 96), children: [
        Readable(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_q.text.trim().isEmpty)
              const EmptyState(
                icon: Icons.search,
                title: 'Search your personal space',
                message: 'Notes, tasks, files, courses, projects, flashcards, journal, library highlights, goals and more. Vault items stay encrypted and are not searched.',
              )
            else if (hits.isEmpty)
              EmptyState(icon: Icons.search_off, title: 'Nothing matches "${_q.text.trim()}"', message: 'Try fewer or shorter words.')
            else ...[
              if (types.length > 1)
                SizedBox(
                  height: 44,
                  child: ListView(scrollDirection: Axis.horizontal, children: [
                    ChoiceChip(label: Text('All ${hits.length}'), selected: _type == null, onSelected: (_) => setState(() => _type = null)),
                    for (final t in types)
                      Padding(
                        padding: const EdgeInsets.only(left: Space.xs),
                        child: ChoiceChip(
                          label: Text('${typeLabels[t] ?? t} ${hits.where((h) => h.type == t).length}'),
                          selected: _type == t,
                          onSelected: (_) => setState(() => _type = _type == t ? null : t),
                        ),
                      ),
                  ]),
                ),
              const SizedBox(height: Space.sm),
              Semantics(liveRegion: true, child: Text('${shown.length} result${shown.length == 1 ? '' : 's'}', style: context.text.labelMedium)),
              for (final h in shown.take(200))
                Bleed(child: ListTile(
                  contentPadding: tileInset,
                  leading: Icon(hitIcon(h.type)),
                  title: Text(h.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    [typeLabels[h.type] ?? h.type, if (h.parent != null) h.parent!.s('title'), if (h.snippet.isNotEmpty) h.snippet].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => _open(h),
                )),
            ],
          ]),
        ),
      ]),
    );
  }
}
