// Linked notes: write [[Another note]] in a note to link to it. Links are matched by title, ignoring case
// and extra spaces; a link to a title that doesn't exist yet offers to create that note.

final _link = RegExp(r'\[\[([^\[\]\n]{1,200})\]\]');

String normTitle(String t) => t.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// The titles a note links to, in order, without repeats.
List<String> linksIn(String body) {
  final seen = <String>{};
  final out = <String>[];
  for (final m in _link.allMatches(body)) {
    final t = m.group(1)!.trim();
    if (t.isNotEmpty && seen.add(normTitle(t))) out.add(t);
  }
  return out;
}

/// Notes that link to [title] (excluding the note itself, by [selfId]).
List<Map<String, dynamic>> backlinksTo(String title, List<Map<String, dynamic>> notes, {String? selfId}) {
  final key = normTitle(title);
  if (key.isEmpty) return const [];
  return notes.where((n) => n['id'] != selfId && linksIn('${n['body'] ?? ''}').any((t) => normTitle(t) == key)).toList();
}

/// The note with this title, if any (the most recently updated wins when two share a title).
Map<String, dynamic>? noteTitled(String title, List<Map<String, dynamic>> notes) {
  final key = normTitle(title);
  final matches = notes.where((n) => normTitle('${n['title'] ?? ''}') == key).toList()
    ..sort((a, b) => '${b['updatedAt'] ?? ''}'.compareTo('${a['updatedAt'] ?? ''}'));
  return matches.firstOrNull;
}

/// When a note is renamed, rewrites [[Old title]] links in other notes' bodies. Returns id → new body for
/// the notes that changed.
Map<String, String> renameLinks(String from, String to, List<Map<String, dynamic>> notes) {
  final key = normTitle(from);
  final out = <String, String>{};
  if (key.isEmpty || to.trim().isEmpty || normTitle(to) == key) return out;
  for (final n in notes) {
    final body = '${n['body'] ?? ''}';
    final next = body.replaceAllMapped(_link, (m) => normTitle(m.group(1)!) == key ? '[[${to.trim()}]]' : m.group(0)!);
    if (next != body) out['${n['id']}'] = next;
  }
  return out;
}
