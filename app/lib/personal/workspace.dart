import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../home/home_widgets.dart' show TabPage;
import '../productivity/files_screen.dart';
import '../productivity/notes_screen.dart';
import '../ui/components.dart';
import 'graph.dart';
import 'home.dart' show daysUntil;
import 'personal_screens.dart' show courseLabel, pushPage;
import 'records.dart';
import 'vault.dart';

/// Workspace: notes, documents, projects and the knowledge graph.
class WorkspaceScreen extends ConsumerWidget {
  const WorkspaceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notes = asJsonList(ref.watch(getJson('/me/notes')).valueOrNull);
    final projects = watchRecords(ref, 'project').valueOrNull ?? const <Json>[];
    final active = projects.where((p) => p.data.s('status', 'active') != 'done').toList();
    final recent = [...notes]..sort((a, b) => (b.t('updatedAt') ?? DateTime(0)).compareTo(a.t('updatedAt') ?? DateTime(0)));
    return TabPage(
      title: 'Workspace',
      children: [
        HubGrid(children: [
          HubTile(icon: Icons.sticky_note_2_outlined, label: 'Notes', caption: '${notes.length} note${notes.length == 1 ? '' : 's'}', onTap: () => pushPage(context, const NotesScreen())),
          HubTile(icon: Icons.folder_outlined, label: 'Files', caption: 'PDFs, slides, photos', onTap: () => pushPage(context, const FilesScreen())),
          HubTile(icon: Icons.enhanced_encryption_outlined, label: 'Vault', caption: 'Encrypted documents', onTap: () => pushPage(context, const VaultScreen())),
          HubTile(icon: Icons.rocket_launch_outlined, label: 'Projects', caption: '${active.length} active', onTap: () => pushPage(context, const ProjectsScreen())),
          HubTile(icon: Icons.hub_outlined, label: 'Knowledge graph', caption: 'How it connects', onTap: () => pushPage(context, const KnowledgeGraphScreen())),
        ]),
        SectionHeader('Recent notes', actionLabel: 'New note', onAction: () => pushPage(context, const NoteEditor())),
        if (recent.isEmpty)
          EmptyState(icon: Icons.sticky_note_2_outlined, title: 'No notes yet', message: 'Lecture notes, ideas and summaries, saved as you type.', compact: true, actionLabel: 'Write a note', onAction: () => pushPage(context, const NoteEditor()))
        else
          AppCard(
            padding: const EdgeInsets.symmetric(vertical: Space.xs),
            child: Column(children: [
              for (final n in recent.take(4))
                ListTile(
                  leading: Icon(n.b('pinned') ? Icons.push_pin_outlined : Icons.sticky_note_2_outlined),
                  title: Text(n.s('title').isEmpty ? 'Untitled note' : n.s('title'), maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(n.s('body').replaceAll('\n', ' '), maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () => pushPage(context, NoteEditor(note: n)),
                ),
            ]),
          ),
        SectionHeader('Active projects', actionLabel: 'New', onAction: () => editProject(context, ref)),
        if (active.isEmpty)
          EmptyState(icon: Icons.rocket_launch_outlined, title: 'No projects', message: 'Coursework projects, side projects, hackathons: steps, links and a deadline.', compact: true, actionLabel: 'Start a project', onAction: () => editProject(context, ref))
        else
          for (final p in active.take(3)) Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: ProjectCard(project: p)),
      ],
    );
  }
}

double projectProgress(Json p) {
  final steps = p.data.l('steps');
  if (p.data.s('status') == 'done') return 1;
  return steps.isEmpty ? 0 : steps.where((s) => s.b('done')).length / steps.length;
}

class ProjectsScreen extends ConsumerWidget {
  const ProjectsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => RecordListPage(
        title: 'Projects',
        kind: 'project',
        addLabel: 'Project',
        emptyIcon: Icons.rocket_launch_outlined,
        empty: 'Track coursework and personal projects: the steps, useful links and the deadline. Link them to subjects and concepts in the knowledge graph.',
        onAdd: (context, ref) => editProject(context, ref),
        sort: (a, b) {
          int rank(Json p) => switch (p.data.s('status', 'active')) { 'active' => 0, 'planning' => 1, _ => 2 };
          final r = rank(a).compareTo(rank(b));
          return r != 0 ? r : (a.due ?? DateTime(9999)).compareTo(b.due ?? DateTime(9999));
        },
        itemBuilder: (context, ref, p) => ProjectCard(project: p),
      );
}

class ProjectCard extends StatelessWidget {
  const ProjectCard({super.key, required this.project});
  final Json project;

  @override
  Widget build(BuildContext context) {
    final d = project.data;
    final p = projectProgress(project);
    final status = d.s('status', 'active');
    return AppCard(
      onTap: () => pushPage(context, ProjectScreen(id: project.s('id'))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(project.s('title'), style: context.text.titleSmall)),
          StatusBadge(
            switch (status) { 'planning' => 'Planning', 'done' => 'Done', _ => 'Active' },
            icon: switch (status) { 'planning' => Icons.edit_calendar_outlined, 'done' => Icons.check, _ => Icons.play_arrow },
            tone: status == 'done' ? Tone.success : status == 'planning' ? Tone.neutral : Tone.primary,
            dense: true,
          ),
        ]),
        if (project.due != null) Text('Due ${Fmt.day(project.due!)} · ${daysUntil(project.due!)}', style: context.text.bodySmall),
        const SizedBox(height: Space.sm),
        MeterBar(value: p, height: 6, color: status == 'done' ? context.tones.success : null),
        Text('${d.l('steps').where((s) => s.b('done')).length} of ${d.l('steps').length} steps', style: context.text.labelSmall),
      ]),
    );
  }
}

class ProjectScreen extends ConsumerWidget {
  const ProjectScreen({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = (watchRecords(ref, 'project').valueOrNull ?? const <Json>[]).where((x) => x.s('id') == id).firstOrNull;
    if (p == null) return Scaffold(appBar: AppBar(), body: const LoadingSkeleton(cards: 2));
    final d = p.data;
    final steps = [for (final s in d.l('steps')) Map<String, dynamic>.from(s)];
    final links = [for (final l in d.l('links')) l];
    Future<void> save(Map<String, dynamic> v) => guard(context, () => saveRecord(ref, id: id, kind: 'project', data: {...d, ...v}));
    final overview = (ref.watch(getJson(overviewPath)).valueOrNull as Map?)?.cast<String, dynamic>();
    Json? course;
    if (overview != null && d.so('courseId') != null) {
      for (final t in overview.l('terms')) {
        for (final c in t.l('courses')) {
          if (c.s('id') == d.s('courseId')) course = c;
        }
      }
    }
    return Scaffold(
      appBar: AppBar(title: Text(p.s('title')), actions: [IconButton(tooltip: 'Edit project', icon: const Icon(Icons.edit_outlined), onPressed: () => editProject(context, ref, p))]),
      body: ListView(padding: Space.page.copyWith(bottom: 96), children: [
        Readable(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (d.s('about').isNotEmpty) Text(d.s('about'), style: context.text.bodyLarge),
            const SizedBox(height: Space.sm),
            Wrap(spacing: Space.sm, children: [
              if (course != null) Chip(avatar: const Icon(Icons.school_outlined, size: 18), label: Text(courseLabel(course))),
              if (p.due != null) Chip(avatar: const Icon(Icons.event_outlined, size: 18), label: Text('Due ${Fmt.day(p.due!)}')),
            ]),
            const SizedBox(height: Space.md),
            SegmentedButton<String>(
              segments: const [ButtonSegment(value: 'planning', label: Text('Planning')), ButtonSegment(value: 'active', label: Text('Active')), ButtonSegment(value: 'done', label: Text('Done'))],
              selected: {d.s('status', 'active')},
              onSelectionChanged: (s) => save({'status': s.first}),
            ),
            SectionHeader('Steps', actionLabel: 'Add', onAction: () async {
              final c = TextEditingController();
              final t = await showDialog<String>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('New step'),
                  content: TextField(controller: c, autofocus: true, onSubmitted: (v) => Navigator.pop(ctx, v.trim())),
                  actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Add'))],
                ),
              );
              if (t != null && t.isNotEmpty) await save({'steps': [...steps, {'title': t, 'done': false}]});
            }),
            MeterBar(value: projectProgress(p)),
            const SizedBox(height: Space.sm),
            if (steps.isEmpty) Text('Break the project into steps you can tick off.', style: context.text.bodySmall),
            for (final (i, s) in steps.indexed)
              Bleed(child: CheckboxListTile(
                contentPadding: tileInset,
                controlAffinity: ListTileControlAffinity.leading,
                value: s['done'] == true,
                title: Text('${s['title']}'),
                secondary: IconButton(tooltip: 'Remove step', icon: const Icon(Icons.close), onPressed: () => save({'steps': [...steps]..removeAt(i)})),
                onChanged: (v) {
                  haptic(ref);
                  final next = [...steps];
                  next[i] = {...s, 'done': v};
                  save({'steps': next});
                },
              )),
            SectionHeader('Links', actionLabel: 'Add', onAction: () async {
              final label = TextEditingController();
              final url = TextEditingController(text: 'https://');
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Add a link'),
                  content: Column(mainAxisSize: MainAxisSize.min, children: [
                    TextField(controller: label, decoration: const InputDecoration(labelText: 'Name', hintText: 'Repository, brief, design…')),
                    TextField(controller: url, decoration: const InputDecoration(labelText: 'Link'), keyboardType: TextInputType.url),
                  ]),
                  actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add'))],
                ),
              );
              if (ok == true && (Uri.tryParse(url.text.trim())?.hasAuthority ?? false)) {
                await save({'links': [...links, {'label': label.text.trim().isEmpty ? url.text.trim() : label.text.trim(), 'url': url.text.trim()}]});
              } else if (ok == true && context.mounted) {
                toast(context, 'That link does not look right.');
              }
            }),
            if (links.isEmpty) Text('Repositories, briefs, shared documents.', style: context.text.bodySmall),
            for (final (i, l) in links.indexed)
              Bleed(child: ListTile(
                contentPadding: tileInset,
                leading: const Icon(Icons.link),
                title: Text(l.s('label')),
                subtitle: Text(l.s('url'), maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => openLink(context, l.s('url')),
                trailing: IconButton(tooltip: 'Remove link', icon: const Icon(Icons.close), onPressed: () => save({'links': [...links]..removeAt(i)})),
              )),
          ]),
        ),
      ]),
    );
  }
}

Future<void> editProject(BuildContext context, WidgetRef ref, [Json? p]) async {
  final d = p?.data ?? const <String, dynamic>{};
  final title = TextEditingController(text: p?.s('title'));
  final about = TextEditingController(text: d.s('about'));
  final tags = TextEditingController(text: p?.s('tags'));
  DateTime? due = p?.due;
  String? courseId = d.so('courseId');
  final overview = (ref.read(getJson(overviewPath)).valueOrNull as Map?)?.cast<String, dynamic>();
  final courses = overview == null || overview.l('terms').isEmpty ? const <Json>[] : overview.l('terms').last.l('courses');
  await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(p == null ? 'New project' : 'Edit project', style: ctx.text.titleLarge),
          const SizedBox(height: Space.md),
          TextField(controller: title, autofocus: p == null, decoration: const InputDecoration(labelText: 'Project name')),
          const SizedBox(height: Space.md),
          TextField(controller: about, decoration: const InputDecoration(labelText: 'What it is'), minLines: 2, maxLines: 5),
          if (courses.isNotEmpty) ...[
            const SizedBox(height: Space.md),
            DropdownButtonFormField<String?>(
              isExpanded: true,
              initialValue: courses.any((c) => c.s('id') == courseId) ? courseId : null,
              decoration: const InputDecoration(labelText: 'For a subject (optional)'),
              items: [const DropdownMenuItem(value: null, child: Text('None', overflow: TextOverflow.ellipsis)), for (final c in courses) DropdownMenuItem(value: c.s('id'), child: Text(c.s('name'), overflow: TextOverflow.ellipsis))],
              onChanged: (v) => setState(() => courseId = v),
            ),
          ],
          const SizedBox(height: Space.md),
          TextField(controller: tags, decoration: const InputDecoration(labelText: 'Tags', helperText: 'Separate with commas')),
          Bleed(child: ListTile(
            contentPadding: tileInset,
            leading: const Icon(Icons.event_outlined),
            title: Text(due == null ? 'No deadline' : Fmt.dayLong(due!)),
            trailing: due == null ? null : IconButton(tooltip: 'Clear deadline', icon: const Icon(Icons.close), onPressed: () => setState(() => due = null)),
            onTap: () async {
              final now = DateTime.now();
              final x = await showDatePicker(context: ctx, initialDate: due ?? now.add(const Duration(days: 14)), firstDate: DateTime(now.year - 1), lastDate: DateTime(now.year + 5));
              if (x != null) setState(() => due = x);
            },
          )),
          const SizedBox(height: Space.md),
          PrimaryButton(
            label: 'Save',
            onPressed: () async {
              if (title.text.trim().isEmpty) return toast(ctx, 'Name the project.');
              final ok = await guard(
                ctx,
                () => saveRecord(ref, id: p?.s('id'), kind: 'project', title: title.text.trim(), tags: tags.text.trim(), dueAt: due == null ? null : DateTime(due!.year, due!.month, due!.day, 23, 59), clearDue: due == null, data: {
                  ...d,
                  'about': about.text.trim(),
                  'courseId': courseId,
                  'status': d.s('status', 'active'),
                }),
              );
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
          if (p != null)
            TextButton(
              onPressed: () async {
                if (await confirmDelete(ctx, ref, p, what: 'this project') && ctx.mounted) {
                  Navigator.pop(ctx);
                  Navigator.pop(context);
                }
              },
              child: Text('Delete project', style: TextStyle(color: ctx.colors.error)),
            ),
        ]);
      }));
}
