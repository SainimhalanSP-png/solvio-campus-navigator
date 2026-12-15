import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../ui/components.dart';
import 'reminders.dart';

/// Signs out with a loader: runs [before] (for example deleting the account), stops this account's
/// reminders and background checks, closes every open page, then forgets the session.
/// Returns false, with the reason shown, if [before] failed; nothing is signed out then.
Future<bool> signOutWithLoader(BuildContext context, WidgetRef ref, {String label = 'Signing out…', Future<void> Function()? before}) async {
  final nav = Navigator.of(context, rootNavigator: true);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final session = ref.read(sessionProvider.notifier);
  try {
    await withBusy(context, label, () async {
      if (before != null) await before();
      await ref.read(remindersProvider).clear();
      await session.stopBackground();
    });
  } catch (e) {
    final msg = e is ApiException ? e.message : 'Something went wrong. Please try again.';
    messenger?.showSnackBar(SnackBar(content: Text(msg)));
    return false;
  }
  if (nav.mounted) nav.popUntil((r) => r.isFirst);
  await session.signOut(backgroundStopped: true);
  return true;
}

/// Switches to the other signed-in account (institution ↔ personal), with a loader.
Future<void> switchAccountWithLoader(BuildContext context, WidgetRef ref) async {
  final other = ref.read(otherAccountProvider);
  if (other == null) return;
  final nav = Navigator.of(context, rootNavigator: true);
  final session = ref.read(sessionProvider.notifier);
  await withBusy(context, other.isPersonal ? 'Opening your personal space…' : 'Opening ${other.institutionName}…', () async {
    // This account's reminders and background checks stop; the other account's start once it opens.
    await ref.read(remindersProvider).clear();
    await session.stopBackground();
  });
  if (nav.mounted) nav.popUntil((r) => r.isFirst);
  session.switchToOther();
}

/// "Switch to …" when both accounts are signed in; otherwise "Add your … account", which keeps this
/// account signed in and opens sign-in (or sign-up) for the other kind.
class AccountSwitchTile extends ConsumerWidget {
  const AccountSwitchTile({super.key, this.dense = false});
  final bool dense;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    final other = ref.watch(otherAccountProvider);
    if (s == null) return const SizedBox.shrink();
    final String title, subtitle;
    final IconData icon;
    if (other != null) {
      icon = Icons.swap_horiz_rounded;
      title = other.isPersonal ? 'Switch to your personal space' : 'Switch to ${other.institutionName}';
      subtitle = '${other.displayName} · ${other.user.s('email')}';
    } else {
      icon = Icons.person_add_alt_1_outlined;
      title = s.isPersonal ? 'Add your institution account' : 'Add your personal space';
      subtitle = s.isPersonal
          ? 'Sign in with your college account and switch any time'
          : 'Your own private space, separate from your institution';
    }
    return ListTile(
      dense: dense,
      leading: Icon(icon),
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
      onTap: () async {
        if (other != null) return switchAccountWithLoader(context, ref);
        final nav = Navigator.of(context, rootNavigator: true);
        await withBusy(context, 'One moment…', () async {
          await ref.read(remindersProvider).clear();
          await ref.read(sessionProvider.notifier).stopBackground();
        });
        if (nav.mounted) nav.popUntil((r) => r.isFirst);
        ref.read(sessionProvider.notifier).startAddingOther();
      },
    );
  }
}
