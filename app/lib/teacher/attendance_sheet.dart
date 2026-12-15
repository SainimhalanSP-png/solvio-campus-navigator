import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../ui/components.dart';

/// Teacher-only: mark who was present for one class meeting. Everyone starts as present; tap to flip.
class AttendanceSheet extends ConsumerStatefulWidget {
  const AttendanceSheet({super.key, required this.courseId, required this.slotId, required this.date, required this.title});
  final String courseId, slotId, date, title;

  @override
  ConsumerState<AttendanceSheet> createState() => _AttendanceSheetState();
}

class _AttendanceSheetState extends ConsumerState<AttendanceSheet> {
  Map<String, bool>? _present;
  String _filter = '';

  String get _path => '/teacher/courses/${widget.courseId}/attendance?slotId=${widget.slotId}&date=${widget.date}';

  @override
  Widget build(BuildContext context) {
    final sheet = ref.watch(getJson(_path));
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: AsyncView(sheet, onRetry: () => ref.invalidate(getJson(_path)), builder: (raw) {
        final d = (raw as Map).cast<String, dynamic>();
        final students = d.l('students');
        _present ??= {for (final s in students) s.s('studentId'): s['present'] as bool? ?? true};
        final p = _present!;
        final absent = p.values.where((v) => !v).length;
        final shown = students.where((s) => _filter.isEmpty || s.s('name').toLowerCase().contains(_filter.toLowerCase())).toList();
        return Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.lg, 0),
            child: Readable(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${Fmt.dayLong(parseDate(d.s('date')))} · ${Fmt.hm(d.s('start'))}–${Fmt.hm(d.s('end'))}', style: context.text.titleSmall),
                if (d.b('alreadyTaken'))
                  Padding(padding: const EdgeInsets.only(top: 4), child: StatusBadge('Already taken — saving updates it', tone: Tone.info)),
                const SizedBox(height: Space.md),
                Row(children: [
                  Expanded(child: SearchField(hint: 'Find a student', onChanged: (v) => setState(() => _filter = v))),
                  const SizedBox(width: Space.sm),
                  PopupMenuButton<bool>(
                    tooltip: 'Mark everyone',
                    icon: const Icon(Icons.done_all),
                    onSelected: (v) => setState(() => p.updateAll((_, _) => v)),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: true, child: Text('Mark all present')),
                      PopupMenuItem(value: false, child: Text('Mark all absent')),
                    ],
                  ),
                ]),
              ]),
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: Space.sm),
              itemCount: shown.length,
              itemBuilder: (_, i) {
                final s = shown[i];
                final id = s.s('studentId');
                final here = p[id] ?? true;
                return Readable(
                  child: ListTile(
                    leading: Avatar(name: s.s('name'), seed: id, size: 36),
                    title: Text(s.s('name')),
                    subtitle: Text(Fmt.masked(s.so('memberNumber'))),
                    onTap: () {
                      haptic(ref);
                      setState(() => p[id] = !here);
                    },
                    trailing: SegmentedButton<bool>(
                      showSelectedIcon: false,
                      style: const ButtonStyle(visualDensity: VisualDensity.compact),
                      segments: const [ButtonSegment(value: true, label: Text('Present')), ButtonSegment(value: false, label: Text('Absent'))],
                      selected: {here},
                      onSelectionChanged: (v) => setState(() => p[id] = v.first),
                    ),
                  ),
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(Space.lg),
              child: Readable(
                child: PrimaryButton(
                  label: 'Save · ${students.length - absent} present, $absent absent',
                  icon: Icons.check,
                  onPressed: () async {
                    final ok = await guard(
                      context,
                      () => ref.act(
                        (api) => api.post('/teacher/courses/${widget.courseId}/attendance', {
                          'slotId': widget.slotId,
                          'date': widget.date,
                          'records': [for (final e in p.entries) {'studentId': e.key, 'present': e.value}],
                        }),
                        refresh: [_path, '/teacher/dashboard', '/teacher/courses/${widget.courseId}', '/teacher/courses'],
                      ),
                      success: 'Attendance saved. Students who dropped below the target are told privately.',
                    );
                    if (ok && context.mounted) Navigator.pop(context);
                  },
                ),
              ),
            ),
          ),
        ]);
      }),
    );
  }
}

/// Teacher-only: enter scores for one assessment.
class MarksSheet extends ConsumerStatefulWidget {
  const MarksSheet({super.key, required this.assessmentId, required this.courseId});
  final String assessmentId, courseId;

  @override
  ConsumerState<MarksSheet> createState() => _MarksSheetState();
}

class _MarksSheetState extends ConsumerState<MarksSheet> {
  final Map<String, TextEditingController> _c = {};

  String get _path => '/teacher/assessments/${widget.assessmentId}/marks';

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sheet = ref.watch(getJson(_path));
    return Scaffold(
      appBar: AppBar(title: Text(sheet.valueOrNull is Map ? '${(sheet.value as Map)['courseCode']} · ${(sheet.value as Map)['name']}' : 'Marks')),
      body: AsyncView(sheet, builder: (raw) {
        final d = (raw as Map).cast<String, dynamic>();
        final max = d.d('maxMarks');
        final rows = d.l('students');
        for (final r in rows) {
          _c.putIfAbsent(r.s('studentId'), () {
            final v = r.dn('score');
            return TextEditingController(text: v == null ? '' : (v % 1 == 0 ? v.toStringAsFixed(0) : v.toString()));
          });
        }
        final scores = rows.map((r) => double.tryParse(_c[r.s('studentId')]!.text)).whereType<double>().toList();
        final avg = scores.isEmpty ? null : scores.reduce((a, b) => a + b) / scores.length;
        return Column(children: [
          Padding(
            padding: const EdgeInsets.all(Space.lg),
            child: Readable(
              child: Row(children: [
                Expanded(child: StatCard(label: 'Out of', value: max.toStringAsFixed(0), caption: '${d.d('weight').round()}% of the course')),
                const SizedBox(width: Space.md),
                Expanded(child: StatCard(label: 'Average', value: avg == null ? '—' : avg.toStringAsFixed(1), caption: '${scores.length}/${rows.length} entered', tone: Tone.accent)),
              ]),
            ),
          ),
          Expanded(
            child: ListView(children: [
              for (final r in rows)
                Readable(
                  child: ListTile(
                    title: Text(r.s('name')),
                    subtitle: Text(Fmt.masked(r.so('memberNumber'))),
                    trailing: SizedBox(
                      width: 96,
                      child: TextField(
                        controller: _c[r.s('studentId')],
                        textAlign: TextAlign.end,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(isDense: true, suffixText: '/${max.round()}'),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(Space.lg),
              child: Readable(
                child: PrimaryButton(
                  label: 'Save marks',
                  icon: Icons.check,
                  onPressed: () async {
                    final body = <Json>[];
                    for (final r in rows) {
                      final t = _c[r.s('studentId')]!.text.trim();
                      final v = t.isEmpty ? null : double.tryParse(t);
                      if (t.isNotEmpty && (v == null || v < 0 || v > max)) {
                        toast(context, 'Check ${r.s('name')}: scores must be between 0 and ${max.round()}.');
                        return;
                      }
                      body.add({'studentId': r.s('studentId'), 'score': v});
                    }
                    final ok = await guard(context,
                        () => ref.act((api) => api.put(_path, body), refresh: [_path, '/teacher/courses/${widget.courseId}']),
                        success: 'Saved. Students with new marks are notified.');
                    if (ok && context.mounted) Navigator.pop(context);
                  },
                ),
              ),
            ),
          ),
        ]);
      }),
    );
  }
}
