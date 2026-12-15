import 'package:material_ui/material_ui.dart';

/// Design tokens. One place for colour, spacing, radii and type so every screen feels like the same app.
///
/// The palette is deliberately not default Material blue: a deep "ink teal" for structure, a warm amber for
/// the one thing that matters on a screen, and paper-toned neutrals so long reading (notes, feed) is calm.
class Palette {
  static const ink = Color(0xFF1F4E5F);
  static const inkDark = Color(0xFF143642);
  static const amber = Color(0xFFE8A33D);
  static const paper = Color(0xFFF6F4EF);
  // The personal space.
  static const navy = Color(0xFF1C2D4F);
  static const forest = Color(0xFF1F4D3E);
  static const paperDark = Color(0xFF0F1417);

  // Semantic colours (light / dark pairs chosen for ≥4.5:1 text contrast on their surfaces).
  static const success = Color(0xFF2E7D5B);
  static const successDark = Color(0xFF6CC79C);
  static const warning = Color(0xFFB86E0B);
  static const warningDark = Color(0xFFF0B75A);
  static const danger = Color(0xFFB3412F);
  static const dangerDark = Color(0xFFF08A78);
  static const info = Color(0xFF2F6690);
  static const infoDark = Color(0xFF8CC2EA);
}

/// Spacing scale (4-pt grid).
class Space {
  static const xxs = 2.0;
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
  static const page = EdgeInsets.fromLTRB(16, 8, 16, 24);
}

class Radii {
  static const sm = 8.0;
  static const md = 14.0;
  static const lg = 20.0;
  static const pill = 999.0;
}

class IconSizes {
  static const sm = 16.0;
  static const md = 20.0;
  static const lg = 24.0;
  static const xl = 32.0;
}

/// Semantic colours resolved for the current brightness: `context.tones.success` etc.
@immutable
class Tones extends ThemeExtension<Tones> {
  final Color success, warning, danger, info, accent, muted, subtle, mapGround, mapBuilding, mapPath;

  const Tones({
    required this.success,
    required this.warning,
    required this.danger,
    required this.info,
    required this.accent,
    required this.muted,
    required this.subtle,
    required this.mapGround,
    required this.mapBuilding,
    required this.mapPath,
  });

  static const light = Tones(
    success: Palette.success,
    warning: Palette.warning,
    danger: Palette.danger,
    info: Palette.info,
    accent: Palette.amber,
    muted: Color(0xFF5E6A70),
    subtle: Color(0xFFE7E3DA),
    mapGround: Color(0xFFEDEAE2),
    mapBuilding: Color(0xFFFFFFFF),
    mapPath: Color(0xFFD9D3C5),
  );

  static const dark = Tones(
    success: Palette.successDark,
    warning: Palette.warningDark,
    danger: Palette.dangerDark,
    info: Palette.infoDark,
    accent: Palette.warningDark,
    muted: Color(0xFF9AA7AD),
    subtle: Color(0xFF243037),
    mapGround: Color(0xFF141B1F),
    mapBuilding: Color(0xFF1E282E),
    mapPath: Color(0xFF2C3A41),
  );

  @override
  Tones copyWith() => this;

  @override
  Tones lerp(ThemeExtension<Tones>? other, double t) {
    if (other is! Tones) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return Tones(
      success: l(success, other.success),
      warning: l(warning, other.warning),
      danger: l(danger, other.danger),
      info: l(info, other.info),
      accent: l(accent, other.accent),
      muted: l(muted, other.muted),
      subtle: l(subtle, other.subtle),
      mapGround: l(mapGround, other.mapGround),
      mapBuilding: l(mapBuilding, other.mapBuilding),
      mapPath: l(mapPath, other.mapPath),
    );
  }
}

extension ThemeX on BuildContext {
  ThemeData get theme => Theme.of(this);
  ColorScheme get colors => Theme.of(this).colorScheme;
  TextTheme get text => Theme.of(this).textTheme;
  Tones get tones => Theme.of(this).extension<Tones>() ?? Tones.light;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
}

/// [personal] gives the personal space its own identity: deep navy and teal instead of the campus ink and amber.
ThemeData buildTheme(Brightness brightness, {double textScale = 1.0, bool highContrast = false, bool largeTargets = false, bool personal = false}) {
  final dark = brightness == Brightness.dark;
  final scheme0 = ColorScheme.fromSeed(
    seedColor: personal ? Palette.navy : Palette.ink,
    brightness: brightness,
    primary: personal ? (dark ? const Color(0xFFA9BDF0) : Palette.navy) : (dark ? const Color(0xFF8CC3D0) : Palette.ink),
    onPrimary: personal ? (dark ? const Color(0xFF111C38) : Colors.white) : (dark ? const Color(0xFF0B2630) : Colors.white),
    secondary: personal ? (dark ? const Color(0xFF7FD3B5) : Palette.forest) : (dark ? Palette.warningDark : Palette.amber),
    onSecondary: personal ? (dark ? const Color(0xFF06291D) : Colors.white) : const Color(0xFF2B1B00),
    surface: dark ? const Color(0xFF161E22) : Colors.white,
    onSurface: dark ? const Color(0xFFE6EBED) : const Color(0xFF1B2124),
    error: dark ? Palette.dangerDark : Palette.danger,
  ).copyWith(
    surfaceContainerLowest: dark ? Palette.paperDark : (personal ? const Color(0xFFF4F5F9) : Palette.paper),
    surfaceContainerLow: dark ? const Color(0xFF151C20) : const Color(0xFFFBFAF7),
    surfaceContainer: dark ? const Color(0xFF1B2429) : const Color(0xFFF1EEE7),
    surfaceContainerHigh: dark ? const Color(0xFF212C32) : const Color(0xFFEAE6DD),
    outline: dark ? const Color(0xFF3A4A52) : const Color(0xFFD5D0C4),
    outlineVariant: dark ? const Color(0xFF2A363C) : const Color(0xFFE6E1D7),
    onSurfaceVariant: highContrast ? (dark ? Colors.white : Colors.black) : (dark ? const Color(0xFFA9B5BA) : const Color(0xFF55616A)),
  );
  // High contrast: dark-on-light (or light-on-dark) outlines everywhere, so edges don't depend on subtle greys.
  final scheme = highContrast
      ? scheme0.copyWith(
          outline: dark ? Colors.white : Colors.black,
          outlineVariant: dark ? const Color(0xFFB8C4C9) : const Color(0xFF3B4449),
          surfaceContainerLowest: dark ? Colors.black : Colors.white,
          primary: dark ? const Color(0xFFB9E3EE) : (personal ? const Color(0xFF0E1A33) : const Color(0xFF0B2630)),
        )
      : scheme0;
  // Larger touch targets: every tappable control at least 56 dp.
  final minTarget = largeTargets ? 56.0 : 48.0;

  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: brightness,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    visualDensity: largeTargets ? const VisualDensity(horizontal: 1, vertical: 1) : VisualDensity.standard,
  );
  // One family (the platform's system UI font); hierarchy comes from weight and size, not from mixing fonts.
  final t = base.textTheme;
  final text = t.copyWith(
    displaySmall: t.displaySmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.8, height: 1.1),
    headlineMedium: t.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.6, height: 1.15),
    headlineSmall: t.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.4, height: 1.2),
    titleLarge: t.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3),
    titleMedium: t.titleMedium?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.1),
    titleSmall: t.titleSmall?.copyWith(fontWeight: FontWeight.w600),
    bodyLarge: t.bodyLarge?.copyWith(height: 1.45),
    bodyMedium: t.bodyMedium?.copyWith(height: 1.45),
    labelLarge: t.labelLarge?.copyWith(fontWeight: FontWeight.w600, letterSpacing: 0.1),
    labelSmall: t.labelSmall?.copyWith(fontWeight: FontWeight.w600, letterSpacing: 0.4),
  ).apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface);

  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md));
  // Hover and press: a soft tint of the brand colour instead of a grey block, and no halo around
  // switches, checkboxes and radio buttons (their row already shows the hover).
  final hover = scheme.primary.withValues(alpha: dark ? 0.08 : 0.06);
  final press = scheme.primary.withValues(alpha: dark ? 0.12 : 0.10);
  final controlOverlay = WidgetStateProperty.resolveWith<Color?>((s) {
    if (s.contains(WidgetState.pressed)) return press;
    if (s.contains(WidgetState.focused)) return press;
    return Colors.transparent;
  });
  return base.copyWith(
    hoverColor: hover,
    highlightColor: Colors.transparent,
    splashColor: press,
    focusColor: press,
    switchTheme: SwitchThemeData(overlayColor: controlOverlay),
    radioTheme: RadioThemeData(overlayColor: controlOverlay),
    scaffoldBackgroundColor: scheme.surfaceContainerLowest,
    textTheme: text,
    extensions: [dark ? Tones.dark : Tones.light],
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0.5,
      centerTitle: false,
      titleTextStyle: text.titleLarge,
    ),
    cardTheme: CardThemeData(
      color: scheme.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.lg),
        side: BorderSide(color: highContrast ? scheme.outline : scheme.outlineVariant, width: highContrast ? 1.4 : 1),
      ),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1, thickness: 1),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surface,
      indicatorColor: scheme.primary.withValues(alpha: dark ? 0.22 : 0.12),
      surfaceTintColor: Colors.transparent,
      height: 68,
      labelTextStyle: WidgetStatePropertyAll(text.labelSmall?.copyWith(letterSpacing: 0.2)),
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
            color: s.contains(WidgetState.selected) ? scheme.primary : scheme.onSurfaceVariant,
            size: IconSizes.lg,
          )),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: scheme.surface,
      indicatorColor: scheme.primary.withValues(alpha: dark ? 0.22 : 0.12),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: Size(64, minTarget),
        shape: shape,
        textStyle: text.labelLarge,
        padding: const EdgeInsets.symmetric(horizontal: 20),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: Size(64, minTarget),
        shape: shape,
        side: BorderSide(color: scheme.outline, width: highContrast ? 1.6 : 1),
        textStyle: text.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(shape: shape, textStyle: text.labelLarge, minimumSize: Size(48, minTarget))),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(minimumSize: Size(minTarget, minTarget))),
    checkboxTheme: CheckboxThemeData(
      overlayColor: controlOverlay,
      visualDensity: largeTargets ? const VisualDensity(horizontal: 1, vertical: 1) : null,
    ),
    chipTheme: base.chipTheme.copyWith(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.pill)),
      side: BorderSide(color: highContrast ? scheme.outline : scheme.outlineVariant),
      backgroundColor: scheme.surface,
      selectedColor: scheme.primary.withValues(alpha: dark ? 0.25 : 0.12),
      labelStyle: text.labelLarge?.copyWith(color: scheme.onSurface),
      showCheckmark: false,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.md), borderSide: BorderSide(color: scheme.outline)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.md), borderSide: BorderSide(color: scheme.outline)),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Radii.md),
        borderSide: BorderSide(color: scheme.primary, width: 1.6),
      ),
    ),
    listTileTheme: ListTileThemeData(
      minTileHeight: largeTargets ? 60 : null,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md)),
      iconColor: scheme.onSurfaceVariant,
      titleTextStyle: text.bodyLarge?.copyWith(fontWeight: FontWeight.w500),
      subtitleTextStyle: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.lg + 4))),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md)),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md)),
        side: BorderSide(color: scheme.outline),
        selectedBackgroundColor: scheme.primary.withValues(alpha: dark ? 0.25 : 0.12),
      ),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.iOS: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.macOS: FadeForwardsPageTransitionsBuilder(),
    }),
  );
}
