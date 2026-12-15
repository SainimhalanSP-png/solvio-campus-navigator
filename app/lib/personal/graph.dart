import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/theme.dart';
import '../productivity/notes_screen.dart';
import '../ui/components.dart';
import 'library.dart';
import 'personal_screens.dart' show PersonalCourseScreen, courseLabel, pushPage;
import 'records.dart';
import 'workspace.dart' show ProjectScreen;

/// Knowledge graph: subjects, notes, concepts, library resources and projects as connected nodes.
/// Some links come on their own (a note filed under a subject, a unit's subject); the rest you draw.
/// It also suggests links it can see, like a note that mentions a concept by name.

class GNode {
  GNode(this.id, this.type, this.label, {this.record});
  final String id; // "<type>:<id>"
  final String type; // subject, note, concept, resource, project
  final String label;
  final Json? record;
  Offset pos = Offset.zero;
  Offset vel = Offset.zero;
}

class GEdge {
  GEdge(this.a, this.b, {this.record, this.why});
  final String a, b;
  final Json? record; // a saved "link" record; null when the link is implied
  final String? why; // for suggestions
}

const nodeTypes = <(String, String, IconData)>[
  ('subject', 'Subjects', Icons.school_outlined),
  ('note', 'Notes', Icons.sticky_note_2_outlined),
  ('concept', 'Concepts', Icons.lightbulb_outline),
  ('resource', 'Resources', Icons.local_library_outlined),
  ('project', 'Projects', Icons.rocket_launch_outlined),
];

Color nodeColor(BuildContext context, String type) => switch (type) {
      'subject' => context.colors.primary,
      'note' => context.tones.info,
      'concept' => context.tones.warning,
      'resource' => context.tones.success,
      _ => context.tones.accent,
    };

IconData nodeIcon(String type) => nodeTypes.firstWhere((t) => t.$1 == type, orElse: () => nodeTypes.first).$3;

({List<GNode> nodes, List<GEdge> edges, List<GEdge> suggestions}) buildGraph({
  required Json? overview,
  required List<Json> notes,
  required List<Json> concepts,
  required List<Json> library,
  required List<Json> projects,
  required List<Json> links,
}) {
  final nodes = <String, GNode>{};
  if (overview != null) {
    for (final t in overview.l('terms')) {
      for (final c in t.l('courses')) {
        nodes['subject:${c.s('id')}'] = GNode('subject:${c.s('id')}', 'subject', courseLabel(c), record: c);
      }
    }
  }
  for (final n in notes) {
    nodes['note:${n.s('id')}'] = GNode('note:${n.s('id')}', 'note', n.s('title').isEmpty ? 'Untitled note' : n.s('title'), record: n);
  }
  for (final c in concepts) {
    nodes['concept:${c.s('id')}'] = GNode('concept:${c.s('id')}', 'concept', c.s('title'), record: c);
  }
  for (final r in library) {
    nodes['resource:${r.s('id')}'] = GNode('resource:${r.s('id')}', 'resource', r.s('title'), record: r);
  }
  for (final p in projects) {
    nodes['project:${p.s('id')}'] = GNode('project:${p.s('id')}', 'project', p.s('title'), record: p);
  }
  final edges = <GEdge>[];
  final seen = <String>{};
  void add(String a, String b, {Json? record}) {
    if (a == b || !nodes.containsKey(a) || !nodes.containsKey(b)) return;
    final k = ([a, b]..sort()).join('|');
    if (seen.add(k)) edges.add(GEdge(a, b, record: record));
  }

  for (final n in notes) {
    if (n.so('courseId') != null) add('note:${n.s('id')}', 'subject:${n.s('courseId')}');
  }
  for (final p in projects) {
    if (p.data.so('courseId') != null) add('project:${p.s('id')}', 'subject:${p.data.s('courseId')}');
  }
  for (final l in links) {
    add(l.data.s('from'), l.data.s('to'), record: l);
  }

  // Suggestions: one node's name appears in another's text, or they share a tag.
  final suggestions = <GEdge>[];
  String text(GNode n) => switch (n.type) {
        'note' => '${n.label} ${n.record?.s('body')}',
        'concept' => '${n.label} ${n.record?.data.s('about')}',
        'resource' => '${n.label} ${n.record?.data.s('notes')} ${n.record?.s('tags')}',
        'project' => '${n.label} ${n.record?.data.s('about')}',
        _ => '${n.label} ${n.record?.s('name')}',
      }
          .toLowerCase();
  Set<String> tags(GNode n) => (n.record?.s('tags') ?? '').toLowerCase().split(',').map((t) => t.trim()).where((t) => t.isNotEmpty).toSet();
  final list = nodes.values.toList();
  for (var i = 0; i < list.length; i++) {
    for (var j = i + 1; j < list.length; j++) {
      final a = list[i], b = list[j];
      final k = ([a.id, b.id]..sort()).join('|');
      if (seen.contains(k)) continue;
      String? why;
      final an = a.label.toLowerCase().trim(), bn = b.label.toLowerCase().trim();
      if (an.length >= 4 && text(b).contains(an)) {
        why = '"${b.label}" mentions ${a.label}';
      } else if (bn.length >= 4 && text(a).contains(bn)) {
        why = '"${a.label}" mentions ${b.label}';
      } else {
        final shared = tags(a).intersection(tags(b));
        if (shared.isNotEmpty) why = 'Both tagged #${shared.first}';
      }
      if (why != null) suggestions.add(GEdge(a.id, b.id, why: why));
    }
  }
  return (nodes: list, edges: edges, suggestions: suggestions.take(12).toList());
}

/// Force-directed layout (Fruchterman–Reingold), deterministic for a given graph.
void layout(List<GNode> nodes, List<GEdge> edges, Size size) {
  if (nodes.isEmpty) return;
  final rnd = math.Random(nodes.length * 31 + edges.length);
  final c = Offset(size.width / 2, size.height / 2);
  for (final (i, n) in nodes.indexed) {
    final a = i / nodes.length * 2 * math.pi;
    n.pos = c + Offset(math.cos(a), math.sin(a)) * (size.shortestSide * 0.35) + Offset(rnd.nextDouble() * 10, rnd.nextDouble() * 10);
  }
  final byId = {for (final n in nodes) n.id: n};
  final k = math.sqrt(size.width * size.height / nodes.length) * 0.75;
  var temp = size.width / 8;
  for (var it = 0; it < 220; it++) {
    for (final n in nodes) {
      n.vel = Offset.zero;
    }
    for (var i = 0; i < nodes.length; i++) {
      for (var j = i + 1; j < nodes.length; j++) {
        var d = nodes[i].pos - nodes[j].pos;
        var dist = d.distance;
        if (dist < 0.01) {
          d = const Offset(0.1, 0.1);
          dist = 0.14;
        }
        final f = d / dist * (k * k / dist);
        nodes[i].vel += f;
        nodes[j].vel -= f;
      }
    }
    for (final e in edges) {
      final a = byId[e.a], b = byId[e.b];
      if (a == null || b == null) continue;
      final d = a.pos - b.pos;
      final dist = math.max(0.01, d.distance);
      final f = d / dist * (dist * dist / k);
      a.vel -= f;
      b.vel += f;
    }
    for (final n in nodes) {
      n.vel += (c - n.pos) * 0.02; // gentle pull to the middle keeps islands on screen
      final v = n.vel.distance;
      final step = v == 0 ? Offset.zero : n.vel / v * math.min(v, temp);
      n.pos = Offset((n.pos.dx + step.dx).clamp(40, size.width - 40), (n.pos.dy + step.dy).clamp(30, size.height - 30));
    }
    temp *= 0.975;
  }
}

class KnowledgeGraphScreen extends ConsumerStatefulWidget {
  const KnowledgeGraphScreen({super.key});

  @override
  ConsumerState<KnowledgeGraphScreen> createState() => _GraphState();
}

class _GraphState extends ConsumerState<KnowledgeGraphScreen> {
  final _hidden = <String>{};
  String? _selected;
  var _asList = false;
  String? _layoutKey;

  @override
  Widget build(BuildContext context) {
    final overview = (ref.watch(getJson(overviewPath)).valueOrNull as Map?)?.cast<String, dynamic>();
    final notes = asJsonList(ref.watch(getJson('/me/notes')).valueOrNull);
    final concepts = watchRecords(ref, 'concept').valueOrNull ?? const <Json>[];
    final library = watchRecords(ref, 'library').valueOrNull ?? const <Json>[];
    final projects = watchRecords(ref, 'project').valueOrNull ?? const <Json>[];
    final links = watchRecords(ref, 'link');
    final g = buildGraph(overview: overview, notes: notes, concepts: concepts, library: library, projects: projects, links: links.valueOrNull ?? const []);
    final nodes = g.nodes.where((n) => !_hidden.contains(n.type)).toList();
    final ids = {for (final n in nodes) n.id};
    final edges = g.edges.where((e) => ids.contains(e.a) && ids.contains(e.b)).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Knowledge graph'),
        actions: [
          IconButton(
            tooltip: _asList ? 'Show as a graph' : 'Show as a list',
            icon: Icon(_asList ? Icons.hub_outlined : Icons.view_list_outlined),
            onPressed: () => setState(() => _asList = !_asList),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(heroTag: null, onPressed: () => _addConcept(context), icon: const Icon(Icons.lightbulb_outline), label: const Text('Concept')),
      body: AsyncView(links, onRetry: () => ref.invalidate(getJson(recordsPath('link'))), builder: (_) {
        if (g.nodes.isEmpty) {
          return EmptyState(
            icon: Icons.hub_outlined,
            title: 'Nothing to connect yet',
            message: 'Add courses, notes, library items, projects or concepts. They appear here as a map you can link together.',
            actionLabel: 'Add a concept',
            onAction: () => _addConcept(context),
          );
        }
        return Column(children: [
          SizedBox(
            height: 52,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6), children: [
              for (final t in nodeTypes)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    avatar: Icon(t.$3, size: 18, color: nodeColor(context, t.$1)),
                    label: Text('${t.$2} (${g.nodes.where((n) => n.type == t.$1).length})'),
                    selected: !_hidden.contains(t.$1),
                    onSelected: (v) => setState(() => v ? _hidden.remove(t.$1) : _hidden.add(t.$1)),
                  ),
                ),
            ]),
          ),
          Expanded(child: _asList ? _list(context, nodes, edges, g.suggestions) : _graph(context, nodes, edges, g.suggestions)),
        ]);
      }),
    );
  }

  Widget _graph(BuildContext context, List<GNode> nodes, List<GEdge> edges, List<GEdge> suggestions) {
    return LayoutBuilder(builder: (context, box) {
      final size = Size(math.max(box.maxWidth, 200.0 + nodes.length * 18), math.max(box.maxHeight, 200.0 + nodes.length * 14));
      final key = '${nodes.map((n) => n.id).join()}|${edges.length}|$size';
      if (_layoutKey != key) {
        layout(nodes, edges, size);
        _layoutKey = key;
        _positions = {for (final n in nodes) n.id: n.pos};
      } else {
        for (final n in nodes) {
          n.pos = _positions[n.id] ?? n.pos;
        }
      }
      final byId = {for (final n in nodes) n.id: n};
      final sel = _selected == null ? null : byId[_selected];
      final neighbours = sel == null ? const <String>{} : {for (final e in edges) if (e.a == sel.id) e.b else if (e.b == sel.id) e.a};
      return Stack(children: [
        InteractiveViewer(
          constrained: false,
          boundaryMargin: const EdgeInsets.all(200),
          minScale: 0.3,
          maxScale: 3,
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: Stack(children: [
              Positioned.fill(child: CustomPaint(painter: _EdgePainter(edges: edges, byId: byId, selected: sel?.id, color: context.colors.outline, highlight: context.colors.primary))),
              for (final n in nodes)
                Positioned(
                  left: n.pos.dx - 60,
                  top: n.pos.dy - 16,
                  width: 120,
                  child: Center(
                    child: Opacity(
                      opacity: sel == null || sel.id == n.id || neighbours.contains(n.id) ? 1 : 0.35,
                      child: Semantics(
                        button: true,
                        label: '${nodeTypes.firstWhere((t) => t.$1 == n.type, orElse: () => nodeTypes.first).$2.replaceFirst(RegExp(r's$'), '')}: ${n.label}',
                        child: ActionChip(
                          visualDensity: VisualDensity.compact,
                          avatar: Icon(nodeIcon(n.type), size: 16, color: nodeColor(context, n.type)),
                          label: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 80), child: Text(n.label, overflow: TextOverflow.ellipsis)),
                          side: BorderSide(color: sel?.id == n.id ? context.colors.primary : nodeColor(context, n.type).withValues(alpha: 0.5), width: sel?.id == n.id ? 2 : 1),
                          onPressed: () {
                            setState(() => _selected = _selected == n.id ? null : n.id);
                            if (_selected != null) _nodeSheet(context, n, byId, edges, suggestions);
                          },
                        ),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
        ),
        if (suggestions.isNotEmpty)
          Positioned(
            left: 16,
            right: 16,
            bottom: 88,
            child: Center(
              child: FilledButton.tonalIcon(
                onPressed: () => _suggestionsSheet(context, suggestions, {for (final n in nodes) n.id: n}),
                icon: const Icon(Icons.auto_awesome),
                label: Text('${suggestions.length} suggested connection${suggestions.length == 1 ? '' : 's'}'),
              ),
            ),
          ),
      ]);
    });
  }

  Map<String, Offset> _positions = {};

  Widget _list(BuildContext context, List<GNode> nodes, List<GEdge> edges, List<GEdge> suggestions) {
    final byId = {for (final n in nodes) n.id: n};
    return ListView(padding: Space.page.copyWith(bottom: 96), children: [
      Readable(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (suggestions.isNotEmpty)
            OutlinedButton.icon(onPressed: () => _suggestionsSheet(context, suggestions, byId), icon: const Icon(Icons.auto_awesome), label: Text('${suggestions.length} suggested connections')),
          for (final n in nodes)
            Bleed(child: ListTile(
              contentPadding: tileInset,
              leading: Icon(nodeIcon(n.type), color: nodeColor(context, n.type)),
              title: Text(n.label),
              subtitle: Text(() {
                final linked = [for (final e in edges) if (e.a == n.id) byId[e.b]?.label else if (e.b == n.id) byId[e.a]?.label].whereType<String>().toList();
                return linked.isEmpty ? 'Not connected' : 'Linked to ${linked.join(', ')}';
              }()),
              onTap: () => _nodeSheet(context, n, byId, edges, suggestions),
            )),
        ]),
      ),
    ]);
  }

  Future<void> _nodeSheet(BuildContext context, GNode n, Map<String, GNode> byId, List<GEdge> edges, List<GEdge> suggestions) async {
    final mine = edges.where((e) => e.a == n.id || e.b == n.id).toList();
    await showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(nodeIcon(n.type), color: nodeColor(ctx, n.type)),
            const SizedBox(width: Space.sm),
            Expanded(child: Text(n.label, style: ctx.text.titleLarge)),
          ]),
          if (n.type == 'concept' && n.record!.data.s('about').isNotEmpty) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Text(n.record!.data.s('about'))),
          const SizedBox(height: Space.md),
          Text('Connections', style: ctx.text.titleSmall),
          if (mine.isEmpty) Text('None yet.', style: ctx.text.bodySmall),
          for (final e in mine)
            Builder(builder: (_) {
              final other = byId[e.a == n.id ? e.b : e.a];
              if (other == null) return const SizedBox.shrink();
              return Bleed(child: ListTile(
                contentPadding: tileInset,
                leading: Icon(nodeIcon(other.type), color: nodeColor(ctx, other.type)),
                title: Text(other.label),
                subtitle: e.record == null ? const Text('Linked automatically') : (e.record!.data.s('label').isEmpty ? null : Text(e.record!.data.s('label'))),
                trailing: e.record == null ? null : IconButton(tooltip: 'Remove link', icon: const Icon(Icons.link_off), onPressed: () => guard(ctx, () => deleteRecord(ref, e.record!)).then((_) => ctx.mounted ? Navigator.pop(ctx) : null)),
              ));
            }),
          const SizedBox(height: Space.sm),
          OutlinedButton.icon(onPressed: () => _connect(ctx, n, byId.values.toList()), icon: const Icon(Icons.add_link), label: const Text('Connect to…')),
          const SizedBox(height: Space.xs),
          FilledButton.tonalIcon(onPressed: () => _openNode(ctx, n), icon: const Icon(Icons.open_in_new), label: const Text('Open')),
          if (n.type == 'concept')
            TextButton(
              onPressed: () async {
                if (await confirmDelete(ctx, ref, n.record!, what: 'this concept') && ctx.mounted) Navigator.pop(ctx);
              },
              child: Text('Delete concept', style: TextStyle(color: ctx.colors.error)),
            ),
        ]));
    if (mounted) setState(() => _selected = null);
  }

  void _openNode(BuildContext context, GNode n) {
    switch (n.type) {
      case 'subject':
        pushPage(context, PersonalCourseScreen(courseId: n.record!.s('id')));
      case 'note':
        pushPage(context, NoteEditor(note: n.record));
      case 'resource':
        pushPage(context, LibraryItemScreen(id: n.record!.s('id')));
      case 'project':
        pushPage(context, ProjectScreen(id: n.record!.s('id')));
      default:
        _addConcept(context, n.record);
    }
  }

  Future<void> _connect(BuildContext context, GNode from, List<GNode> all) async {
    final label = TextEditingController();
    var q = '';
    final target = await showAppSheet<GNode>(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
          final options = all.where((o) => o.id != from.id && (q.isEmpty || o.label.toLowerCase().contains(q.toLowerCase()))).take(40).toList();
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Connect ${from.label} to…', style: ctx.text.titleLarge),
            const SizedBox(height: Space.sm),
            TextField(controller: label, decoration: const InputDecoration(labelText: 'How they relate (optional)', hintText: 'e.g. builds on, example of, used in')),
            const SizedBox(height: Space.sm),
            SearchField(hint: 'Search', onChanged: (v) => setState(() => q = v.trim())),
            for (final o in options)
              Bleed(child: ListTile(contentPadding: tileInset, leading: Icon(nodeIcon(o.type), color: nodeColor(ctx, o.type)), title: Text(o.label), onTap: () => Navigator.pop(ctx, o))),
          ]);
        }));
    if (target == null || !context.mounted) return;
    await guard(context, () => saveRecord(ref, kind: 'link', title: '${from.label} → ${target.label}', data: {'from': from.id, 'to': target.id, 'label': label.text.trim()}));
  }

  Future<void> _suggestionsSheet(BuildContext context, List<GEdge> suggestions, Map<String, GNode> byId) async {
    await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Suggested connections', style: ctx.text.titleLarge),
            Text('Found from names mentioned in your notes and from shared tags.', style: ctx.text.bodySmall),
            const SizedBox(height: Space.sm),
            for (final s in suggestions)
              if (byId[s.a] != null && byId[s.b] != null)
                Bleed(child: ListTile(
                  contentPadding: tileInset,
                  title: Text('${byId[s.a]!.label}  ↔  ${byId[s.b]!.label}'),
                  subtitle: Text(s.why ?? ''),
                  trailing: IconButton(
                    tooltip: 'Connect them',
                    icon: const Icon(Icons.add_link),
                    onPressed: () async {
                      final ok = await guard(ctx, () => saveRecord(ref, kind: 'link', title: '${byId[s.a]!.label} → ${byId[s.b]!.label}', data: {'from': s.a, 'to': s.b, 'label': ''}));
                      if (ok && ctx.mounted) Navigator.pop(ctx);
                    },
                  ),
                )),
          ]);
        }));
  }

  Future<void> _addConcept(BuildContext context, [Json? existing]) async {
    final name = TextEditingController(text: existing?.s('title'));
    final about = TextEditingController(text: existing?.data.s('about'));
    final tags = TextEditingController(text: existing?.s('tags'));
    await showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(existing == null ? 'New concept' : 'Edit concept', style: ctx.text.titleLarge),
          Text('An idea that ties things together, like "Entropy" or "Recursion".', style: ctx.text.bodySmall),
          const SizedBox(height: Space.md),
          TextField(controller: name, autofocus: existing == null, decoration: const InputDecoration(labelText: 'Concept')),
          const SizedBox(height: Space.md),
          TextField(controller: about, decoration: const InputDecoration(labelText: 'In your own words'), minLines: 2, maxLines: 6),
          const SizedBox(height: Space.md),
          TextField(controller: tags, decoration: const InputDecoration(labelText: 'Tags', helperText: 'Shared tags suggest connections')),
          const SizedBox(height: Space.md),
          PrimaryButton(
            label: 'Save',
            onPressed: () async {
              if (name.text.trim().isEmpty) return toast(ctx, 'Name the concept.');
              final ok = await guard(ctx, () => saveRecord(ref, id: existing?.s('id'), kind: 'concept', title: name.text.trim(), tags: tags.text.trim(), data: {'about': about.text.trim()}));
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ]));
  }
}

class _EdgePainter extends CustomPainter {
  _EdgePainter({required this.edges, required this.byId, required this.selected, required this.color, required this.highlight});
  final List<GEdge> edges;
  final Map<String, GNode> byId;
  final String? selected;
  final Color color;
  final Color highlight;

  @override
  void paint(Canvas canvas, Size size) {
    for (final e in edges) {
      final a = byId[e.a], b = byId[e.b];
      if (a == null || b == null) continue;
      final on = selected != null && (e.a == selected || e.b == selected);
      final p = Paint()
        ..color = on ? highlight : color.withValues(alpha: selected == null ? 0.6 : 0.2)
        ..strokeWidth = on ? 2.2 : 1.2;
      if (e.record == null) {
        // Automatic links are dashed.
        final d = b.pos - a.pos;
        final len = d.distance;
        final n = (len / 8).floor();
        for (var i = 0; i < n; i += 2) {
          canvas.drawLine(a.pos + d * (i / n), a.pos + d * ((i + 1) / n), p);
        }
      } else {
        canvas.drawLine(a.pos, b.pos, p);
      }
    }
  }

  @override
  bool shouldRepaint(_EdgePainter old) => true;
}
