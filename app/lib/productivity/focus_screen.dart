import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../ui/charts.dart';
import '../ui/components.dart';

enum _Phase { idle, focus, rest }

/// Pomodoro-style focus timer. Completed focus blocks are logged to the account so the stats and
/// streak follow you between devices. "Focus mode" hides everything but the clock.
class FocusScreen extends ConsumerStatefulWidget {
  const FocusScreen({super.key});

  @override
  ConsumerState<FocusScreen> createState() => _FocusScreenState();
}

class _FocusScreenState extends ConsumerState<FocusScreen> {
  int _focusMin = 25, _restMin = 5;
  _Phase _phase = _Phase.idle;
  Duration _left = Duration.zero;
  Timer? _t;
  bool _paused = false;
  bool _zen = false;
  String? _courseId;
  int _blocks = 0;
  DateTime? _startedAt;

  @override
  void dispose() {
    _t?.cancel();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _start(_Phase p) {
    _t?.cancel();
    setState(() {
      _phase = p;
      _paused = false;
      _left = Duration(minutes: p == _Phase.focus ? _focusMin : _restMin);
      if (p == _Phase.focus) _startedAt = DateTime.now();
    });
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_paused) return;
      setState(() => _left -= const Duration(seconds: 1));
      if (_left <= Duration.zero) _complete();
    });
  }

  Future<void> _complete() async {
    _t?.cancel();
    if (ref.read(settingsProvider).haptics) HapticFeedback.heavyImpact();
    if (_phase == _Phase.focus) {
      _blocks++;
      await _log(_focusMin);
      if (mounted) {
        toast(context, 'Nice work — $_focusMin minutes logged. Take a short break.');
        _start(_Phase.rest);
      }
    } else {
      if (mounted) setState(() => _phase = _Phase.idle);
      if (mounted) toast(context, 'Break over. Ready for another round?');
    }
  }

  Future<void> _log(int minutes) async {
    if (minutes <= 0) return;
    try {
      await ref.read(apiProvider).post('/me/study-sessions', {
        'minutes': minutes,
        'startedAt': (_startedAt ?? DateTime.now().subtract(Duration(minutes: minutes))).toUtc().toIso8601String(),
        'courseId': _courseId,
      });
      ref.invalidate(getJson('/me/study-sessions/stats'));
      ref.invalidate(getJson('/me/study-sessions?days=90'));
    } catch (_) {}
  }

  Future<void> _stop() async {
    _t?.cancel();
    if (_phase == _Phase.focus && _startedAt != null) {
      final m = DateTime.now().difference(_startedAt!).inMinutes;
      if (m >= 5) await _log(m);
    }
    if (mounted) {
      setState(() {
        _phase = _Phase.idle;
        _zen = false;
      });
    }
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  void _toggleZen() {
    setState(() => _zen = !_zen);
    SystemChrome.setEnabledSystemUIMode(_zen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
  }

  @override
  Widget build(BuildContext context) {
    final total = Duration(minutes: _phase == _Phase.rest ? _restMin : _focusMin).inSeconds;
    final progress = _phase == _Phase.idle ? 0.0 : 1 - _left.inSeconds / total;
    final mm = _left.inMinutes.remainder(60).toString().padLeft(2, '0'), ss = _left.inSeconds.remainder(60).toString().padLeft(2, '0');
    final clock = Column(mainAxisSize: MainAxisSize.min, children: [
      ProgressRing(
        value: progress,
        size: 240,
        stroke: 12,
        color: _phase == _Phase.rest ? context.tones.success : context.colors.primary,
        center: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_phase == _Phase.idle ? '$_focusMin:00' : '$mm:$ss', style: context.text.displayMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
          Text(switch (_phase) { _Phase.idle => 'Ready', _Phase.focus => _paused ? 'Paused' : 'Focus', _Phase.rest => 'Break' }, style: context.text.titleSmall),
        ]),
      ),
      const SizedBox(height: Space.xl),
      if (_phase == _Phase.idle)
        SizedBox(width: 240, child: PrimaryButton(label: 'Start focusing', icon: Icons.play_arrow, onPressed: () async => _start(_Phase.focus)))
      else
        Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton.filledTonal(iconSize: 32, tooltip: _paused ? 'Resume' : 'Pause', onPressed: () => setState(() => _paused = !_paused), icon: Icon(_paused ? Icons.play_arrow : Icons.pause)),
          const SizedBox(width: Space.lg),
          IconButton.outlined(iconSize: 32, tooltip: 'Stop', onPressed: _stop, icon: const Icon(Icons.stop)),
          const SizedBox(width: Space.lg),
          IconButton.outlined(iconSize: 32, tooltip: _zen ? 'Leave focus mode' : 'Focus mode', onPressed: _toggleZen, icon: Icon(_zen ? Icons.fullscreen_exit : Icons.fullscreen)),
        ]),
      if (_blocks > 0) Padding(padding: const EdgeInsets.only(top: Space.md), child: Text('$_blocks round${_blocks == 1 ? '' : 's'} done this sitting')),
    ]);

    if (_zen) {
      return Scaffold(body: SafeArea(child: Center(child: clock)));
    }
    final s = ref.watch(sessionProvider);
    // Signing out: this screen is still fading away for a moment with no account.
    if (s == null) return const SizedBox.shrink();
    final personalTerms = s.isPersonal ? asJsonList((ref.watch(getJson('/personal/overview')).valueOrNull as Map?)?['terms']) : const <Json>[];
    final courses = s.isStudent
        ? asJsonList((ref.watch(getJson('/student/academics')).valueOrNull as Map?)?['courses'])
        : personalTerms.isEmpty
            ? const <Json>[]
            : [
                for (final c in personalTerms.last.l('courses'))
                  {'courseId': c.s('id'), 'code': c.s('code').isEmpty ? c.s('name') : c.s('code'), 'name': c.s('name')},
              ];
    final stats = ref.watch(getJson('/me/study-sessions/stats'));
    return Scaffold(
      appBar: AppBar(title: const Text('Focus')),
      body: ListView(padding: Space.page, children: [
        Readable(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: Space.lg),
            Center(child: clock),
            const SizedBox(height: Space.xl),
            if (_phase == _Phase.idle) ...[
              Wrap(alignment: WrapAlignment.center, spacing: Space.sm, runSpacing: Space.sm, children: [
                for (final (f, r) in const [(25, 5), (50, 10), (90, 15)])
                  ChoiceChip(label: Text('$f / $r'), selected: _focusMin == f, onSelected: (_) => setState(() {
                        _focusMin = f;
                        _restMin = r;
                      })),
              ]),
              if (courses.isNotEmpty) ...[
                const SizedBox(height: Space.md),
                DropdownButtonFormField<String?>(
                  isExpanded: true,
                  initialValue: _courseId,
                  decoration: const InputDecoration(labelText: 'Studying for (optional)'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('Nothing in particular', overflow: TextOverflow.ellipsis)),
                    for (final c in courses) DropdownMenuItem(value: c.s('courseId'), child: Text(c.s('code') == c.s('name') ? c.s('name') : '${c.s('code')} · ${c.s('name')}', overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) => setState(() => _courseId = v),
                ),
              ],
            ],
            const SectionHeader('Your study time'),
            AsyncView(stats, compact: true, builder: (raw) {
              final d = (raw as Map).cast<String, dynamic>();
              final byCourse = d.l('byCourse');
              final days = d.l('days');
              final maxDay = days.fold<int>(1, (a, x) => x.i('minutes') > a ? x.i('minutes') : a);
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(child: StatCard(label: 'Today', value: Fmt.minutes(d.i('today')), icon: Icons.today)),
                  const SizedBox(width: Space.md),
                  Expanded(child: StatCard(label: 'This week', value: Fmt.minutes(d.i('week')), icon: Icons.date_range, tone: Tone.accent)),
                  const SizedBox(width: Space.md),
                  Expanded(child: StatCard(label: 'Streak', value: '${d.i('streak')} d', icon: Icons.local_fire_department_outlined, tone: Tone.warning)),
                ]),
                const SizedBox(height: Space.md),
                AppCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Last four weeks', style: context.text.titleSmall),
                    const SizedBox(height: Space.md),
                    DayGrid(days: [for (final x in days) (parseDate(x.s('date')), x.i('minutes') == 0 ? null : x.i('minutes') / maxDay, null)]),
                  ]),
                ),
                if (byCourse.isNotEmpty) ...[
                  const SizedBox(height: Space.md),
                  AppCard(
                    child: BarChart(
                      maxValue: byCourse.fold<double>(1, (a, x) => x.d('minutes') > a ? x.d('minutes') : a),
                      valueLabel: (v) => '${v.round()}m',
                      data: [for (final x in byCourse) BarDatum(x.s('code'), x.d('minutes'))],
                    ),
                  ),
                ],
              ]);
            }),
          ]),
        ),
      ]),
    );
  }
}
