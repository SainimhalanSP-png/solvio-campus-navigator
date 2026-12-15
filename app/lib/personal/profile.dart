
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../account/profile_screen.dart';
import '../account/settings_screen.dart';
import '../core/api.dart';
import '../core/data.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../home/home_widgets.dart' show TabPage;
import '../ui/components.dart';
import 'insights.dart';
import 'life.dart' show currencyOf, savePref;
import 'personal_screens.dart' show fmtNum, pushPage, showGradingSheet;
import 'backup.dart';
import 'records.dart';

/// Profile: preferences, privacy, account, backups and personal analytics.

const gradingPresets = <(String, String, double, String)>[
  ('10', '10-point', 10, 'O:90:10,A+:80:9,A:70:8,B+:60:7,B:50:6,C:45:5,P:40:4,F:0:0'),
  ('5', '5-point', 5, 'A:90:5,B:80:4,C:70:3,D:60:2,E:50:1,F:0:0'),
  ('4', '4-point (US)', 4, 'A:93:4,A-:90:3.7,B+:87:3.3,B:83:3,B-:80:2.7,C+:77:2.3,C:73:2,C-:70:1.7,D+:67:1.3,D:65:1,F:0:0'),
];

class PersonalProfileScreen extends ConsumerWidget {
  const PersonalProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    // Signing out: this screen is still fading away for a moment with no account.
    if (s == null) return const SizedBox.shrink();
    final o = (ref.watch(getJson(overviewPath)).valueOrNull as Map?)?.cast<String, dynamic>();
    final settings = o?.m('settings') ?? const <String, dynamic>{};
    // Only the number is needed here: never download every saved item just to count them.
    final count = ((ref.watch(getJson('/personal/records/count')).valueOrNull as Map?)?['count'] as num?)?.toInt() ?? 0;
    final preset = gradingPresets.where((p) => p.$4 == settings.s('gradeScale')).firstOrNull;
    Widget tile(IconData icon, String title, String? sub, VoidCallback onTap) => ListTile(
          leading: Icon(icon),
          title: Text(title),
          subtitle: sub == null ? null : Text(sub),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
        );
    return TabPage(
      title: 'Profile',
      children: [
        AppCard(
          onTap: () => pushPage(context, const ProfileScreen()),
          child: Row(children: [
            Avatar(name: s.name, seed: s.id, color: s.avatarColor, size: 56, photoVersion: s.photoVersion),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.displayName, style: context.text.titleMedium),
                Text('Personal space · only you can see it', style: context.text.bodySmall),
              ]),
            ),
            const Icon(Icons.chevron_right),
          ]),
        ),
        const SectionHeader('Studies'),
        AppCard(
          padding: const EdgeInsets.symmetric(vertical: Space.xs),
          child: Column(children: [
            tile(Icons.grading, 'Grading system', preset?.$2 ?? (o == null ? null : 'Custom, out of ${fmtNum(settings.d('maxGradePoints', 10))}'), () => _grading(context, ref, settings)),
            tile(Icons.school_outlined, 'Credits for your degree', o == null ? null : fmtNum(settings.d('degreeCredits', 160)), () => _credits(context, ref, settings)),
            tile(Icons.how_to_reg_outlined, 'Attendance target', o == null ? null : '${fmtNum(settings.d('attendanceTarget', 75))}%', () => showGradingSheet(context, ref, settings)),
            tile(Icons.payments_outlined, 'Currency for expenses', currencyOf(ref).isEmpty ? 'None set' : currencyOf(ref), () => _currency(context, ref)),
          ]),
        ),
        const SectionHeader('You'),
        AppCard(
          padding: const EdgeInsets.symmetric(vertical: Space.xs),
          child: Column(children: [
            tile(Icons.insights, 'Personal analytics', 'Focus, tasks, habits and mood', () => pushPage(context, const InsightsScreen())),
            tile(Icons.tune, 'App settings', 'Theme, text size, high contrast, reminders', () => pushPage(context, const SettingsScreen())),
            tile(Icons.person_outline, 'Account', 'Name, picture, password, sign out, delete account', () => pushPage(context, const ProfileScreen())),
          ]),
        ),
        const SectionHeader('Privacy'),
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.shield_outlined, color: context.tones.success),
              const SizedBox(width: Space.sm),
              Expanded(child: Text('Your personal space is yours alone', style: context.text.titleSmall)),
            ]),
            const SizedBox(height: Space.sm),
            Text(
              'Courses, marks, journal, expenses and everything else here are stored on your Solvio server under your account only. No institution, teacher or admin can see them, and nothing is shared or sold. Vault documents are encrypted on this phone, so even the server cannot read them.',
              style: context.text.bodySmall,
            ),
          ]),
        ),
        const SectionHeader('Backups'),
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('$count saved items, plus courses, attendance, tasks, notes, habits and files.', style: context.text.bodySmall),
            const SizedBox(height: Space.sm),
            PrimaryButton(
              label: 'Backup and restore',
              icon: Icons.settings_backup_restore,
              tonal: true,
              onPressed: () async => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const BackupScreen())),
            ),
            const SizedBox(height: Space.xs),
            Text('Encrypted backups on your own server or as a file, to move to another phone or keep safe.', style: context.text.labelSmall),
          ]),
        ),
      ],
    );
  }

  Future<void> _grading(BuildContext context, WidgetRef ref, Json settings) async {
    final picked = await showAppSheet<String>(context, scroll: false, builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final p in gradingPresets)
            ListTile(
              leading: Icon(settings.s('gradeScale') == p.$4 ? Icons.radio_button_checked : Icons.radio_button_unchecked),
              title: Text(p.$2),
              subtitle: Text(p.$4.split(',').map((b) => b.split(':').first).join(' · ')),
              onTap: () => Navigator.pop(ctx, p.$1),
            ),
          ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('Custom'), subtitle: const Text('Your own letters, cut-offs and points'), onTap: () => Navigator.pop(ctx, 'custom')),
        ]),
      ),
    );
    if (picked == null || !context.mounted) return;
    if (picked == 'custom') return showGradingSheet(context, ref, settings);
    final p = gradingPresets.firstWhere((x) => x.$1 == picked);
    await guard(context, () => ref.act((api) => api.put('/personal/settings', {'maxGradePoints': p.$3, 'gradeScale': p.$4}), refresh: [overviewPath]), success: 'Grading set to ${p.$2}');
  }

  Future<void> _credits(BuildContext context, WidgetRef ref, Json settings) async {
    final c = TextEditingController(text: fmtNum(settings.d('degreeCredits', 160)));
    final v = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Credits for your degree'),
        content: numberField(c, 'Credits', helper: 'Used for the credit tracker in Learn', decimal: false),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, int.tryParse(c.text.trim())), child: const Text('Save'))],
      ),
    );
    if (v != null && context.mounted) await guard(context, () => ref.act((api) => api.put('/personal/settings', {'degreeCredits': v}), refresh: [overviewPath]));
  }

  Future<void> _currency(BuildContext context, WidgetRef ref) async {
    final picked = await showAppSheet<String>(context, scroll: false, builder: (ctx) => SafeArea(
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          for (final s in const ['₹', '\$', '€', '£', '¥', 'A\$', 'C\$', 'S\$', 'R', 'RM'])
            Padding(padding: const EdgeInsets.all(4), child: ActionChip(label: Text(s), onPressed: () => Navigator.pop(ctx, s))),
          Padding(padding: const EdgeInsets.all(4), child: ActionChip(label: const Text('None'), onPressed: () => Navigator.pop(ctx, ''))),
        ]),
      ),
    );
    if (picked != null && context.mounted) await guard(context, () => savePref(ref, {'currency': picked}));
  }
}
