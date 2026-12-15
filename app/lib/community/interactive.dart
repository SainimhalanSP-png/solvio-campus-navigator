import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/session.dart';
import '../core/theme.dart';
import '../ui/components.dart';

/// Small, tactile touches for the community screens. Every one of them respects "Reduce motion".
bool _still(BuildContext context, WidgetRef ref) => ref.read(settingsProvider).reduceMotion || MediaQuery.of(context).disableAnimations;

/// A card that sinks slightly under your finger, like a physical button.
class Pressable extends ConsumerStatefulWidget {
  const Pressable({super.key, required this.child, this.onTap, this.onDoubleTap, this.onLongPress});
  final Widget child;
  final VoidCallback? onTap, onDoubleTap, onLongPress;

  @override
  ConsumerState<Pressable> createState() => _PressableState();
}

class _PressableState extends ConsumerState<Pressable> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final still = _still(context, ref);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _set(true),
      onTapUp: (_) => _set(false),
      onTapCancel: () => _set(false),
      onTap: widget.onTap,
      onDoubleTap: widget.onDoubleTap,
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              haptic(ref, Buzz.medium);
              widget.onLongPress!();
            },
      child: AnimatedScale(
        scale: _down && !still ? 0.975 : 1,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// Fades and slides list items in, one after another, the first time they appear.
class StaggeredIn extends ConsumerStatefulWidget {
  const StaggeredIn({super.key, required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  ConsumerState<StaggeredIn> createState() => _StaggeredInState();
}

class _StaggeredInState extends ConsumerState<StaggeredIn> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  late final Animation<double> _a = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.status == AnimationStatus.dismissed) {
      if (_still(context, ref)) {
        _c.value = 1;
      } else {
        Future.delayed(Duration(milliseconds: 45 * math.min(widget.index, 8)), () {
          if (mounted) _c.forward();
        });
      }
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _a,
        child: widget.child,
        builder: (_, child) => Opacity(
          opacity: _a.value,
          child: Transform.translate(offset: Offset(0, (1 - _a.value) * 18), child: child),
        ),
      );
}

/// A number that rolls up or down when it changes.
class RollingCount extends StatelessWidget {
  const RollingCount(this.value, {super.key, this.style});
  final int value;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        transitionBuilder: (child, a) {
          final up = child.key == ValueKey(value);
          return ClipRect(
            child: SlideTransition(
              position: Tween(begin: Offset(0, up ? 0.6 : -0.6), end: Offset.zero).animate(a),
              child: FadeTransition(opacity: a, child: child),
            ),
          );
        },
        child: Text('$value', key: ValueKey(value), style: style),
      );
}

/// A like button that answers instantly (the server catches up in the background), pops, sends out a
/// little burst and buzzes. If the server refuses, it quietly goes back.
class LikeButton extends ConsumerStatefulWidget {
  const LikeButton({super.key, required this.liked, required this.count, required this.onToggle, this.controller});
  final bool liked;
  final int count;
  final Future<bool> Function() onToggle;

  /// Lets a double-tap elsewhere (on the post) trigger the same like.
  final LikeController? controller;

  @override
  ConsumerState<LikeButton> createState() => _LikeButtonState();
}

class LikeController {
  _LikeButtonState? _state;
  void likeIfNot() => _state?._toggle(onlyLike: true);
}

class _LikeButtonState extends ConsumerState<LikeButton> with SingleTickerProviderStateMixin {
  late bool _liked = widget.liked;
  late int _count = widget.count;
  bool _busy = false;
  late final AnimationController _burst = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));

  @override
  void initState() {
    super.initState();
    widget.controller?._state = this;
  }

  @override
  void didUpdateWidget(LikeButton old) {
    super.didUpdateWidget(old);
    widget.controller?._state = this;
    if (!_busy) {
      _liked = widget.liked;
      _count = widget.count;
    }
  }

  @override
  void dispose() {
    if (widget.controller?._state == this) widget.controller?._state = null;
    _burst.dispose();
    super.dispose();
  }

  Future<void> _toggle({bool onlyLike = false}) async {
    if (_busy || (onlyLike && _liked)) return;
    final was = _liked;
    setState(() {
      _busy = true;
      _liked = !was;
      _count += was ? -1 : 1;
    });
    haptic(ref, was ? Buzz.selection : Buzz.light);
    if (!was && !_still(context, ref)) _burst.forward(from: 0);
    final ok = await widget.onToggle();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!ok) {
        _liked = was;
        _count += was ? 1 : -1;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final red = context.tones.danger;
    return Semantics(
      button: true,
      toggled: _liked,
      label: _liked ? 'Liked, $_count likes' : 'Like, $_count likes',
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.pill),
        onTap: _toggle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox.square(
              dimension: 22,
              child: AnimatedBuilder(
                animation: _burst,
                builder: (context, _) {
                  final t = _burst.value;
                  final pop = t == 0 ? 1.0 : 1 + 0.35 * math.sin(t * math.pi);
                  return CustomPaint(
                    painter: _BurstPainter(t, red),
                    child: Transform.scale(
                      scale: pop,
                      child: Icon(_liked ? Icons.favorite : Icons.favorite_border, size: 20, color: _liked ? red : context.colors.onSurfaceVariant),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: 6),
            RollingCount(_count, style: context.text.labelLarge?.copyWith(color: _liked ? red : context.colors.onSurfaceVariant)),
          ]),
        ),
      ),
    );
  }
}

class _BurstPainter extends CustomPainter {
  _BurstPainter(this.t, this.color);
  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (t == 0 || t == 1) return;
    final c = size.center(Offset.zero);
    final p = Paint()..color = color.withValues(alpha: (1 - t).clamp(0, 1));
    for (var i = 0; i < 8; i++) {
      final a = i * math.pi / 4;
      final r = 8 + 14 * Curves.easeOut.transform(t);
      canvas.drawCircle(c + Offset(math.cos(a), math.sin(a)) * r, 2.2 * (1 - t) + 0.5, p);
    }
    canvas.drawCircle(c, 6 + 12 * t, Paint()
      ..color = color.withValues(alpha: 0.25 * (1 - t))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(_BurstPainter old) => old.t != t;
}

/// The big heart that pops over a post when you double-tap it.
class HeartPop extends StatefulWidget {
  const HeartPop({super.key, required this.trigger});

  /// Increase to play the animation again.
  final int trigger;

  @override
  State<HeartPop> createState() => _HeartPopState();
}

class _HeartPopState extends State<HeartPop> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));

  @override
  void didUpdateWidget(HeartPop old) {
    super.didUpdateWidget(old);
    if (widget.trigger != old.trigger) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = _c.value;
            if (t == 0 || t == 1) return const SizedBox.shrink();
            final scale = t < 0.3 ? Curves.easeOutBack.transform(t / 0.3) : 1.0;
            final fade = t < 0.65 ? 1.0 : 1 - (t - 0.65) / 0.35;
            return Center(
              child: Opacity(
                opacity: fade.clamp(0, 1),
                child: Transform.scale(
                  scale: 0.4 + scale * 0.8,
                  child: Icon(Icons.favorite, size: 88, color: Colors.white, shadows: [Shadow(color: context.tones.danger, blurRadius: 24)]),
                ),
              ),
            );
          },
        ),
      );
}

/// Animated "joined / going" toggle used by events and clubs.
class ToggleChipButton extends ConsumerWidget {
  const ToggleChipButton({super.key, required this.on, required this.onLabel, required this.offLabel, required this.onPressed, this.onIcon = Icons.check, this.offIcon = Icons.add});
  final bool on;
  final String onLabel, offLabel;
  final IconData onIcon, offIcon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = motion(context, ref, 220);
    return AnimatedContainer(
      duration: d,
      curve: Curves.easeOut,
      decoration: BoxDecoration(
        color: on ? context.colors.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(Radii.pill),
        border: Border.all(color: on ? Colors.transparent : context.colors.outline),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.pill),
        onTap: () {
          haptic(ref, on ? Buzz.selection : Buzz.light);
          onPressed();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            AnimatedSwitcher(
              duration: d,
              transitionBuilder: (c, a) => ScaleTransition(scale: a, child: RotationTransition(turns: Tween(begin: 0.6, end: 1.0).animate(a), child: c)),
              child: Icon(on ? onIcon : offIcon, key: ValueKey(on), size: 18, color: on ? context.colors.onPrimaryContainer : context.colors.primary),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: AnimatedSwitcher(
                duration: d,
                child: Text(on ? onLabel : offLabel, key: ValueKey('$on$onLabel$offLabel'), maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: context.text.labelLarge?.copyWith(color: on ? context.colors.onPrimaryContainer : context.colors.primary)),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
