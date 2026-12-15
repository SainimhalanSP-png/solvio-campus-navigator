import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Solvio's loader: an open book whose pages keep turning. Use [size] about 64–80 for a screen,
/// 36–48 inside a card, and 18–24 inside a button (pass [color] to match the button's text).
class BookLoader extends StatefulWidget {
  const BookLoader({super.key, this.size = 72, this.label, this.color});

  final double size;
  final String? label;

  /// Cover colour. Defaults to the theme's primary colour.
  final Color? color;

  @override
  State<BookLoader> createState() => _BookLoaderState();
}

class _BookLoaderState extends State<BookLoader> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1700));

  @override
  void initState() {
    super.initState();
    _c.repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reduced motion: a still, open book instead of turning pages.
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still && _c.isAnimating) {
      _c.stop();
      _c.value = 0.3;
    } else if (!still && !_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cover = widget.color ?? scheme.primary;
    final small = widget.size < 32;
    final paper = small ? cover.withValues(alpha: 0.92) : (dark ? const Color(0xFFE8E3D6) : const Color(0xFFFFFCF5));
    final book = SizedBox(
      width: widget.size,
      height: widget.size * 0.8,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) => CustomPaint(painter: _BookPainter(t: _c.value, cover: cover, paper: paper, small: small)),
      ),
    );
    final label = widget.label;
    return Semantics(
      label: label ?? 'Loading',
      liveRegion: true,
      child: ExcludeSemantics(
        child: label == null
            ? book
            : Column(mainAxisSize: MainAxisSize.min, children: [
                book,
                const SizedBox(height: 14),
                Text(label, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
              ]),
      ),
    );
  }
}

class _BookPainter extends CustomPainter {
  _BookPainter({required this.t, required this.cover, required this.paper, required this.small});
  final double t;
  final Color cover, paper;
  final bool small;

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    final cx = w / 2;
    final pageW = w * 0.44;
    final top = h * 0.16, bottom = h * 0.84;
    final bow = h * 0.06; // pages curve up towards the outer edges

    // Soft shadow under the book.
    if (!small) {
      canvas.drawOval(
        Rect.fromCenter(center: Offset(cx, bottom + h * 0.1), width: w * 0.85, height: h * 0.08),
        Paint()
          ..color = Colors.black.withValues(alpha: 0.16)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
    }

    // Cover, just bigger than the open pages.
    final c = Path()
      ..moveTo(cx, bottom + h * 0.05)
      ..quadraticBezierTo(cx - pageW * 0.5, bottom + h * 0.01, cx - pageW - w * 0.04, bottom - bow + h * 0.05)
      ..lineTo(cx - pageW - w * 0.04, top - bow + h * 0.02)
      ..lineTo(cx + pageW + w * 0.04, top - bow + h * 0.02)
      ..lineTo(cx + pageW + w * 0.04, bottom - bow + h * 0.05)
      ..quadraticBezierTo(cx + pageW * 0.5, bottom + h * 0.01, cx, bottom + h * 0.05)
      ..close();
    canvas.drawPath(c, Paint()..color = cover);

    // The two resting pages.
    Path page(double dir, double extent, double lift) {
      final x = cx + dir * extent;
      return Path()
        ..moveTo(cx, top + h * 0.03)
        ..quadraticBezierTo(cx + dir * extent * 0.5, top - lift, x, top - bow * (extent / pageW) - lift)
        ..lineTo(x, bottom - bow * (extent / pageW) - lift)
        ..quadraticBezierTo(cx + dir * extent * 0.5, bottom - lift * 0.5, cx, bottom)
        ..close();
    }

    final paperPaint = Paint()..color = paper;
    canvas.drawPath(page(-1, pageW, 0), paperPaint);
    canvas.drawPath(page(1, pageW, 0), paperPaint);

    // Lines of text on the resting pages.
    if (!small) {
      final ink = Paint()
        ..color = cover.withValues(alpha: 0.28)
        ..strokeWidth = math.max(1.2, h * 0.03)
        ..strokeCap = StrokeCap.round;
      for (var i = 0; i < 4; i++) {
        final y = top + h * 0.14 + i * h * 0.13;
        for (final dir in [-1.0, 1.0]) {
          final len = pageW * (i == 3 ? 0.45 : 0.68);
          final x0 = cx + dir * pageW * 0.16;
          canvas.drawLine(Offset(x0, y - bow * 0.35), Offset(x0 + dir * len, y - bow * 0.8), ink);
        }
      }
    }

    // Two pages turning from right to left, half a cycle apart.
    for (final offset in [0.0, 0.5]) {
      final p = (t + offset) % 1.0;
      final turn = Curves.easeInOutCubic.transform(p);
      final angle = turn * math.pi;
      final extent = pageW * math.cos(angle);
      final lift = math.sin(angle) * h * 0.14;
      final dir = extent >= 0 ? 1.0 : -1.0;
      final shade = 1 - 0.22 * math.sin(angle);
      final turning = page(dir, extent.abs().clamp(0.5, pageW), lift);
      canvas.drawPath(turning, Paint()..color = Color.lerp(cover, paper, small ? 0.75 : shade)!);
      // Edge highlight on the turning page.
      canvas.drawPath(
        turning,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(0.8, h * 0.012)
          ..color = cover.withValues(alpha: small ? 0.5 : 0.22),
      );
    }

    // Spine.
    canvas.drawLine(
      Offset(cx, top + h * 0.03),
      Offset(cx, bottom),
      Paint()
        ..color = cover.withValues(alpha: 0.55)
        ..strokeWidth = math.max(1, h * 0.02),
    );
  }

  @override
  bool shouldRepaint(_BookPainter old) => old.t != t || old.cover != cover || old.paper != paper;
}

/// A full-area loader: the book and a short line, centred.
class PageLoader extends StatelessWidget {
  const PageLoader({super.key, this.label = 'Loading…', this.padding = const EdgeInsets.symmetric(vertical: 72)});
  final String label;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(
        padding: padding,
        child: Center(child: BookLoader(size: 76, label: label)),
      );
}
