import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/format.dart';
import 'core/session.dart';
import 'core/theme.dart';
import 'onboarding/onboarding.dart';
import 'shell/app_shell.dart';
import 'shell/background_inbox.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // If one part of a screen ever fails to draw, show a small calm card in its place (the rest of the
  // screen keeps working) instead of a red or grey box. The error itself is still logged.
  ErrorWidget.builder = (details) => const _BrokenPart();
  try {
    await BackgroundInbox.init();
  } catch (e) {
    // Closed-app notifications are a bonus: never let them stop the app from opening.
    debugPrint('Background inbox unavailable: $e');
  }
  // Started by a push wake-up with no screen: the push handler does the work, no UI needed.
  if (args.contains('--unifiedpush-bg')) return;
  final prefs = await SharedPreferences.getInstance();
  runApp(ProviderScope(overrides: [prefsProvider.overrideWithValue(prefs)], child: const SolvioApp()));
}

class SolvioApp extends ConsumerWidget {
  const SolvioApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final session = ref.watch(sessionProvider);
    final Widget home;
    if (session == null) {
      home = const Onboarding();
    } else if (!session.emailVerified) {
      home = const VerifyEmailScreen();
    } else if (session.mustChangePassword) {
      home = const SetPasswordScreen();
    } else if (!settings.onboarded) {
      home = const Onboarding(signedIn: true);
    } else {
      home = AppShell(key: ValueKey(session.id));
    }
    return MaterialApp(
      title: 'Solvio',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light, textScale: settings.textScale, highContrast: settings.highContrast, largeTargets: settings.largeTargets, personal: session?.isPersonal ?? false),
      darkTheme: buildTheme(Brightness.dark, textScale: settings.textScale, highContrast: settings.highContrast, largeTargets: settings.largeTargets, personal: session?.isPersonal ?? false),
      themeMode: settings.themeMode,
      themeAnimationDuration: settings.reduceMotion ? Duration.zero : const Duration(milliseconds: 250),
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(
            // The phone's own text size, times the in-app size, capped so layouts stay usable.
            textScaler: TextScaler.linear((mq.textScaler.scale(16) / 16 * settings.textScale).clamp(0.85, 2.2)),
            highContrast: mq.highContrast || settings.highContrast,
            disableAnimations: mq.disableAnimations || settings.reduceMotion,
          ),
          child: Builder(builder: (context) {
            Fmt.use24h = MediaQuery.of(context).alwaysUse24HourFormat;
            // Android 15+ draws apps under the phone's own back/home/recent buttons. Keep every
            // page, sheet, menu and button above them, so nothing is ever covered.
            return ColoredBox(
              color: Theme.of(context).colorScheme.surface,
              child: SafeArea(top: false, left: false, right: false, maintainBottomViewPadding: false, child: child!),
            );
          }),
        );
      },
      home: AnimatedSwitcher(duration: const Duration(milliseconds: 300), child: home),
    );
  }
}

class _BrokenPart extends StatelessWidget {
  const _BrokenPart();

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Container(
        margin: const EdgeInsets.all(8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: const Color(0x14808080), borderRadius: BorderRadius.circular(12)),
        child: const Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.error_outline, size: 18, color: Color(0xFF8A8A8A)),
          SizedBox(width: 8),
          Flexible(child: Text("This part couldn't be shown.", style: TextStyle(fontSize: 13, color: Color(0xFF8A8A8A)))),
        ]),
      ),
    );
  }
}
