import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../shell/shell_state.dart';
import '../ui/components.dart';

/// Campus shuttles and buses from the published timetable.
class TransportScreen extends ConsumerWidget {
  const TransportScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(getJson('/campus/transport'));
    return Scaffold(
      appBar: AppBar(title: const Text('Transport')),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(getJson('/campus/transport')),
        child: AsyncView(t, onRetry: () => ref.invalidate(getJson('/campus/transport')), builder: (raw) {
          final d = (raw as Map).cast<String, dynamic>();
          final routes = d.l('routes');
          return ListView(padding: Space.page, children: [
            Readable(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final n in d.l('notices'))
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.md),
                    child: AppCard(
                      color: context.tones.warning.withValues(alpha: 0.1),
                      padding: const EdgeInsets.all(Space.md),
                      child: Row(children: [
                        Icon(Icons.info_outline, color: context.tones.warning),
                        const SizedBox(width: Space.md),
                        Expanded(child: Text(n.s('message'))),
                      ]),
                    ),
                  ),
                if (routes.isEmpty) const EmptyState(icon: Icons.directions_bus_outlined, title: 'No routes published'),
                for (final r in routes) _RouteCard(r: r),
                const SizedBox(height: Space.md),
                Text(d.s('note'), style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
              ]),
            ),
          ]);
        }),
      ),
    );
  }
}

class _RouteCard extends ConsumerStatefulWidget {
  const _RouteCard({required this.r});
  final Json r;

  @override
  ConsumerState<_RouteCard> createState() => _RouteCardState();
}

class _RouteCardState extends ConsumerState<_RouteCard> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final r = widget.r;
    final color = parseHex(r.so('color')) ?? context.colors.primary;
    final upcoming = (r['upcoming'] as List? ?? const []).cast<String>();
    final next = r['minutesToNext'] as int?;
    final stops = r.l('stops');
    final deps = (r['departures'] as List? ?? const []).cast<String>();
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.md),
      child: AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(width: 12, height: 40, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6))),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(r.s('name'), style: context.text.titleMedium),
                if (r.so('description') != null) Text(r.s('description'), style: context.text.bodySmall),
              ]),
            ),
            if (!r.b('runsToday'))
              const StatusBadge('Not running today', dense: true)
            else if (next != null)
              StatusBadge(next == 0 ? 'Leaving now' : 'Next in ${Fmt.minutes(next)}', tone: next <= 5 ? Tone.warning : Tone.success),
          ]),
          if (upcoming.isNotEmpty) ...[
            const SizedBox(height: Space.md),
            Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [for (final u in upcoming.take(6)) Chip(label: Text(Fmt.hm(u)))]),
          ],
          const SizedBox(height: Space.md),
          for (var i = 0; i < stops.length; i++)
            Row(children: [
              SizedBox(
                width: 24,
                height: 28,
                child: CustomPaint(painter: _StopPainter(color, first: i == 0, last: i == stops.length - 1)),
              ),
              const SizedBox(width: Space.sm),
              Expanded(child: Text(stops[i].s('name'))),
              Text('+${stops[i].i('offset')} min', style: context.text.labelSmall),
            ]),
          const SizedBox(height: Space.sm),
          // Wraps onto two lines on narrow phones instead of overflowing.
          Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
            if (r.so('campusStopPoiId') != null)
              TextButton.icon(
                onPressed: () {
                  Navigator.of(context).popUntil((x) => x.isFirst);
                  showOnMap(ref, poiId: r.s('campusStopPoiId'), navigate: true);
                },
                icon: const Icon(Icons.directions_walk, size: 18),
                label: const Text('Walk to the stop'),
              ),
            TextButton(onPressed: () => setState(() => _all = !_all), child: Text(_all ? 'Hide timetable' : 'Full timetable')),
          ]),
          if (_all) Wrap(spacing: 6, runSpacing: 6, children: [for (final dep in deps) StatusBadge(Fmt.hm(dep), dense: true)]),
        ]),
      ),
    );
  }
}

class _StopPainter extends CustomPainter {
  _StopPainter(this.color, {required this.first, required this.last});
  final Color color;
  final bool first, last;

  @override
  void paint(Canvas canvas, Size s) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 3;
    final c = Offset(s.width / 2, s.height / 2);
    if (!first) canvas.drawLine(Offset(c.dx, 0), c, p);
    if (!last) canvas.drawLine(c, Offset(c.dx, s.height), p);
    canvas.drawCircle(c, 6, Paint()..color = Colors.white);
    canvas.drawCircle(c, 6, p..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(_StopPainter old) => false;
}
