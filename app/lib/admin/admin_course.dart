import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../ui/components.dart';

/// One course as an administrator sees it: details, weekly classes and the class list, with
/// edit, remove and delete.
class AdminCourseScreen extends ConsumerWidget {
  const AdminCourseScreen({super.key, required this.courseId, required this.onEnrol, required this.onAddSlot});
  final String courseId;
  final Future<void> Function() onEnrol;
  final Future<void> Function() onAddSlot;

  String get _path => '/admin/courses/$courseId';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final course = ref.watch(getJson(_path));
    final refresh = [_path, '/admin/courses'];
    return Scaffold(
      appBar: AppBar(
        title: Text(course.valueOrNull is Map ? '${(course.value as Map)['code']}' : 'Course'),
        actions: [
          if (course.valueOrNull is Map)
            PopupMenuButton<String>(
              onSelected: (v) async {
                final d = course.value as Json;
                if (v == 'edit') await _edit(context, ref, d);
                if (v == 'delete' && context.mounted) await _delete(context, ref, d);
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit course')),
                PopupMenuItem(value: 'delete', child: Text('Delete course')),
              ],
            ),
        ],
      ),
      body: AsyncView(course, onRetry: () => ref.invalidate(getJson(_path)), builder: (raw) {
        final d = raw as Json;
        final slots = d.l('slots');
        final students = d.l('students');
        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(getJson(_path)),
          child: ListView(padding: Space.page.copyWith(bottom: 96), children: [
            Readable(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(d.s('name'), style: context.text.headlineSmall),
                const SizedBox(height: 4),
                Text(
                  [d.so('teacher') ?? 'No teacher', '${d.d('credits').round()} credits', if (d.b('lab')) 'Lab', d.so('department'), d.so('term')]
                      .whereType<String>()
                      .where((x) => x.isNotEmpty)
                      .join(' · '),
                  style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant),
                ),
                if (d.so('description') != null) ...[const SizedBox(height: Space.sm), Text(d.s('description'))],
                SectionHeader('Weekly classes', subtitle: slots.isEmpty ? 'Not on anyone\'s timetable yet' : null),
                AppCard(
                  padding: const EdgeInsets.symmetric(vertical: Space.xs),
                  child: Column(children: [
                    for (final s in slots)
                      ListTile(
                        leading: const Icon(Icons.schedule),
                        title: Text('${Fmt.weekdayShort(s.i('weekday'))} · ${Fmt.hm(s.s('start'))}–${Fmt.hm(s.s('end'))}'),
                        subtitle: Text([s.so('kind'), s.so('room')].whereType<String>().join(' · ')),
                        trailing: IconButton(
                          tooltip: 'Remove this class',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () async {
                            final ok = await confirm(context,
                                title: 'Remove this weekly class?',
                                message: 'It disappears from the timetable of the teacher and all ${students.length} students. Attendance already taken is kept.',
                                action: 'Remove',
                                destructive: true);
                            if (ok && context.mounted) {
                              await guard(context, () => ref.act((api) => api.delete('/admin/slots/${s.s('id')}'), refresh: refresh), success: 'Class removed.');
                            }
                          },
                        ),
                      ),
                    ListTile(
                      leading: const Icon(Icons.add),
                      title: const Text('Add a weekly class'),
                      onTap: () async {
                        await onAddSlot();
                        ref.invalidate(getJson(_path));
                      },
                    ),
                  ]),
                ),
                SectionHeader('Students · ${students.length}'),
                AppCard(
                  padding: const EdgeInsets.symmetric(vertical: Space.xs),
                  child: Column(children: [
                    ListTile(
                      leading: const Icon(Icons.person_add_alt),
                      title: const Text('Enrol students'),
                      onTap: () async {
                        await onEnrol();
                        ref.invalidate(getJson(_path));
                      },
                    ),
                    if (students.isEmpty) const EmptyState(icon: Icons.school_outlined, title: 'No one enrolled yet', compact: true),
                    for (final p in students)
                      ListTile(
                        leading: CircleAvatar(child: Text(p.s('name').characters.take(2).toString())),
                        title: Text(p.s('name')),
                        subtitle: Text([p.so('department'), if (p['year'] != null) 'Year ${p.i('year')}', Fmt.masked(p.so('memberNumber'))]
                            .whereType<String>()
                            .join(' · ')),
                        trailing: IconButton(
                          tooltip: 'Remove from course',
                          icon: const Icon(Icons.person_remove_outlined),
                          onPressed: () async {
                            final ok = await confirm(context,
                                title: 'Remove ${p.s('name')} from ${d.s('code')}?',
                                message: 'The course leaves their timetable and they leave its class chat. They get a notification.',
                                action: 'Remove',
                                destructive: true);
                            if (ok && context.mounted) {
                              await guard(context, () => ref.act((api) => api.delete('$_path/enrollments/${p.s('id')}'), refresh: refresh),
                                  success: '${p.s('name')} removed.');
                            }
                          },
                        ),
                      ),
                  ]),
                ),
              ]),
            ),
          ]),
        );
      }),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, Json d) async {
    final List<Json> teachers;
    try {
      teachers = asJsonList(await ref.read(apiProvider).get('/admin/users', {'role': 'teacher'}));
    } catch (e) {
      if (context.mounted) toast(context, '$e');
      return;
    }
    if (!context.mounted) return;
    final code = TextEditingController(text: d.s('code')), name = TextEditingController(text: d.s('name'));
    final credits = TextEditingController(text: d.d('credits').toString().replaceAll(RegExp(r'\.0$'), ''));
    final dept = TextEditingController(text: d.so('department') ?? ''), desc = TextEditingController(text: d.so('description') ?? '');
    String? teacher = d.so('teacherId');
    var lab = d.b('lab');
    await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Edit ${d.s('code')}', style: ctx.text.titleLarge),
          const SizedBox(height: Space.md),
          Row(children: [
            Expanded(child: TextField(controller: code, decoration: const InputDecoration(labelText: 'Code'))),
            const SizedBox(width: Space.md),
            SizedBox(width: 100, child: TextField(controller: credits, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Credits'))),
          ]),
          const SizedBox(height: Space.md),
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
          const SizedBox(height: Space.md),
          TextField(controller: dept, decoration: const InputDecoration(labelText: 'Department')),
          const SizedBox(height: Space.md),
          TextField(controller: desc, minLines: 2, maxLines: 5, decoration: const InputDecoration(labelText: 'Description')),
          const SizedBox(height: Space.md),
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: teachers.any((t) => t.s('id') == teacher) ? teacher : null,
            decoration: const InputDecoration(labelText: 'Teacher'),
            items: [for (final t in teachers) DropdownMenuItem(value: t.s('id'), child: Text(t.s('name'), overflow: TextOverflow.ellipsis))],
            onChanged: (v) => set(() => teacher = v),
          ),
          Bleed(child: SwitchListTile(contentPadding: tileInset, title: const Text('Lab course'), value: lab, onChanged: (v) => set(() => lab = v))),
          PrimaryButton(
            label: 'Save',
            onPressed: () async {
              final c = double.tryParse(credits.text.trim());
              if (c == null) return toast(ctx, 'Credits must be a number.');
              final ok = await guard(
                ctx,
                () => ref.act(
                  (api) => api.put(_path, {
                    'code': code.text.trim(),
                    'name': name.text.trim(),
                    'credits': c,
                    'department': dept.text.trim(),
                    'description': desc.text.trim(),
                    'teacherId': teacher,
                    'lab': lab,
                  }),
                  refresh: [_path, '/admin/courses'],
                ),
                success: 'Saved.',
              );
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ])));
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, Json d) async {
    if (d.b('hasRecords')) {
      await confirm(context,
          title: '${d.s('code')} can\'t be deleted',
          message: 'Attendance or marks have already been recorded, and deleting it would change students\' records. '
              'Remove its weekly classes instead to take it off timetables.',
          action: 'OK');
      return;
    }
    final ok = await confirm(context,
        title: 'Delete ${d.s('code')}?',
        message: 'Its weekly classes, enrolments, coursework, notices and class chat are removed for everyone. This can\'t be undone.',
        action: 'Delete',
        destructive: true);
    if (!ok || !context.mounted) return;
    final done = await guard(context, () => ref.act((api) => api.delete(_path), refresh: ['/admin/courses']), success: '${d.s('code')} deleted.');
    if (done && context.mounted) Navigator.pop(context);
  }
}
