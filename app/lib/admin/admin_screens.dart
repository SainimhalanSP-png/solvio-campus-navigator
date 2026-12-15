import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../home/home_widgets.dart';
import '../map/campus_state.dart';
import '../map/graph.dart';
import '../shell/app_shell.dart';
import '../ui/components.dart';
import '../account/security_screens.dart';
import 'admin_course.dart';
import '../community/safety.dart';
import '../shell/shell_chrome.dart';

/// Administrator tools: everything an institution needs to run Solvio on its own server.

class AdminHome extends ConsumerWidget {
  const AdminHome({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inst = ref.watch(getJson('/admin/institution'));
    return TabPage(
      title: 'Overview',
      onRefresh: () async => ref.invalidate(getJson('/admin/institution')),
      children: [
        AsyncView(inst, onRetry: () => ref.invalidate(getJson('/admin/institution')), builder: (raw) {
          final d = (raw as Map).cast<String, dynamic>();
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SafetyBanner(),
            if (d['verified'] == false)
              _SecurityNudge(
                icon: Icons.gpp_maybe_outlined,
                tone: context.tones.warning,
                title: 'Students can\'t join yet',
                message: 'Prove you run ${d.s('name')} with a DNS record or a file on its website. Until then only administrators can sign in.',
                action: 'Verify',
                page: const VerifyInstitutionScreen(),
              ),
            if (!(ref.watch(sessionProvider)?.user.b('twoFactorEnabled') ?? true))
              _SecurityNudge(
                icon: Icons.phonelink_lock_outlined,
                tone: context.tones.info,
                title: 'Turn on 2-step sign-in',
                message: 'Admin accounts can change everything. A code from your phone stops anyone who learns your password.',
                action: 'Set up',
                page: const TwoStepScreen(),
              ),
            Text(d.s('name'), style: context.text.headlineSmall),
            Text('${d.s('currentTerm')} · ${d.s('timezone')}', style: context.text.bodyMedium),
            const SizedBox(height: Space.lg),
            Row(children: [
              Expanded(child: StatCard(label: 'Students', value: '${d.i('students')}', icon: Icons.school_outlined)),
              const SizedBox(width: Space.md),
              Expanded(child: StatCard(label: 'Teachers', value: '${d.i('teachers')}', icon: Icons.co_present_outlined, tone: Tone.accent)),
            ]),
            const SectionHeader('Join codes', subtitle: 'Share these so people can create accounts in the right place'),
            AppCard(
              padding: const EdgeInsets.symmetric(vertical: Space.xs),
              child: Column(children: [
                _CodeTile(label: 'Students', code: d.s('studentJoinCode'), note: d.b('openStudentSignup') ? 'Optional — student sign-up is open' : 'Required'),
                _CodeTile(label: 'Teachers', code: d.s('teacherJoinCode'), note: 'Always required'),
              ]),
            ),
            TextButton.icon(
              onPressed: () async {
                if (!await confirm(context, title: 'Make new join codes?', message: 'The old codes stop working. Existing accounts are not affected.', action: 'Rotate')) return;
                if (context.mounted) await guard(context, () => ref.act((api) => api.post('/admin/institution/rotate-codes'), refresh: ['/admin/institution']));
              },
              icon: const Icon(Icons.autorenew),
              label: const Text('Rotate codes'),
            ),
            const SectionHeader('Manage'),
            for (final (icon, title, sub, page) in [
              (Icons.person_add_alt_outlined, 'Add people', 'Create student and teacher accounts', const AddPeopleScreen()),
              (Icons.apartment_outlined, 'Institution settings', 'Sign-in rules, term dates, grading scale', const InstitutionSettingsScreen()),
              (Icons.groups_2_outlined, 'Courses & people', 'Create courses, enrol students, set timetables', const AdminCoursesScreen()),
              (Icons.edit_location_alt_outlined, 'Campus map', 'Real map import, lifts and QR checkpoints', const AdminMapScreen()),
              (Icons.campaign_outlined, 'Alerts & notices', 'Announcements, safety alerts, transport', const AdminAlertsScreen()),
              (Icons.phonelink_lock_outlined, '2-step sign-in', 'A code from your phone as well as your password', const TwoStepScreen()),
              (Icons.report_outlined, 'Reports about people', 'Students reported for harassment, spam and more', const ReportsReviewScreen()),
              (Icons.history, 'Admin activity', 'Every change made here: who, what and when', const AuditLogScreen()),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: Space.sm),
                child: AppCard(
                  padding: const EdgeInsets.all(Space.md),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page)),
                  child: Row(children: [
                    IconTile(icon),
                    const SizedBox(width: Space.md),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: context.text.titleSmall), Text(sub, style: context.text.bodySmall)])),
                    const Icon(Icons.chevron_right),
                  ]),
                ),
              ),
          ]);
        }),
      ],
    );
  }
}

class _CodeTile extends StatelessWidget {
  const _CodeTile({required this.label, required this.code, required this.note});
  final String label, code, note;

  @override
  Widget build(BuildContext context) => ListTile(
        title: Text(code, style: context.text.titleMedium?.copyWith(fontFamily: 'monospace', letterSpacing: 1)),
        subtitle: Text('$label · $note'),
        trailing: IconButton(
          tooltip: 'Copy',
          icon: const Icon(Icons.copy),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: code));
            toast(context, 'Copied');
          },
        ),
      );
}

// ---- Institution settings ---------------------------------------------------------------------

class InstitutionSettingsScreen extends ConsumerStatefulWidget {
  const InstitutionSettingsScreen({super.key});

  @override
  ConsumerState<InstitutionSettingsScreen> createState() => _InstitutionSettingsScreenState();
}

class _InstitutionSettingsScreenState extends ConsumerState<InstitutionSettingsScreen> {
  final _c = <String, TextEditingController>{};
  bool? _open;
  String _loginWith = 'email';
  bool _loaded = false;

  static const _fields = [
    ('name', 'Name'),
    ('shortName', 'Short name'),
    ('kind', 'Type (university, college, school…)'),
    ('website', 'Official website'),
    ('country', 'Country'),
    ('region', 'State, province or region'),
    ('city', 'City'),
    ('address', 'Street address'),
    ('emailDomains', 'Institution email domains (comma-separated, e.g. example.edu)'),
    ('timezone', 'Time zone (IANA, e.g. Europe/London)'),
    ('currentTermName', 'Current term'),
    ('termStart', 'Term starts (YYYY-MM-DD)'),
    ('termEnd', 'Term ends (YYYY-MM-DD)'),
    ('attendanceTarget', 'Minimum attendance %'),
    ('maxGradePoints', 'Top grade points'),
    ('degreeCredits', 'Credits needed to graduate'),
    ('gradeScale', 'Grade scale (letter:min%:points, …)'),
  ];

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inst = ref.watch(getJson('/admin/institution'));
    return Scaffold(
      appBar: AppBar(title: const Text('Institution settings')),
      body: AsyncView(inst, builder: (raw) {
        final d = (raw as Map).cast<String, dynamic>();
        if (!_loaded) {
          _loaded = true;
          for (final (k, _) in _fields) {
            final key = k == 'currentTermName' ? 'currentTerm' : k;
            final v = d[key];
            _c[k] = TextEditingController(
                text: v == null ? '' : (v is List ? v.join(', ') : (v is double && v % 1 == 0 ? v.toStringAsFixed(0) : '$v')));
          }
          _open = d.b('openStudentSignup');
          _loginWith = d.s('loginWith', 'email');
        }
        return ListView(padding: Space.page, children: [
          Readable(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (k, label) in _fields)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.md),
                  child: TextField(controller: _c[k], maxLines: k == 'gradeScale' ? 3 : 1, minLines: 1, decoration: InputDecoration(labelText: label)),
                ),
              Text('People sign in with', style: context.text.titleSmall),
              const SizedBox(height: Space.sm),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'email', label: Text('Institution email'), icon: Icon(Icons.alternate_email)),
                  ButtonSegment(value: 'memberId', label: Text('Student / staff ID'), icon: Icon(Icons.badge_outlined)),
                ],
                selected: {_loginWith},
                onSelectionChanged: (v) => setState(() => _loginWith = v.first),
              ),
              const SizedBox(height: Space.xs),
              Text(
                _loginWith == 'email'
                    ? 'Only addresses on the domains above can sign in. Administrators can always use their own email.'
                    : 'Students and staff sign in with their ID. Administrators keep using their email.',
                style: context.text.bodySmall,
              ),
              const SizedBox(height: Space.md),
              Bleed(child: SwitchListTile(
                contentPadding: tileInset,
                title: const Text('Open student sign-up'),
                subtitle: const Text('Off: students need the student join code'),
                value: _open ?? true,
                onChanged: (v) => setState(() => _open = v),
              )),
              const SizedBox(height: Space.md),
              PrimaryButton(
                label: 'Save',
                onPressed: () async {
                  double? n(String k) => double.tryParse(_c[k]!.text.trim());
                  String? t(String k) => _c[k]!.text.trim().isEmpty ? null : _c[k]!.text.trim();
                  await guard(
                    context,
                    () => ref.act(
                      (api) => api.put('/admin/institution', {
                        for (final k in ['name', 'shortName', 'city', 'country', 'timezone', 'currentTermName', 'termStart', 'termEnd', 'gradeScale', 'kind', 'website', 'address']) k: t(k),
                        'region': _c['region']!.text.trim(),
                        'emailDomains': _c['emailDomains']!.text.trim(),
                        'loginWith': _loginWith,
                        'attendanceTarget': n('attendanceTarget'),
                        'maxGradePoints': n('maxGradePoints'),
                        'degreeCredits': n('degreeCredits'),
                        'openStudentSignup': _open,
                      }),
                      refresh: ['/admin/institution'],
                    ),
                    success: 'Saved. Everyone sees the change on their next refresh.',
                  );
                  await ref.read(sessionProvider.notifier).refresh();
                },
              ),
            ]),
          ),
        ]);
      }),
    );
  }
}

// ---- Add people -----------------------------------------------------------------------------

/// The institution enters its own people: one at a time, or a pasted list (one person per line:
/// name, email, ID, department, year). Each gets a temporary password to hand over privately; they
/// choose their own the first time they sign in.
class AddPeopleScreen extends ConsumerStatefulWidget {
  const AddPeopleScreen({super.key});

  @override
  ConsumerState<AddPeopleScreen> createState() => _AddPeopleScreenState();
}

class _AddPeopleScreenState extends ConsumerState<AddPeopleScreen> {
  String _role = 'student';
  bool _bulk = false;
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _id = TextEditingController();
  final _dept = TextEditingController();
  final _list = TextEditingController();
  int _year = 1;
  List<Json>? _results;

  @override
  void dispose() {
    for (final c in [_name, _email, _id, _dept, _list]) {
      c.dispose();
    }
    super.dispose();
  }

  Json _person(String name, String email, String id, String dept, int? year) => {
        'name': name,
        'email': email,
        'role': _role,
        if (id.isNotEmpty) 'memberNumber': id,
        if (dept.isNotEmpty) 'department': dept,
        if (_role == 'student' && year != null) 'year': year,
        if (_role == 'student' && year != null) 'semester': year * 2 - 1,
      };

  List<Json> _parse() => [
        for (final line in _list.text.split('\n'))
          if (line.trim().isNotEmpty)
            () {
              final p = line.split(RegExp(r'[,\t;]')).map((x) => x.trim()).toList();
              String at(int i) => i < p.length ? p[i] : '';
              return _person(at(0), at(1), at(2), at(3), int.tryParse(at(4)));
            }(),
      ];

  Future<void> _submit() async {
    final people = _bulk ? _parse() : [_person(_name.text.trim(), _email.text.trim(), _id.text.trim(), _dept.text.trim(), _year)];
    if (people.isEmpty) return toast(context, 'Add at least one person.');
    await guard(context, () async {
      final res = asJsonList(await ref.read(apiProvider).post('/admin/users', {'people': people}));
      ref.invalidate(getJson('/admin/institution'));
      if (mounted) setState(() => _results = res);
      if (res.every((r) => r.b('ok'))) {
        for (final c in [_name, _email, _id, _dept, _list]) {
          c.clear();
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final inst = (ref.watch(getJson('/admin/institution')).valueOrNull as Map?)?.cast<String, dynamic>();
    final byId = inst?.s('loginWith') == 'memberId';
    final domains = ((inst?['emailDomains'] as List?) ?? const []).join(', ');
    final results = _results;
    return Scaffold(
      appBar: AppBar(title: const Text('Add people')),
      body: ListView(padding: Space.page, children: [
        Readable(
          maxWidth: 640,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(
              byId
                  ? 'People will sign in with their ID, so each needs one.'
                  : domains.isEmpty
                      ? 'People sign in with their email.'
                      : 'People sign in with their institution email ($domains).',
              style: context.text.bodyMedium,
            ),
            const SizedBox(height: Space.md),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'student', label: Text('Students'), icon: Icon(Icons.school_outlined)),
                ButtonSegment(value: 'teacher', label: Text('Teachers'), icon: Icon(Icons.co_present_outlined)),
              ],
              selected: {_role},
              onSelectionChanged: (v) => setState(() => _role = v.first),
            ),
            const SizedBox(height: Space.sm),
            Bleed(child: SwitchListTile(
              contentPadding: tileInset,
              title: const Text('Paste a list'),
              subtitle: const Text('One person per line'),
              value: _bulk,
              onChanged: (v) => setState(() => _bulk = v),
            )),
            const SizedBox(height: Space.sm),
            if (_bulk)
              TextField(
                controller: _list,
                minLines: 6,
                maxLines: 14,
                style: const TextStyle(fontFamily: 'monospace'),
                decoration: InputDecoration(
                  labelText: 'Name, email, ID, department${_role == 'student' ? ', year' : ''}',
                  hintText: _role == 'student' ? 'Asha Rao, asha.rao@example.edu, S2026-014, Physics, 1' : 'Daniel Okafor, d.okafor@example.edu, T-088, Chemistry',
                  alignLabelWithHint: true,
                  helperText: 'Paste from a spreadsheet: columns separated by commas or tabs.',
                ),
              )
            else ...[
              TextField(controller: _name, decoration: const InputDecoration(labelText: 'Full name'), textCapitalization: TextCapitalization.words),
              const SizedBox(height: Space.md),
              TextField(controller: _email, decoration: const InputDecoration(labelText: 'Institution email'), keyboardType: TextInputType.emailAddress),
              const SizedBox(height: Space.md),
              TextField(controller: _id, decoration: InputDecoration(labelText: '${_role == 'student' ? 'Student' : 'Staff'} ID${byId ? '' : ' (optional)'}')),
              const SizedBox(height: Space.md),
              TextField(controller: _dept, decoration: const InputDecoration(labelText: 'Department (optional)')),
              if (_role == 'student') ...[
                const SizedBox(height: Space.md),
                DropdownButtonFormField<int>(
                  isExpanded: true,
                  initialValue: _year,
                  decoration: const InputDecoration(labelText: 'Year of study'),
                  items: [for (var y = 1; y <= 6; y++) DropdownMenuItem(value: y, child: Text('Year $y', overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setState(() => _year = v ?? 1),
                ),
              ],
            ],
            const SizedBox(height: Space.lg),
            PrimaryButton(label: _bulk ? 'Add everyone' : 'Add', icon: Icons.person_add_alt, onPressed: _submit),
            if (results != null) ...[
              SectionHeader(
                '${results.where((r) => r.b('ok')).length} added${results.any((r) => !r.b('ok')) ? ', ${results.where((r) => !r.b('ok')).length} not added' : ''}',
                subtitle: 'Give each person their temporary password privately. It\'s shown only now; they choose their own when they first sign in.',
              ),
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: Space.xs),
                child: Column(children: [
                  for (final r in results)
                    ListTile(
                      leading: Icon(r.b('ok') ? Icons.check_circle : Icons.error_outline, color: r.b('ok') ? context.tones.success : context.tones.danger),
                      title: Text(r.s('name', r.s('email'))),
                      subtitle: Text(r.b('ok') ? [r.s('email'), if (r.so('memberNumber') != null) r.s('memberNumber')].join(' · ') : r.s('error')),
                      trailing: r.b('ok')
                          ? Row(mainAxisSize: MainAxisSize.min, children: [
                              SelectableText(r.s('temporaryPassword'), style: context.text.titleSmall?.copyWith(fontFamily: 'monospace')),
                              IconButton(
                                tooltip: 'Copy',
                                icon: const Icon(Icons.copy, size: 18),
                                onPressed: () {
                                  Clipboard.setData(ClipboardData(text: r.s('temporaryPassword')));
                                  toast(context, 'Copied.');
                                },
                              ),
                            ])
                          : null,
                    ),
                ]),
              ),
              if (results.where((r) => r.b('ok')).length > 1)
                TextButton.icon(
                  onPressed: () {
                    final text = results.where((r) => r.b('ok')).map((r) => '${r.s('name')}\t${r.s('email')}\t${r.s('memberNumber')}\t${r.s('temporaryPassword')}').join('\n');
                    Clipboard.setData(ClipboardData(text: text));
                    toast(context, 'Copied as a table you can paste into a spreadsheet.');
                  },
                  icon: const Icon(Icons.table_view_outlined),
                  label: const Text('Copy all as a table'),
                ),
            ],
          ]),
        ),
      ]),
    );
  }
}

// ---- Courses --------------------------------------------------------------------------------

class AdminCoursesScreen extends ConsumerStatefulWidget {
  const AdminCoursesScreen({super.key});

  @override
  ConsumerState<AdminCoursesScreen> createState() => _AdminCoursesScreenState();
}

class _AdminCoursesScreenState extends ConsumerState<AdminCoursesScreen> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final courses = ref.watch(getJson('/admin/courses'));
    final canPop = Navigator.of(context).canPop();
    return Scaffold(
      appBar: AppBar(leading: shellLeading(context), title: const Text('Courses & people'), actions: [if (!canPop) const ShellActions()]),
      floatingActionButton: FloatingActionButton.extended(heroTag: null, onPressed: () => _create(context), icon: const Icon(Icons.add), label: const Text('Course')),
      body: AsyncView(courses, onRetry: () => ref.invalidate(getJson('/admin/courses')), builder: (raw) {
        final list = asJsonList(raw).where((c) => '${c.s('code')} ${c.s('name')} ${c.s('teacher')}'.toLowerCase().contains(_q.toLowerCase())).toList();
        final byTerm = <String, List<Json>>{};
        for (final c in list) {
          byTerm.putIfAbsent(c.s('term'), () => []).add(c);
        }
        final terms = byTerm.keys.toList()..sort((a, b) => b.compareTo(a));
        return ListView(padding: Space.page.copyWith(bottom: 96), children: [
          Readable(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SearchField(hint: 'Course, code or teacher', onChanged: (v) => setState(() => _q = v)),
              for (final t in terms) ...[
                SectionHeader(t),
                AppCard(
                  padding: const EdgeInsets.symmetric(vertical: Space.xs),
                  child: Column(children: [
                    for (final c in byTerm[t]!)
                      ListTile(
                        title: Text('${c.s('code')} · ${c.s('name')}'),
                        subtitle: Text('${c.so('teacher') ?? 'No teacher'} · ${c.i('students')} students · ${c.d('credits').round()} cr'),
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => AdminCourseScreen(courseId: c.s('id'), onEnrol: () => _enrol(context, c), onAddSlot: () => _slot(context, c)))),
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) => v == 'enrol' ? _enrol(context, c) : _slot(context, c),
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'enrol', child: Text('Enrol students')),
                            PopupMenuItem(value: 'slot', child: Text('Add a weekly class')),
                          ],
                        ),
                      ),
                  ]),
                ),
              ],
            ]),
          ),
        ]);
      }),
    );
  }

  Future<void> _create(BuildContext context) async {
    final List<Json> teachers;
    final Json inst;
    try {
      teachers = asJsonList(await ref.read(apiProvider).get('/admin/users', {'role': 'teacher'}));
      inst = (await ref.read(apiProvider).get('/admin/institution')) as Json;
    } catch (e) {
      if (context.mounted) toast(context, '$e');
      return;
    }
    if (!context.mounted) return;
    final code = TextEditingController(), name = TextEditingController(), credits = TextEditingController(text: '3'), dept = TextEditingController();
    String? teacher;
    var lab = false;
    await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('New course · ${inst.s('currentTerm')}', style: ctx.text.titleLarge),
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
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: teacher,
            decoration: const InputDecoration(labelText: 'Teacher'),
            items: [for (final t in teachers) DropdownMenuItem(value: t.s('id'), child: Text(t.s('name'), overflow: TextOverflow.ellipsis))],
            onChanged: (v) => set(() => teacher = v),
          ),
          Bleed(child: SwitchListTile(contentPadding: tileInset, title: const Text('Lab course'), value: lab, onChanged: (v) => set(() => lab = v))),
          PrimaryButton(
            label: 'Create',
            onPressed: () async {
              final ok = await guard(
                ctx,
                () => ref.act(
                  (api) => api.post('/admin/courses', {
                    'code': code.text.trim(),
                    'name': name.text.trim(),
                    'credits': double.tryParse(credits.text),
                    'teacherId': teacher,
                    'department': dept.text.trim(),
                    'term': inst.s('currentTerm'),
                    'lab': lab,
                  }),
                  refresh: ['/admin/courses'],
                ),
              );
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ])));
  }

  Future<void> _enrol(BuildContext context, Json course) async {
    final List<Json> students;
    try {
      students = asJsonList(await ref.read(apiProvider).get('/admin/users', {'role': 'student'}));
    } catch (e) {
      if (context.mounted) toast(context, '$e');
      return;
    }
    if (!context.mounted) return;
    final picked = <String>{};
    var q = '';
    await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
          final shown = students.where((s) => '${s.s('name')} ${s.so('department') ?? ''}'.toLowerCase().contains(q.toLowerCase())).toList();
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Enrol in ${course.s('code')}', style: ctx.text.titleLarge),
            const SizedBox(height: Space.sm),
            SearchField(hint: 'Find students', onChanged: (v) => set(() => q = v)),
            for (final s in shown)
              Bleed(child: CheckboxListTile(
                contentPadding: tileInset,
                value: picked.contains(s.s('id')),
                onChanged: (v) => set(() => v! ? picked.add(s.s('id')) : picked.remove(s.s('id'))),
                title: Text(s.s('name')),
                subtitle: Text([s.so('department'), if (s['year'] != null) 'Year ${s.i('year')}', Fmt.masked(s.so('memberNumber'))].whereType<String>().join(' · ')),
              )),
            const SizedBox(height: Space.md),
            PrimaryButton(
              label: 'Enrol ${picked.length}',
              onPressed: () async {
                final ok = await guard(ctx, () => ref.act((api) => api.post('/admin/courses/${course.s('id')}/enrollments', {'studentIds': picked.toList()}), refresh: ['/admin/courses', '/admin/courses/${course.s('id')}']));
                if (ok && ctx.mounted) Navigator.pop(ctx);
              },
            ),
          ]);
        }));
  }

  Future<void> _slot(BuildContext context, Json course) async {
    final graph = ref.read(campusProvider).valueOrNull;
    final rooms = graph == null
        ? const <Poi>[]
        : (graph.pois.where((p) => const [PoiCategory.classroom, PoiCategory.lab, PoiCategory.auditorium].contains(p.category)).toList()..sort((a, b) => a.name.compareTo(b.name)));
    var weekday = 1;
    var start = const TimeOfDay(hour: 9, minute: 0), end = const TimeOfDay(hour: 10, minute: 0);
    Poi? room;
    var kind = 'Lecture';
    String hm(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Weekly class · ${course.s('code')}', style: ctx.text.titleLarge),
          const SizedBox(height: Space.md),
          Wrap(spacing: 6, children: [for (var d = 1; d <= 7; d++) ChoiceChip(label: Text(Fmt.weekdayShort(d)), selected: weekday == d, onSelected: (_) => set(() => weekday = d))]),
          const SizedBox(height: Space.md),
          Row(children: [
            ActionChip(label: Text('From ${hm(start)}'), onPressed: () async {
              final t = await showTimePicker(context: ctx, initialTime: start);
              if (t != null) set(() => start = t);
            }),
            const SizedBox(width: Space.sm),
            ActionChip(label: Text('To ${hm(end)}'), onPressed: () async {
              final t = await showTimePicker(context: ctx, initialTime: end);
              if (t != null) set(() => end = t);
            }),
          ]),
          const SizedBox(height: Space.md),
          DropdownButtonFormField<Poi>(
            initialValue: room,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Room'),
            items: [for (final r in rooms) DropdownMenuItem(value: r, child: Text('${r.name} · ${r.building}', overflow: TextOverflow.ellipsis))],
            onChanged: (v) => set(() => room = v),
          ),
          const SizedBox(height: Space.md),
          Wrap(spacing: 6, children: [for (final k in const ['Lecture', 'Tutorial', 'Lab', 'Seminar']) ChoiceChip(label: Text(k), selected: kind == k, onSelected: (_) => set(() => kind = k))]),
          const SizedBox(height: Space.lg),
          PrimaryButton(
            label: 'Add to timetable',
            onPressed: () async {
              final ok = await guard(ctx, () => ref.act(
                  (api) => api.post('/admin/courses/${course.s('id')}/slots', {'weekday': weekday, 'start': hm(start), 'end': hm(end), 'poiId': room?.id, 'kind': kind}),
                  refresh: ['/admin/courses', '/admin/courses/${course.s('id')}']));
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ])));
  }
}

// ---- Map --------------------------------------------------------------------------------------

/// Brings the campus's real paths, buildings and places in from OpenStreetMap (once; stored on our server).
class _OsmImportCard extends ConsumerStatefulWidget {
  const _OsmImportCard();

  @override
  ConsumerState<_OsmImportCard> createState() => _OsmImportCardState();
}

class _OsmImportCardState extends ConsumerState<_OsmImportCard> {
  final _lat = TextEditingController();
  final _lng = TextEditingController();
  double _radius = 700;
  bool _busy = false;
  bool _filled = false;

  @override
  void dispose() {
    _lat.dispose();
    _lng.dispose();
    super.dispose();
  }

  Future<void> _useHere() async {
    final gps = ref.read(gpsProvider.notifier);
    await gps.start();
    for (var i = 0; i < 40 && ref.read(gpsProvider).fix == null; i++) {
      final st = ref.read(gpsProvider).status;
      if (st != GpsStatus.starting && st != GpsStatus.live) break;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    final fix = ref.read(gpsProvider).fix;
    if (!mounted) return;
    if (fix == null) {
      toast(context, ref.read(gpsProvider).message);
      return;
    }
    setState(() {
      _lat.text = fix.latitude.toStringAsFixed(6);
      _lng.text = fix.longitude.toStringAsFixed(6);
    });
  }

  Future<void> _import() async {
    final lat = double.tryParse(_lat.text.trim()), lng = double.tryParse(_lng.text.trim());
    if (lat == null || lng == null) {
      toast(context, 'Enter the campus location as latitude and longitude.');
      return;
    }
    setState(() => _busy = true);
    try {
      await guard(context, () async {
        final r = await ref.read(apiProvider).post('/admin/map/import-osm', {'latitude': lat, 'longitude': lng, 'radius': _radius.round()}) as Json;
        ref.invalidate(campusProvider);
        ref.invalidate(getJson('/admin/institution'));
        if (mounted) toast(context, 'Imported ${r.i('places')} places and ${r.i('nodes')} path points.');
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final inst = (ref.watch(getJson('/admin/institution')).valueOrNull as Map?)?.cast<String, dynamic>();
    if (!_filled && inst != null) {
      _filled = true;
      if (inst['latitude'] is num) _lat.text = inst.d('latitude').toStringAsFixed(6);
      if (inst['longitude'] is num) _lng.text = inst.d('longitude').toStringAsFixed(6);
    }
    final imported = inst?.t('mapImportedAt');
    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const IconTile(Icons.public),
          const SizedBox(width: Space.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Real map from OpenStreetMap', style: context.text.titleMedium),
              Text(imported == null ? 'Not imported yet' : 'Last imported ${Fmt.dayLong(imported.toLocal())}', style: context.text.bodySmall),
            ]),
          ),
        ]),
        const SizedBox(height: Space.md),
        Text(
          "Solvio copies your campus's footpaths, buildings and places from OpenStreetMap into this server, "
          'so students get live GPS directions on a real map. Importing again replaces the earlier import; '
          'paths, places and QR checkpoints you added yourself are kept. If something is missing, add it on openstreetmap.org and import again.',
          style: context.text.bodySmall,
        ),
        const SizedBox(height: Space.md),
        Row(children: [
          Expanded(child: TextField(controller: _lat, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true), decoration: const InputDecoration(labelText: 'Latitude'))),
          const SizedBox(width: Space.sm),
          Expanded(child: TextField(controller: _lng, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true), decoration: const InputDecoration(labelText: 'Longitude'))),
        ]),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(onPressed: _useHere, icon: const Icon(Icons.my_location, size: 18), label: const Text("Use where I'm standing")),
        ),
        Text('Area: ${_radius.round()} m around that point', style: context.text.labelLarge),
        Slider(value: _radius, min: 200, max: 2500, divisions: 23, label: '${_radius.round()} m', onChanged: (v) => setState(() => _radius = v)),
        PrimaryButton(
          label: _busy ? 'Importing… (up to a minute)' : (imported == null ? 'Import campus map' : 'Import again'),
          icon: Icons.download_outlined,
          onPressed: _busy ? null : _import,
        ),
      ]),
    );
  }
}

class AdminMapScreen extends ConsumerWidget {
  const AdminMapScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final graph = ref.watch(campusProvider).valueOrNull;
    final cps = ref.watch(getJson('/admin/checkpoints'));
    final lifts = graph == null ? const <NavNode>[] : (graph.nodes.values.where((n) => n.kind == NodeKind.elevator).toList()..sort((a, b) => a.id.compareTo(b.id)));
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(title: const Text('Campus map'), bottom: const TabBar(tabs: [Tab(text: 'Map & lifts'), Tab(text: 'QR checkpoints')])),
        body: TabBarView(children: [
          ListView(padding: Space.page, children: [
            const Readable(child: _OsmImportCard()),
            const SizedBox(height: Space.lg),
            Readable(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('Put a lift under maintenance and step-free routes avoid it straight away for everyone.', style: context.text.bodyMedium),
                const SizedBox(height: Space.md),
                AppCard(
                  padding: const EdgeInsets.symmetric(vertical: Space.xs),
                  child: Column(children: [
                    for (final n in lifts)
                      SwitchListTile(
                        title: Text('${n.building} · ${floorName(n.floor)}'),
                        subtitle: Text(n.maintenanceNote ?? 'In service'),
                        value: n.maintenanceNote == null,
                        onChanged: (inService) async {
                          String? note;
                          if (!inService) {
                            final c = TextEditingController(text: 'Under maintenance');
                            note = await showDialog<String>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('Reason'),
                                content: TextField(controller: c),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                                  FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Save')),
                                ],
                              ),
                            );
                            if (note == null) return;
                          }
                          if (!context.mounted) return;
                          await guard(context, () async {
                            await ref.read(apiProvider).put('/admin/nodes/${n.id}/maintenance', {'note': note});
                            ref.invalidate(campusProvider);
                          });
                        },
                      ),
                  ]),
                ),
              ]),
            ),
          ]),
          AsyncView(cps, builder: (raw) {
            final list = asJsonList(raw);
            return ListView(padding: Space.page, children: [
              Readable(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text('Print each code as a QR sign and put it at that spot. Scanning it tells the app exactly where someone is — floor included.', style: context.text.bodyMedium),
                  const SizedBox(height: Space.md),
                  if (graph != null)
                    OutlinedButton.icon(
                      onPressed: () => _add(context, ref, graph),
                      icon: const Icon(Icons.add),
                      label: const Text('Add a checkpoint'),
                    ),
                  const SizedBox(height: Space.md),
                  AppCard(
                    padding: const EdgeInsets.symmetric(vertical: Space.xs),
                    child: Column(children: [
                      for (final c in list)
                        ListTile(
                          leading: const Icon(Icons.qr_code_2),
                          title: Text(c.s('label')),
                          subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            SelectableText(c.s('payload'), style: context.text.bodySmall?.copyWith(fontFamily: 'monospace')),
                            const SizedBox(height: 2),
                            c['facing'] == null
                                ? const StatusBadge('Set which way it faces for camera navigation', tone: Tone.warning, dense: true)
                                : StatusBadge('Faces ${bearingName((c['facing'] as num).toDouble())}', tone: Tone.success, dense: true),
                          ]),
                          onTap: () => _editFacing(context, ref, c),
                          trailing: IconButton(
                            tooltip: 'Remove',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => guard(context, () => ref.act((api) => api.delete('/admin/checkpoints/${c.s('id')}'), refresh: ['/admin/checkpoints'])),
                          ),
                        ),
                    ]),
                  ),
                ]),
              ),
            ]);
          }),
        ]),
      ),
    );
  }

  /// Which way the printed sign faces. With this, one scan gives camera navigation both position and direction.
  Future<void> _editFacing(BuildContext context, WidgetRef ref, Json c) async {
    var deg = (c['facing'] as num?)?.toDouble() ?? 0;
    final field = TextEditingController(text: c['facing'] == null ? '' : deg.round().toString());
    final save = await showAppSheet<bool>(context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Text('Which way does "${c.s('label')}" face?', style: ctx.text.titleLarge),
            const SizedBox(height: Space.sm),
            Text('Stand with your back flat against the sign and look straight ahead. Read the bearing from a compass app '
                '(0° north, 90° east) and enter it here. Within 5° is plenty.', style: ctx.text.bodyMedium),
            const SizedBox(height: Space.md),
            Center(
              child: Semantics(
                label: 'Sign faces ${bearingName(deg)}, ${deg.round()} degrees',
                child: SizedBox(
                  width: 160,
                  height: 160,
                  child: CustomPaint(painter: _FacingDial(deg, ctx.colors.primary, ctx.colors.outline, ctx.colors.onSurface)),
                ),
              ),
            ),
            const SizedBox(height: Space.sm),
            Wrap(alignment: WrapAlignment.center, spacing: 6, runSpacing: 6, children: [
              for (final (name, d) in const [('N', 0.0), ('NE', 45.0), ('E', 90.0), ('SE', 135.0), ('S', 180.0), ('SW', 225.0), ('W', 270.0), ('NW', 315.0)])
                ChoiceChip(
                  label: Text(name),
                  selected: (deg - d).abs() < 0.5,
                  onSelected: (_) => set(() {
                    deg = d;
                    field.text = d.round().toString();
                  }),
                ),
            ]),
            Slider(
              value: deg,
              max: 359,
              divisions: 359,
              label: '${deg.round()}°',
              onChanged: (v) => set(() {
                deg = v;
                field.text = v.round().toString();
              }),
            ),
            TextField(
              controller: field,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Bearing in degrees', suffixText: '°'),
              onChanged: (v) {
                final d = double.tryParse(v);
                if (d != null) set(() => deg = ((d % 360) + 360) % 360);
              },
            ),
            const SizedBox(height: Space.md),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
            if (c['facing'] != null) TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Clear')),
          ]);
        }));
    if (save == null || !context.mounted) return;
    await guard(context, () => ref.act((api) => api.put('/admin/checkpoints/${c.s('id')}', {'facing': save ? deg.toStringAsFixed(1) : null}),
        refresh: ['/admin/checkpoints']));
  }

  Future<void> _add(BuildContext context, WidgetRef ref, CampusGraph g) async {
    final places = g.pois.where((p) => p.nodeId != null && p.category != PoiCategory.block).toList()..sort((a, b) => a.name.compareTo(b.name));
    final picked = await showDialog<Poi>(
      context: context,
      builder: (ctx) => SimpleDialog(title: const Text('Where will the sign go?'), children: [
        SizedBox(
          height: 400,
          width: 360,
          child: ListView(children: [for (final p in places) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, p), child: Text('${p.name} · ${p.locationLine}'))]),
        ),
      ]),
    );
    if (picked == null || !context.mounted) return;
    await guard(context, () => ref.act((api) => api.post('/admin/checkpoints', {'nodeId': picked.nodeId, 'label': picked.name}), refresh: ['/admin/checkpoints']));
  }
}

// ---- Alerts & notices -------------------------------------------------------------------------

class AdminAlertsScreen extends ConsumerWidget {
  const AdminAlertsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = ref.watch(getJson('/campus/emergency'));
    final canPop = Navigator.of(context).canPop();
    return Scaffold(
      appBar: AppBar(leading: shellLeading(context), title: const Text('Alerts & notices'), actions: [if (!canPop) const ShellActions()]),
      body: ListView(padding: Space.page, children: [
        Readable(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            PrimaryButton(label: 'Send a safety alert', icon: Icons.warning_amber_rounded, onPressed: () => _alert(context, ref)),
            const SizedBox(height: Space.sm),
            PrimaryButton(label: 'Announce to everyone', icon: Icons.campaign_outlined, tonal: true, onPressed: () => _announce(context, ref)),
            const SizedBox(height: Space.sm),
            PrimaryButton(label: 'Transport notice', icon: Icons.directions_bus_outlined, tonal: true, onPressed: () => _transport(context, ref)),
            const SectionHeader('Active safety alerts'),
            AsyncView(e, compact: true, builder: (raw) {
              final alerts = (raw as Map).cast<String, dynamic>().l('alerts');
              if (alerts.isEmpty) return const EmptyState(icon: Icons.verified_user_outlined, title: 'No active alerts', compact: true);
              return Column(children: [
                for (final a in alerts)
                  AppCard(
                    padding: const EdgeInsets.all(Space.md),
                    child: Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(a.s('title'), style: context.text.titleSmall),
                          Text('${a.s('severity')} · ${a.t('expiresAt') == null ? 'until further notice' : 'until ${Fmt.day(a.t('expiresAt')!)} ${Fmt.time(a.t('expiresAt')!)}'}', style: context.text.bodySmall),
                        ]),
                      ),
                      TextButton(
                        onPressed: () => guard(context, () => ref.act((api) => api.delete('/admin/safety-alerts/${a.s('id')}'), refresh: ['/campus/emergency'])),
                        child: const Text('End'),
                      ),
                    ]),
                  ),
              ]);
            }),
          ]),
        ),
      ]),
    );
  }

  Future<void> _alert(BuildContext context, WidgetRef ref) async {
    final title = TextEditingController(), body = TextEditingController();
    var sev = 'warning';
    var hours = 6;
    await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Safety alert', style: ctx.text.titleLarge),
          const SizedBox(height: Space.sm),
          const Text('Goes to everyone at once and pops up in the app. Use it for things people need to act on.'),
          const SizedBox(height: Space.md),
          SegmentedButton<String>(
            segments: const [ButtonSegment(value: 'info', label: Text('Info')), ButtonSegment(value: 'warning', label: Text('Warning')), ButtonSegment(value: 'critical', label: Text('Critical'))],
            selected: {sev},
            onSelectionChanged: (v) => set(() => sev = v.first),
          ),
          const SizedBox(height: Space.md),
          TextField(controller: title, decoration: const InputDecoration(labelText: 'Headline')),
          const SizedBox(height: Space.md),
          TextField(controller: body, maxLines: 4, decoration: const InputDecoration(labelText: 'What should people do?')),
          const SizedBox(height: Space.md),
          Text('Show for $hours hours'),
          Slider(value: hours.toDouble(), min: 1, max: 72, divisions: 71, label: '$hours h', onChanged: (v) => set(() => hours = v.round())),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: ctx.tones.danger, minimumSize: const Size.fromHeight(48)),
            onPressed: () async {
              final ok = await guard(ctx, () => ref.act((api) => api.post('/admin/safety-alerts', {'title': title.text.trim(), 'body': body.text.trim(), 'severity': sev, 'hours': hours}),
                  refresh: ['/campus/emergency']));
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Send to everyone'),
          ),
        ])));
  }

  Future<void> _announce(BuildContext context, WidgetRef ref) async {
    final title = TextEditingController(), body = TextEditingController();
    await showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Announcement', style: ctx.text.titleLarge),
          const SizedBox(height: Space.md),
          TextField(controller: title, decoration: const InputDecoration(labelText: 'Title')),
          const SizedBox(height: Space.md),
          TextField(controller: body, maxLines: 5, decoration: const InputDecoration(labelText: 'Message')),
          const SizedBox(height: Space.lg),
          PrimaryButton(
            label: 'Send',
            onPressed: () async {
              final ok = await guard(ctx, () => ref.read(apiProvider).post('/admin/announcements', {'title': title.text.trim(), 'body': body.text.trim()}), success: 'Sent to every student and teacher.');
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ]));
  }

  Future<void> _transport(BuildContext context, WidgetRef ref) async {
    final Json t;
    try {
      t = (await ref.read(apiProvider).get('/campus/transport')) as Json;
    } catch (e) {
      if (context.mounted) toast(context, '$e');
      return;
    }
    if (!context.mounted) return;
    final routes = t.l('routes');
    final msg = TextEditingController();
    String? route;
    await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Transport notice', style: ctx.text.titleLarge),
          const SizedBox(height: Space.md),
          DropdownButtonFormField<String?>(
            isExpanded: true,
            initialValue: route,
            decoration: const InputDecoration(labelText: 'Route'),
            items: [const DropdownMenuItem(value: null, child: Text('All routes', overflow: TextOverflow.ellipsis)), for (final r in routes) DropdownMenuItem(value: r.s('id'), child: Text(r.s('name'), overflow: TextOverflow.ellipsis))],
            onChanged: (v) => set(() => route = v),
          ),
          const SizedBox(height: Space.md),
          TextField(controller: msg, maxLines: 3, decoration: const InputDecoration(labelText: 'Notice')),
          const SizedBox(height: Space.lg),
          PrimaryButton(
            label: 'Post',
            onPressed: () async {
              final ok = await guard(ctx, () => ref.act((api) => api.post('/admin/transport/notices', {'routeId': route, 'message': msg.text.trim()}), refresh: ['/campus/transport']));
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ])));
  }
}




class _SecurityNudge extends StatelessWidget {
  const _SecurityNudge({required this.icon, required this.tone, required this.title, required this.message, required this.action, required this.page});
  final IconData icon;
  final Color tone;
  final String title, message, action;
  final Widget page;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: Space.md),
        child: AppCard(
          padding: const EdgeInsets.all(Space.md),
          child: Row(children: [
            Icon(icon, color: tone, size: 30),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: context.text.titleSmall),
                const SizedBox(height: 2),
                Text(message, style: context.text.bodySmall),
              ]),
            ),
            const SizedBox(width: Space.sm),
            FilledButton.tonal(onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page)), child: Text(action)),
          ]),
        ),
      );
}


/// "north-east (45°)" for a compass bearing.
String bearingName(double deg) {
  const names = ['north', 'north-east', 'east', 'south-east', 'south', 'south-west', 'west', 'north-west'];
  return '${names[((deg % 360) / 45).round() % 8]} (${deg.round()}°)';
}

class _FacingDial extends CustomPainter {
  _FacingDial(this.deg, this.accent, this.ring, this.ink);
  final double deg;
  final Color accent, ring, ink;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 14;
    canvas.drawCircle(c, r, Paint()..color = ring..style = PaintingStyle.stroke..strokeWidth = 2);
    for (final (label, a) in const [('N', 0.0), ('E', 90.0), ('S', 180.0), ('W', 270.0)]) {
      final rad = a * math.pi / 180;
      final tp = TextPainter(text: TextSpan(text: label, style: TextStyle(color: ink, fontSize: 12, fontWeight: FontWeight.w700)), textDirection: TextDirection.ltr)..layout();
      tp.paint(canvas, c + Offset(math.sin(rad), -math.cos(rad)) * (r + 8) - Offset(tp.width / 2, tp.height / 2));
    }
    final rad = deg * math.pi / 180;
    final dir = Offset(math.sin(rad), -math.cos(rad));
    final tip = c + dir * (r - 6);
    final side = Offset(-dir.dy, dir.dx);
    final arrow = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo((c + side * 10).dx, (c + side * 10).dy)
      ..lineTo((c - side * 10).dx, (c - side * 10).dy)
      ..close();
    canvas.drawPath(arrow, Paint()..color = accent);
    // The sign itself: a bar across the centre, perpendicular to the way it faces.
    canvas.drawLine(c + side * 22, c - side * 22, Paint()..color = ink..strokeWidth = 5..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(_FacingDial old) => old.deg != deg;
}
