import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RenderShiftedBox, BoxParentData;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../core/theme.dart';
import 'book_loader.dart';

export 'book_loader.dart';

// =============================================================================================
// Feedback helpers
// =============================================================================================

void haptic(WidgetRef ref, [Buzz type = Buzz.selection]) {
  if (!ref.read(settingsProvider).haptics) return;
  switch (type) {
    case Buzz.light:
      HapticFeedback.lightImpact();
    case Buzz.medium:
      HapticFeedback.mediumImpact();
    case Buzz.selection:
      HapticFeedback.selectionClick();
  }
}

enum Buzz { light, medium, selection }

/// A short message at the bottom. It always goes away on its own (4 s, or 7 s with a button such as Undo).
/// It can be swiped away or closed with ×, and it never stays over the screen's buttons.
///
/// Flutter 3.35+ keeps snack bars that have an action on screen until tapped (`persist` defaults to true when
/// there's an action), which left an "Undo" bar stuck over the navigation bar, so [persist] is set explicitly.
/// Opens a web link outside the app. A malformed link, or a phone with nothing to open it, gets a
/// short message instead of an error.
Future<void> openLink(BuildContext context, String url) async {
  final u = Uri.tryParse(url.trim());
  var ok = false;
  if (u != null && u.hasScheme) {
    try {
      ok = await launchUrl(u, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }
  if (!ok && context.mounted) toast(context, u == null || !u.hasScheme ? "That link doesn't look right." : "Couldn't open $url");
}

void toast(BuildContext context, String message, {String? actionLabel, VoidCallback? onAction}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final hasAction = actionLabel != null;
  messenger
    ..clearSnackBars()
    ..showSnackBar(SnackBar(
      content: Text(message),
      persist: false,
      duration: Duration(seconds: hasAction ? 7 : 4),
      showCloseIcon: hasAction,
      dismissDirection: DismissDirection.horizontal,
      action: hasAction
          ? SnackBarAction(
              label: actionLabel,
              onPressed: () {
                messenger.hideCurrentSnackBar();
                onAction?.call();
              },
            )
          : null,
    ));
}

/// Runs an action and shows its error as a snackbar instead of crashing the screen.
Future<bool> guard(BuildContext context, Future<void> Function() action, {String? success}) async {
  try {
    await action();
    if (success != null && context.mounted) toast(context, success);
    return true;
  } on ApiException catch (e) {
    if (context.mounted) toast(context, e.message);
  } catch (e) {
    if (context.mounted) toast(context, 'Something went wrong. Please try again.');
  }
  return false;
}

/// Shows Solvio's book loader over the whole screen with [label] while [work] runs, so slow,
/// final steps (signing out, deleting an account) never look frozen. Errors pass through.
Future<T> withBusy<T>(BuildContext context, String label, Future<T> Function() work) async {
  final nav = Navigator.of(context, rootNavigator: true);
  var open = true;
  showDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      child: Center(
        child: Material(
          color: ctx.colors.surface,
          borderRadius: BorderRadius.circular(Radii.lg),
          child: Padding(padding: const EdgeInsets.fromLTRB(40, 32, 40, 28), child: BookLoader(size: 64, label: label)),
        ),
      ),
    ),
  ).whenComplete(() => open = false);
  try {
    // A short minimum, so the loader reads as a step rather than a flicker.
    final results = await Future.wait([work(), Future<void>.delayed(const Duration(milliseconds: 700))]);
    return results.first as T;
  } finally {
    if (open && nav.mounted) nav.pop();
  }
}

Duration motion(BuildContext context, WidgetRef ref, [int ms = 280]) =>
    ref.read(settingsProvider).reduceMotion || MediaQuery.of(context).disableAnimations ? Duration.zero : Duration(milliseconds: ms);

// =============================================================================================
// Tone (semantic colour) used by badges, stat cards, timeline dots
// =============================================================================================

enum Tone { neutral, primary, success, warning, danger, info, accent }

extension ToneColor on Tone {
  Color of(BuildContext context) => switch (this) {
        Tone.neutral => context.tones.muted,
        Tone.primary => context.colors.primary,
        Tone.success => context.tones.success,
        Tone.warning => context.tones.warning,
        Tone.danger => context.tones.danger,
        Tone.info => context.tones.info,
        Tone.accent => context.isDark ? context.tones.accent : const Color(0xFF9A6410),
      };
}

// =============================================================================================
// Surfaces
// =============================================================================================

class AppCard extends ConsumerStatefulWidget {
  const AppCard({super.key, required this.child, this.onTap, this.padding = const EdgeInsets.all(Space.lg), this.color, this.border});

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final Color? border;

  @override
  ConsumerState<AppCard> createState() => _AppCardState();
}

class _AppCardState extends ConsumerState<AppCard> {
  bool _down = false;

  void _press(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Radii.lg),
      side: BorderSide(color: widget.border ?? context.colors.outlineVariant),
    );
    final card = Material(
      color: widget.color ?? context.colors.surface,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        onHighlightChanged: widget.onTap == null ? null : _press,
        child: Padding(padding: widget.padding, child: widget.child),
      ),
    );
    if (widget.onTap == null || motion(context, ref) == Duration.zero) return card;
    // Tappable cards sink slightly under the finger.
    return AnimatedScale(scale: _down ? 0.98 : 1, duration: const Duration(milliseconds: 110), curve: Curves.easeOut, child: card);
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.subtitle, this.actionLabel, this.onAction, this.padding});

  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding ?? const EdgeInsets.fromLTRB(Space.xs, Space.xl, Space.xs, Space.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(header: true, child: Text(title, style: context.text.titleMedium)),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(subtitle!, style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
                  ),
              ],
            ),
          ),
          if (actionLabel != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              child: Text(actionLabel!),
            ),
        ],
      ),
    );
  }
}

class StatCard extends StatelessWidget {
  const StatCard({super.key, required this.label, required this.value, this.caption, this.icon, this.tone = Tone.primary, this.onTap});

  final String label;
  final String value;
  final String? caption;
  final IconData? icon;
  final Tone tone;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = tone.of(context);
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(Space.md + 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [
            if (icon != null) ...[Icon(icon, size: IconSizes.sm, color: c), const SizedBox(width: Space.xs + 2)],
            Expanded(
              child: Text(label,
                  style: context.text.labelMedium?.copyWith(color: context.colors.onSurfaceVariant), overflow: TextOverflow.ellipsis),
            ),
          ]),
          const SizedBox(height: Space.sm),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: context.text.headlineSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
          ),
          if (caption != null) ...[
            const SizedBox(height: 2),
            Text(caption!, style: context.text.bodySmall?.copyWith(color: c), maxLines: 2, overflow: TextOverflow.ellipsis),
          ],
        ],
      ),
    );
  }
}

/// Shape cues so status never depends on colour alone.
const _toneIcon = <Tone, IconData>{
  Tone.success: Icons.check_circle_outline,
  Tone.warning: Icons.warning_amber_rounded,
  Tone.danger: Icons.error_outline,
  Tone.info: Icons.info_outline,
};

class StatusBadge extends StatelessWidget {
  const StatusBadge(this.text, {super.key, this.tone = Tone.neutral, this.icon, this.dense = false});

  final String text;
  final Tone tone;
  final IconData? icon;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final c = tone.of(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 6 : 8, vertical: dense ? 1 : 3),
      decoration: BoxDecoration(
        color: c.withValues(alpha: context.isDark ? 0.18 : 0.1),
        borderRadius: BorderRadius.circular(Radii.pill),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if ((icon ?? _toneIcon[tone]) != null) ...[Icon(icon ?? _toneIcon[tone], size: 12, color: c), const SizedBox(width: 4)],
        Text(text, style: context.text.labelSmall?.copyWith(color: c, letterSpacing: 0.2)),
      ]),
    );
  }
}

// =============================================================================================
// States: empty / error / loading
// =============================================================================================

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.message, this.actionLabel, this.onAction, this.compact = false});

  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: EdgeInsets.all(compact ? Space.lg : Space.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: compact ? 48 : 64,
              height: compact ? 48 : 64,
              decoration: BoxDecoration(color: context.tones.subtle, shape: BoxShape.circle),
              child: Icon(icon, size: compact ? 22 : 28, color: context.colors.onSurfaceVariant),
            ),
            const SizedBox(height: Space.md),
            Text(title, style: context.text.titleMedium, textAlign: TextAlign.center),
            if (message != null) ...[
              const SizedBox(height: Space.xs),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Text(message!,
                    style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant), textAlign: TextAlign.center),
              ),
            ],
            if (actionLabel != null) ...[
              const SizedBox(height: Space.lg),
              OutlinedButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

class ErrorState extends StatelessWidget {
  const ErrorState({super.key, required this.error, this.onRetry, this.compact = false});

  final Object error;
  final VoidCallback? onRetry;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final offline = error is ApiException && (error as ApiException).offline;
    return EmptyState(
      compact: compact,
      icon: offline ? Icons.cloud_off_outlined : Icons.error_outline,
      title: offline ? "You're offline" : "That didn't load",
      message: offline
          ? "${(error as ApiException).message} Anything you've already opened stays on screen; this part needs a connection."
          : error is ApiException
              ? (error as ApiException).message
              : 'Something unexpected happened.',
      actionLabel: onRetry == null ? null : 'Try again',
      onAction: onRetry,
    );
  }
}

/// Gentle shimmering placeholder block.
class Skeleton extends StatefulWidget {
  const Skeleton({super.key, this.height = 16, this.width, this.radius = Radii.sm});

  final double height;
  final double? width;
  final double radius;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = context.tones.subtle;
    final hi = Color.lerp(base, context.colors.surface, 0.6)!;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, _) => Container(
        height: widget.height,
        width: widget.width,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.radius),
          gradient: LinearGradient(
            begin: Alignment(-1.5 + 3 * _c.value, 0),
            end: Alignment(-0.5 + 3 * _c.value, 0),
            colors: [base, hi, base],
          ),
        ),
      ),
    );
  }
}

class LoadingSkeleton extends StatelessWidget {
  const LoadingSkeleton({super.key, this.cards = 3, this.padding = Space.page});

  final int cards;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    // Turning-pages book; a plain column (it often sits inside a page that already scrolls). Bigger
    // `cards` values only ask for more room, as the old placeholder cards did.
    return Padding(
      padding: padding,
      child: PageLoader(padding: EdgeInsets.symmetric(vertical: cards >= 3 ? 72 : 40)),
    );
  }
}

/// Renders an [AsyncValue] with consistent loading / error states.
class AsyncView<T> extends StatelessWidget {
  const AsyncView(this.value, {super.key, required this.builder, this.onRetry, this.loading, this.compact = false});

  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final VoidCallback? onRetry;
  final Widget? loading;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return value.when(
      skipLoadingOnRefresh: true,
      skipLoadingOnReload: true,
      data: builder,
      loading: () => loading ?? (compact ? const Padding(padding: EdgeInsets.all(Space.lg), child: Center(child: BookLoader(size: 44))) : const LoadingSkeleton()),
      error: (e, _) => ErrorState(error: e, onRetry: onRetry, compact: compact),
    );
  }
}

// =============================================================================================
// Inputs & buttons
// =============================================================================================

class SearchField extends StatelessWidget {
  const SearchField({super.key, this.controller, this.hint = 'Search', this.onChanged, this.onTap, this.readOnly = false, this.autofocus = false, this.onSubmitted, this.trailing});

  final TextEditingController? controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onTap;
  final bool readOnly;
  final bool autofocus;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      readOnly: readOnly,
      autofocus: autofocus,
      onTap: onTap,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: hint,
        prefixIcon: const Icon(Icons.search),
        suffixIcon: trailing,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.pill), borderSide: BorderSide(color: context.colors.outline)),
        enabledBorder:
            OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.pill), borderSide: BorderSide(color: context.colors.outlineVariant)),
        focusedBorder:
            OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.pill), borderSide: BorderSide(color: context.colors.primary, width: 1.6)),
      ),
    );
  }
}

/// Filled button that shows a spinner while its async action runs and can't be double-tapped.
class PrimaryButton extends StatefulWidget {
  const PrimaryButton({super.key, required this.label, required this.onPressed, this.icon, this.expand = true, this.tonal = false});

  final String label;
  final Future<void> Function()? onPressed;
  final IconData? icon;
  final bool expand;
  final bool tonal;

  @override
  State<PrimaryButton> createState() => _PrimaryButtonState();
}

class _PrimaryButtonState extends State<PrimaryButton> {
  bool _busy = false;

  Future<void> _run() async {
    if (_busy || widget.onPressed == null) return;
    HapticFeedback.lightImpact();
    setState(() => _busy = true);
    try {
      await widget.onPressed!();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final child = AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      child: _busy
          ? BookLoader(key: const ValueKey('busy'), size: 26, color: widget.tonal ? null : context.colors.onPrimary)
          : Row(key: const ValueKey('label'), mainAxisSize: MainAxisSize.min, children: [
              if (widget.icon != null) ...[Icon(widget.icon, size: IconSizes.md), const SizedBox(width: Space.sm)],
              Flexible(child: Text(widget.label, overflow: TextOverflow.ellipsis)),
            ]),
    );
    final onPressed = widget.onPressed == null ? null : _run;
    final button = widget.tonal ? FilledButton.tonal(onPressed: onPressed, child: child) : FilledButton(onPressed: onPressed, child: child);
    return widget.expand ? SizedBox(width: double.infinity, child: button) : button;
  }
}

// =============================================================================================
// Timeline, rings, avatars
// =============================================================================================

class TimelineTile extends StatelessWidget {
  const TimelineTile({
    super.key,
    required this.time,
    required this.title,
    this.endTime,
    this.subtitle,
    this.trailing,
    this.tone = Tone.primary,
    this.isFirst = false,
    this.isLast = false,
    this.dimmed = false,
    this.highlighted = false,
    this.onTap,
  });

  final String time;
  final String? endTime;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Tone tone;
  final bool isFirst, isLast, dimmed, highlighted;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = tone.of(context);
    final line = context.colors.outlineVariant;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Radii.md),
      child: Opacity(
        opacity: dimmed ? 0.55 : 1,
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
              // Wide enough for "10:15 AM"; a very large text size shrinks the time rather than wrapping it.
              width: 68,
              child: Padding(
                padding: const EdgeInsets.only(top: Space.md),
                child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(time, maxLines: 1, style: context.text.labelLarge?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]))),
                  if (endTime != null)
                    FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(endTime!, maxLines: 1, style: context.text.labelSmall?.copyWith(color: context.colors.onSurfaceVariant))),
                ]),
              ),
            ),
            SizedBox(
              width: 28,
              child: Column(children: [
                Container(width: 2, height: Space.md + 4, color: isFirst ? Colors.transparent : line),
                Container(
                  width: highlighted ? 14 : 10,
                  height: highlighted ? 14 : 10,
                  decoration: BoxDecoration(
                    color: highlighted ? c : context.colors.surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: c, width: 2.5),
                  ),
                ),
                Expanded(child: Container(width: 2, color: isLast ? Colors.transparent : line)),
              ]),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(Space.xs, Space.sm, 0, Space.md),
                child: Container(
                  padding: const EdgeInsets.all(Space.md),
                  decoration: BoxDecoration(
                    color: highlighted ? c.withValues(alpha: context.isDark ? 0.14 : 0.07) : context.colors.surface,
                    borderRadius: BorderRadius.circular(Radii.md),
                    border: Border.all(color: highlighted ? c.withValues(alpha: 0.4) : context.colors.outlineVariant),
                  ),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(title, style: context.text.titleSmall),
                        if (subtitle != null) ...[
                          const SizedBox(height: 2),
                          Text(subtitle!, style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
                        ],
                      ]),
                    ),
                    ?trailing,
                  ]),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Animated circular progress with a centre label.
class ProgressRing extends StatelessWidget {
  const ProgressRing({super.key, required this.value, this.size = 72, this.stroke = 8, this.color, this.center, this.track});

  final double value; // 0..1
  final double size;
  final double stroke;
  final Color? color;
  final Color? track;
  final Widget? center;

  @override
  Widget build(BuildContext context) {
    final c = color ?? context.colors.primary;
    return Semantics(
      value: center == null ? '${(value.clamp(0.0, 1.0) * 100).round()}%' : null,
      child: SizedBox(
      width: size,
      height: size,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: value.clamp(0, 1)),
        duration: MediaQuery.of(context).disableAnimations ? Duration.zero : const Duration(milliseconds: 900),
        curve: Curves.easeOutCubic,
        builder: (_, v, _) => CustomPaint(
          painter: _RingPainter(v, c, track ?? context.tones.subtle, stroke),
          child: Center(child: center),
        ),
      ),
    ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.value, this.color, this.track, this.stroke);
  final double value;
  final Color color, track;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = rect.deflate(stroke / 2);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, 0, math.pi * 2, false, p..color = track);
    if (value > 0) canvas.drawArc(r, -math.pi / 2, math.pi * 2 * value, false, p..color = color);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.value != value || old.color != color || old.track != track;
}

/// A person's own photo when they've uploaded one; otherwise the first two letters of their name on
/// their colour. Clubs, groups and institutions ([person] false) always show letters.
class Avatar extends ConsumerWidget {
  const Avatar({super.key, required this.name, this.color, this.size = 40, this.anonymous = false, this.seed, this.person = true, this.photoVersion = 0});

  final String name;
  final Color? color;
  final double size;
  final bool anonymous;

  /// The person's user id: needed to show their photo.
  final String? seed;

  /// False for clubs, groups and institutions: always letters.
  final bool person;

  /// From the server's person data; 0 means no photo.
  final int photoVersion;

  String get initials {
    final cleaned = name.replaceAll(RegExp(r'^(Dr\.|Prof\.|Ms\.|Mr\.|Mrs\.)\s+'), '').trim();
    final letters = cleaned.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
    if (letters.isEmpty) return '?';
    final first = String.fromCharCodes(letters.runes.take(2));
    return first.length == 1 ? first.toUpperCase() : first[0].toUpperCase() + first.substring(1).toLowerCase();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bg = anonymous ? context.tones.subtle : (color ?? context.colors.primary);
    final letters = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: anonymous
          ? Icon(Icons.visibility_off_outlined, size: size * 0.45, color: context.colors.onSurfaceVariant)
          : Text(initials, maxLines: 1, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: size * 0.38, height: 1)),
    );
    final showPhoto = person && !anonymous && photoVersion > 0 && seed != null && seed!.isNotEmpty;
    if (!showPhoto) return Semantics(label: anonymous ? 'Anonymous' : name, child: ExcludeSemantics(child: letters));
    final api = ref.watch(apiProvider);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Semantics(
      label: name,
      image: true,
      child: ClipOval(
        child: Image.network(
          api.uri('/auth/people/$seed/photo', {'v': photoVersion}).toString(),
          headers: {if (api.token != null) 'Authorization': 'Bearer ${api.token}'},
          width: size,
          height: size,
          cacheWidth: (size * dpr).round(),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          loadingBuilder: (_, child, progress) => progress == null ? child : letters,
          errorBuilder: (_, _, _) => letters,
        ),
      ),
    );
  }
}

/// Horizontal progress bar with an optional target marker (e.g. attendance 75%).
class MeterBar extends StatelessWidget {
  const MeterBar({super.key, required this.value, this.target, this.color, this.height = 8});

  final double value; // 0..1
  final double? target; // 0..1
  final Color? color;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      value: '${(value.clamp(0.0, 1.0) * 100).round()}%${target == null ? '' : ', target ${(target!.clamp(0.0, 1.0) * 100).round()}%'}',
      child: LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      return SizedBox(
        height: height + 6,
        child: Stack(alignment: Alignment.centerLeft, children: [
          Container(height: height, decoration: BoxDecoration(color: context.tones.subtle, borderRadius: BorderRadius.circular(height))),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: value.clamp(0, 1)),
            duration: const Duration(milliseconds: 700),
            curve: Curves.easeOutCubic,
            builder: (_, v, _) => Container(
              width: w * v,
              height: height,
              decoration: BoxDecoration(color: color ?? context.colors.primary, borderRadius: BorderRadius.circular(height)),
            ),
          ),
          if (target != null)
            Positioned(
              left: (w * target!.clamp(0, 1)) - 1,
              child: Container(width: 2, height: height + 6, color: context.colors.onSurface.withValues(alpha: 0.55)),
            ),
        ]),
      );
    }),
    );
  }
}

/// Small rounded icon tile used in quick actions and list leading slots.
class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key, this.color, this.size = 40});

  final IconData icon;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = color ?? context.colors.primary;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: c.withValues(alpha: context.isDark ? 0.2 : 0.1), borderRadius: BorderRadius.circular(Radii.md - 2)),
      child: Icon(icon, color: c, size: size * 0.5),
    );
  }
}

/// Every pop-up panel from the bottom of the screen goes through here, so they all behave the same:
/// - an × button (and the drag handle) at the top that stays in place while the content scrolls;
/// - never taller than 85% of the screen, so part of the app stays visible and tapping it closes the panel;
/// - swipe down to close; the content scrolls inside when it's long.
/// [scroll] false is for content that lays out its own scrolling list (it gets a bounded height).
Future<T?> showAppSheet<T>(BuildContext context, {required Widget Function(BuildContext) builder, bool scroll = true}) {
  final screen = MediaQuery.sizeOf(context).height;
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    isDismissible: true,
    enableDrag: true,
    constraints: BoxConstraints(maxWidth: 640, maxHeight: screen * 0.85),
    builder: (ctx) => Padding(
      // Lift the sheet above the keyboard, and keep its last button (often Delete) clear of the
      // phone's gesture bar: Android 15 draws apps edge to edge, under the navigation bar.
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SheetHeader(),
        Flexible(
          child: scroll
              ? SingleChildScrollView(padding: EdgeInsets.fromLTRB(20, 0, 20, 24 + MediaQuery.of(ctx).viewPadding.bottom), child: builder(ctx))
              : SafeArea(top: false, child: builder(ctx)),
        ),
      ]),
    ),
  );
}

/// The top of a bottom panel: a drag handle in the middle and a close (×) button on the right.
class SheetHeader extends StatelessWidget {
  const SheetHeader({super.key});

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 52,
        child: Stack(alignment: Alignment.center, children: [
          ExcludeSemantics(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: context.colors.onSurfaceVariant.withValues(alpha: 0.4), borderRadius: BorderRadius.circular(2)),
            ),
          ),
          Positioned(
            right: 8,
            top: 4,
            child: IconButton(
              tooltip: 'Close',
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ),
        ]),
      );
}

Future<bool> confirm(BuildContext context, {required String title, String? message, String action = 'Confirm', bool destructive = false}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: message == null ? null : Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          style: destructive ? FilledButton.styleFrom(backgroundColor: ctx.tones.danger) : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// Constrains content width on tablets/desktop so lines stay readable.
class Readable extends StatelessWidget {
  const Readable({super.key, required this.child, this.maxWidth = 860});

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        // Only as tall as its child, so it also works in bars and other unbounded slots.
        heightFactor: 1,
        child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: child),
      );
}

/// Side padding for list rows inside cards and sheets, paired with [Bleed].
const tileInset = EdgeInsets.symmetric(horizontal: 8);

/// Lets a list row's hover and press highlight reach [by] pixels past its slot on each side, so the
/// highlight is a soft rounded band around the text instead of a box hugging its first letter.
/// The row's text stays exactly where it was: use it with `contentPadding: tileInset`.
class Bleed extends SingleChildRenderObjectWidget {
  const Bleed({super.key, required Widget super.child, this.by = 8});
  final double by;

  @override
  RenderObject createRenderObject(BuildContext context) => RenderBleed(by);

  @override
  void updateRenderObject(BuildContext context, RenderBleed renderObject) => renderObject.by = by;
}

class RenderBleed extends RenderShiftedBox {
  RenderBleed(this._by) : super(null);
  double _by;
  set by(double v) {
    if (v == _by) return;
    _by = v;
    markNeedsLayout();
  }

  BoxConstraints _inner(BoxConstraints c) =>
      c.hasBoundedWidth ? BoxConstraints(minWidth: c.maxWidth + 2 * _by, maxWidth: c.maxWidth + 2 * _by, minHeight: c.minHeight, maxHeight: c.maxHeight) : c;

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final child = this.child;
    if (child == null) return constraints.smallest;
    final s = child.getDryLayout(_inner(constraints));
    return constraints.constrain(Size(constraints.hasBoundedWidth ? constraints.maxWidth : s.width, s.height));
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(_inner(constraints), parentUsesSize: true);
    final bounded = constraints.hasBoundedWidth;
    size = constraints.constrain(Size(bounded ? constraints.maxWidth : child.size.width, child.size.height));
    (child.parentData! as BoxParentData).offset = Offset(bounded ? -_by : 0, 0);
  }

  @override
  double computeMinIntrinsicWidth(double height) => (super.computeMinIntrinsicWidth(height) - 2 * _by).clamp(0, double.infinity);
  @override
  double computeMaxIntrinsicWidth(double height) => (super.computeMaxIntrinsicWidth(height) - 2 * _by).clamp(0, double.infinity);
}
