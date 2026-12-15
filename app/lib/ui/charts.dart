import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// Hand-drawn charts (no chart package): one restrained style — thin gridlines, no 3D, the series in
/// primary, the item that matters in amber, numbers labelled directly so no legend lookup is needed.

class BarDatum {
  final String label;
  final double value;
  final bool highlight;
  final bool hatched; // e.g. an estimated/in-progress value
  const BarDatum(this.label, this.value, {this.highlight = false, this.hatched = false});
}

class BarChart extends StatelessWidget {
  const BarChart({super.key, required this.data, required this.maxValue, this.height = 160, this.valueLabel, this.semanticLabel});

  final List<BarDatum> data;
  final double maxValue;
  final double height;
  final String Function(double)? valueLabel;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: semanticLabel ?? data.map((d) => '${d.label}: ${valueLabel?.call(d.value) ?? d.value}').join(', '),
      child: SizedBox(
        height: height,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: MediaQuery.of(context).disableAnimations ? Duration.zero : const Duration(milliseconds: 800),
          curve: Curves.easeOutCubic,
          builder: (context, t, _) => CustomPaint(
            size: Size.infinite,
            painter: _BarPainter(
              data: data,
              maxValue: maxValue,
              t: t,
              bar: context.colors.primary,
              accent: context.tones.accent,
              grid: context.colors.outlineVariant,
              text: context.text.labelSmall!.copyWith(color: context.colors.onSurfaceVariant),
              valueText: context.text.labelSmall!.copyWith(color: context.colors.onSurface, fontWeight: FontWeight.w700),
              valueLabel: valueLabel ?? (v) => v.toStringAsFixed(1),
            ),
          ),
        ),
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter({
    required this.data,
    required this.maxValue,
    required this.t,
    required this.bar,
    required this.accent,
    required this.grid,
    required this.text,
    required this.valueText,
    required this.valueLabel,
  });

  final List<BarDatum> data;
  final double maxValue, t;
  final Color bar, accent, grid;
  final TextStyle text, valueText;
  final String Function(double) valueLabel;

  @override
  void paint(Canvas canvas, Size size) {
    if (data.isEmpty) return;
    const labelH = 18.0, topPad = 18.0;
    final chartH = size.height - labelH - topPad;
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 0; i <= 2; i++) {
      final y = topPad + chartH * i / 2;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    final slot = size.width / data.length;
    final w = math.min(36.0, slot * 0.56);
    for (var i = 0; i < data.length; i++) {
      final d = data[i];
      final h = chartH * (d.value / maxValue).clamp(0, 1) * t;
      final x = slot * i + (slot - w) / 2;
      final r = RRect.fromRectAndCorners(Rect.fromLTWH(x, topPad + chartH - h, w, h),
          topLeft: const Radius.circular(6), topRight: const Radius.circular(6));
      final color = d.highlight ? accent : bar;
      canvas.drawRRect(r, Paint()..color = d.hatched ? color.withValues(alpha: 0.35) : color);
      if (d.hatched) {
        canvas.drawRRect(r, Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5);
      }
      _text(canvas, valueLabel(d.value), valueText, Offset(x + w / 2, topPad + chartH - h - 15));
      _text(canvas, d.label, text, Offset(x + w / 2, size.height - labelH + 3));
    }
  }

  void _text(Canvas c, String s, TextStyle style, Offset center) {
    final tp = TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.ltr)..layout();
    tp.paint(c, Offset(center.dx - tp.width / 2, center.dy));
  }

  @override
  bool shouldRepaint(_BarPainter old) => old.t != t || old.data != data || old.bar != bar;
}

/// Line chart for trends (weekly attendance %, marks over time). Optional horizontal target line.
class TrendLine extends StatelessWidget {
  const TrendLine({super.key, required this.values, this.labels = const [], this.minY = 0, this.maxY = 100, this.target, this.height = 140});

  final List<double> values;
  final List<String> labels;
  final double minY, maxY;
  final double? target;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Trend: ${values.map((v) => v.toStringAsFixed(0)).join(', ')}',
      child: SizedBox(
        height: height,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: MediaQuery.of(context).disableAnimations ? Duration.zero : const Duration(milliseconds: 900),
          curve: Curves.easeOutCubic,
          builder: (context, t, _) => CustomPaint(
            size: Size.infinite,
            painter: _TrendPainter(
              values: values,
              labels: labels,
              minY: minY,
              maxY: maxY,
              target: target,
              t: t,
              line: context.colors.primary,
              targetColor: context.tones.accent,
              grid: context.colors.outlineVariant,
              text: context.text.labelSmall!.copyWith(color: context.colors.onSurfaceVariant),
            ),
          ),
        ),
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter({
    required this.values,
    required this.labels,
    required this.minY,
    required this.maxY,
    required this.target,
    required this.t,
    required this.line,
    required this.targetColor,
    required this.grid,
    required this.text,
  });

  final List<double> values;
  final List<String> labels;
  final double minY, maxY, t;
  final double? target;
  final Color line, targetColor, grid;
  final TextStyle text;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final labelH = labels.isEmpty ? 0.0 : 18.0;
    final h = size.height - labelH - 8;
    double y(double v) => 4 + h - h * ((v - minY) / (maxY - minY)).clamp(0, 1);
    final step = values.length == 1 ? 0.0 : size.width / (values.length - 1);
    final grid0 = Paint()
      ..color = grid
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, y(minY)), Offset(size.width, y(minY)), grid0);
    if (target != null) {
      final ty = y(target!);
      final dash = Paint()
        ..color = targetColor
        ..strokeWidth = 1.5;
      for (double x = 0; x < size.width; x += 8) {
        canvas.drawLine(Offset(x, ty), Offset(math.min(x + 4, size.width), ty), dash);
      }
    }
    final path = Path();
    final fill = Path();
    final visible = (values.length - 1) * t;
    for (var i = 0; i < values.length; i++) {
      if (i > visible + 1) break;
      final p = Offset(step * i, y(values[i]));
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
        fill.moveTo(p.dx, y(minY));
        fill.lineTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
        fill.lineTo(p.dx, p.dy);
      }
    }
    final lastX = step * math.min(values.length - 1, visible.ceil());
    fill
      ..lineTo(lastX, y(minY))
      ..close();
    canvas.drawPath(fill, Paint()..color = line.withValues(alpha: 0.08));
    canvas.drawPath(
        path,
        Paint()
          ..color = line
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round);
    for (var i = 0; i < values.length && i <= visible; i++) {
      canvas.drawCircle(Offset(step * i, y(values[i])), 3.2, Paint()..color = line);
    }
    if (labels.isNotEmpty) {
      final every = (labels.length / 6).ceil().clamp(1, 99);
      for (var i = 0; i < labels.length; i += every) {
        final tp = TextPainter(text: TextSpan(text: labels[i], style: text), textDirection: TextDirection.ltr)..layout();
        final x = (step * i - tp.width / 2).clamp(0.0, size.width - tp.width);
        tp.paint(canvas, Offset(x, size.height - labelH + 4));
      }
    }
  }

  @override
  bool shouldRepaint(_TrendPainter old) => old.t != t || old.values != values;
}

/// Donut chart for distributions (grades A/B/C…). Labels are drawn as a list beside it.
class DonutChart extends StatelessWidget {
  const DonutChart({super.key, required this.slices, this.size = 120, this.center});

  final List<(String, double, Color)> slices;
  final double size;
  final Widget? center;

  @override
  Widget build(BuildContext context) {
    final total = slices.fold<double>(0, (a, s) => a + s.$2);
    return Row(children: [
      SizedBox(
        width: size,
        height: size,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: MediaQuery.of(context).disableAnimations ? Duration.zero : const Duration(milliseconds: 900),
          curve: Curves.easeOutCubic,
          builder: (_, t, _) => CustomPaint(
            painter: _DonutPainter(slices, total, t, context.colors.surface),
            child: Center(child: center),
          ),
        ),
      ),
      const SizedBox(width: Space.lg),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final s in slices.where((s) => s.$2 > 0))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Container(width: 10, height: 10, decoration: BoxDecoration(color: s.$3, borderRadius: BorderRadius.circular(3))),
                  const SizedBox(width: Space.sm),
                  Expanded(child: Text(s.$1, style: context.text.bodyMedium)),
                  Text('${s.$2.toInt()}', style: context.text.labelLarge),
                ]),
              ),
          ],
        ),
      ),
    ]);
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter(this.slices, this.total, this.t, this.gap);
  final List<(String, double, Color)> slices;
  final double total, t;
  final Color gap;

  @override
  void paint(Canvas canvas, Size size) {
    if (total <= 0) return;
    final rect = (Offset.zero & size).deflate(10);
    var start = -math.pi / 2;
    for (final s in slices) {
      if (s.$2 <= 0) continue;
      final sweep = math.pi * 2 * (s.$2 / total) * t;
      canvas.drawArc(rect, start, sweep, false, Paint()
        ..color = s.$3
        ..style = PaintingStyle.stroke
        ..strokeWidth = 18);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter old) => old.t != t;
}

/// GitHub-style calendar grid of days (attendance history, study minutes, habit check-ins).
class DayGrid extends StatelessWidget {
  const DayGrid({super.key, required this.days, this.cell = 14, this.legend});

  /// (date, intensity 0..1 or null for "no data", tone override)
  final List<(DateTime, double?, Color?)> days;
  final double cell;
  final Widget? legend;

  @override
  Widget build(BuildContext context) {
    if (days.isEmpty) return const SizedBox.shrink();
    final first = days.first.$1;
    final offset = first.weekday - 1;
    final cells = [...List<(DateTime, double?, Color?)?>.filled(offset, null), ...days];
    final weeks = (cells.length / 7).ceil();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        reverse: true,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Column(children: [
            for (final d in const ['M', '', 'W', '', 'F', '', 'S'])
              SizedBox(
                height: cell + 3,
                width: 14,
                child: Text(d, style: context.text.labelSmall?.copyWith(color: context.colors.onSurfaceVariant, fontSize: 9)),
              ),
          ]),
          for (var w = 0; w < weeks; w++)
            Column(children: [
              for (var d = 0; d < 7; d++)
                Builder(builder: (context) {
                  final i = w * 7 + d;
                  final c = i < cells.length ? cells[i] : null;
                  Color color;
                  if (c == null || c.$2 == null) {
                    color = c == null ? Colors.transparent : context.tones.subtle;
                  } else {
                    color = c.$3 ?? Color.lerp(context.tones.subtle, context.colors.primary, 0.25 + 0.75 * c.$2!)!;
                  }
                  return Tooltip(
                    message: c == null ? '' : '${c.$1.day}/${c.$1.month}',
                    child: Container(
                      width: cell,
                      height: cell,
                      margin: const EdgeInsets.all(1.5),
                      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
                    ),
                  );
                }),
            ]),
        ]),
      ),
      if (legend != null) ...[const SizedBox(height: Space.sm), legend!],
    ]);
  }
}
