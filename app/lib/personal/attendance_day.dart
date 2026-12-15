import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../ui/components.dart';

/// Attendance for one date: for every subject, how many classes were held that day and how many you went
/// to. Saving a date again replaces it, so it can be corrected without ever double counting.
class MarkAttendanceScreen extends ConsumerStatefulWidget {
  const MarkAttendanceScreen({super.key, this.date, this.courseId});

  /// Starts on this date (default: today).
  final DateTime? date;

  /// Shows just this subject (from a course page); otherwise every running subject.
  final String? courseId;

  @override
  ConsumerState<MarkAttendanceScreen> createState() => _MarkAttendanceScreenState();
}

class _Row {
  _Row(this.data)
      : held = data.b('recorded') ? data.i('held') : data.i('scheduled'),
        attended = data.b('recorded') ? data.i('attended') : data.i('scheduled');
  final Json data;
  int held;
  int attended;
}

class _MarkAttendanceScreenState extends ConsumerState<MarkAttendanceScreen> {
  late DateTime _date = _dayOnly(widget.date ?? DateTime.now());
  DateTime? _today;
  List<_Row>? _rows;
  Object? _error;
  bool _saving = false;
  bool _dirty = false;

  static DateTime _dayOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _rows = null;
      _error = null;
      _dirty = false;
    });
    try {
      final res = (await ref.read(apiProvider).get('/personal/attendance', {'date': Fmt.isoDate(_date)}) as Map).cast<String, dynamic>();
      if (!mounted) return;
      setState(() {
        _today = DateTime.tryParse(res.s('today'));
        _rows = [
          for (final c in res.l('courses'))
            if (widget.courseId == null || c.s('courseId') == widget.courseId) _Row(c),
        ];
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  bool get _canGoForward => _today == null ? _date.isBefore(_dayOnly(DateTime.now())) : _date.isBefore(_today!);

  Future<void> _moveTo(DateTime d) async {
    if (_dirty && !await confirm(context, title: 'Leave without saving?', message: 'The numbers you changed for ${Fmt.dayLong(_date)} will be lost.', action: 'Leave')) return;
    setState(() => _date = _dayOnly(d));
    await _load();
  }

  Future<void> _pickDate() async {
    final last = _today ?? _dayOnly(DateTime.now());
    final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(last.year - 2), lastDate: last);
    if (d != null) await _moveTo(d);
  }

  Future<void> _save() async {
    final rows = _rows;
    if (rows == null) return;
    final entries = [
      for (final r in rows)
        if (r.held > 0 || r.data.b('recorded')) {'courseId': r.data.s('courseId'), 'held': r.held, 'attended': r.attended},
    ];
    if (entries.isEmpty) {
      toast(context, 'Set how many classes were held first.');
      return;
    }
    setState(() => _saving = true);
    final ok = await guard(
      context,
      () => ref.act((api) => api.put('/personal/attendance', {'date': Fmt.isoDate(_date), 'entries': entries}), refresh: ['/personal/overview']),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (!ok) return;
    haptic(ref);
    final held = entries.fold<int>(0, (n, e) => n + (e['held'] as int));
    final went = entries.fold<int>(0, (n, e) => n + (e['attended'] as int));
    toast(context, held == 0 ? 'Cleared ${Fmt.dayLong(_date)}.' : 'Saved: $went of $held classes on ${Fmt.dayLong(_date)}.');
    _dirty = false;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isToday = _today != null && _date == _today;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await confirm(context, title: 'Leave without saving?', action: 'Leave') && context.mounted) {
          _dirty = false;
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Mark attendance')),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.md, 0),
            child: Readable(
              child: AppCard(
                padding: const EdgeInsets.symmetric(horizontal: Space.xs, vertical: Space.xs),
                child: Row(children: [
                  IconButton(tooltip: 'Previous day', icon: const Icon(Icons.chevron_left), onPressed: () => _moveTo(_date.subtract(const Duration(days: 1)))),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(Radii.sm),
                      onTap: _pickDate,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: Space.xs),
                        child: Column(children: [
                          Text(isToday ? 'Today' : Fmt.dayLong(_date), style: context.text.titleMedium),
                          Text(isToday ? Fmt.dayLong(_date) : 'Tap to pick another day',
                              style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
                        ]),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next day',
                    icon: const Icon(Icons.chevron_right),
                    onPressed: _canGoForward ? () => _moveTo(_date.add(const Duration(days: 1))) : null,
                  ),
                ]),
              ),
            ),
          ),
          Expanded(child: _body(context)),
        ]),
        bottomNavigationBar: _rows == null || _rows!.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.md, Space.sm),
                  child: Readable(child: PrimaryButton(label: _saving ? 'Saving…' : 'Save ${isToday ? 'today' : Fmt.day(_date)}', icon: Icons.check, onPressed: _saving ? null : _save)),
                ),
              ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_error != null) return ErrorState(error: _error!, onRetry: _load);
    final rows = _rows;
    if (rows == null) return const LoadingSkeleton();
    if (rows.isEmpty) {
      return const EmptyState(
        icon: Icons.menu_book_outlined,
        title: 'No subjects to mark',
        message: 'Add your courses in Academics first. Subjects with weekly class times are filled in for their days.',
      );
    }
    return ListView(padding: Space.page.copyWith(bottom: Space.xl), children: [
      Readable(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
            'For each subject, set how many classes were held this day, then how many you attended. '
            'Leave a subject at 0 if it had no class.',
            style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
          ),
          const SizedBox(height: Space.md),
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.sm),
              child: _SubjectDay(
                row: r,
                onChanged: () => setState(() => _dirty = true),
              ),
            ),
        ]),
      ),
    ]);
  }
}

class _SubjectDay extends StatelessWidget {
  const _SubjectDay({required this.row, required this.onChanged});
  final _Row row;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final c = row.data;
    final color = parseHex(c.so('color')) ?? context.colors.primary;
    final code = c.s('code').trim();
    final scheduled = c.i('scheduled');
    final missed = row.held - row.attended;
    return AppCard(
      padding: const EdgeInsets.all(Space.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(width: 4, height: 36, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: Space.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c.s('name'), style: context.text.titleSmall),
              Text(
                [
                  if (code.isNotEmpty) code,
                  if (scheduled > 0) '$scheduled class${scheduled == 1 ? '' : 'es'} on this weekday',
                  if (c.b('recorded')) 'saved',
                ].join(' · '),
                style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
              ),
            ]),
          ),
        ]),
        const SizedBox(height: Space.md),
        Row(children: [
          Expanded(child: Text('Classes held', style: context.text.labelLarge)),
          IconButton.outlined(
            tooltip: 'One fewer class',
            icon: const Icon(Icons.remove),
            onPressed: row.held == 0
                ? null
                : () {
                    row.held--;
                    if (row.attended > row.held) row.attended = row.held;
                    onChanged();
                  },
          ),
          SizedBox(
            width: 44,
            child: Text('${row.held}', textAlign: TextAlign.center, style: context.text.titleLarge?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
          ),
          IconButton.outlined(
            tooltip: 'One more class',
            icon: const Icon(Icons.add),
            onPressed: row.held >= 12
                ? null
                : () {
                    // A new class is assumed attended; tap a lower number below if not.
                    row.held++;
                    row.attended++;
                    onChanged();
                  },
          ),
        ]),
        if (row.held > 0) ...[
          const SizedBox(height: Space.sm),
          Text('I attended', style: context.text.labelLarge),
          const SizedBox(height: Space.xs),
          Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
            for (var n = row.held; n >= 0; n--)
              ChoiceChip(
                label: Text(n == row.held ? (row.held == 1 ? 'Yes' : 'All $n') : n == 0 ? (row.held == 1 ? 'No' : 'None') : '$n'),
                selected: row.attended == n,
                onSelected: (_) {
                  row.attended = n;
                  onChanged();
                },
              ),
          ]),
          const SizedBox(height: Space.xs),
          Text(
            missed == 0 ? 'Present for all ${row.held}.' : 'Present for ${row.attended}, missed $missed.',
            style: context.text.bodySmall?.copyWith(color: missed == 0 ? context.tones.success : context.tones.danger),
          ),
        ] else if (c.b('recorded'))
          Padding(
            padding: const EdgeInsets.only(top: Space.xs),
            child: Text('Saving 0 removes this day for this subject.', style: context.text.bodySmall),
          ),
      ]),
    );
  }
}
