import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../shell/sign_out.dart';
import '../ui/components.dart';
import 'settings_screen.dart';

const _avatarColors = ['#1F4E5F', '#A0522D', '#3D5A80', '#6B705C', '#7B2D26', '#2E7D5B', '#8E5572', '#B86E0B'];

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  bool _revealId = false;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    // Signing out: this screen is still fading away for a moment with no account.
    if (s == null) return const SizedBox.shrink();
    final u = s.user;
    final roleLabel = switch (s.role) { Role.student => 'Student', Role.teacher => 'Teacher', Role.admin => 'Administrator', Role.personal => 'Personal account' };
    return Scaffold(
      appBar: AppBar(title: const Text('Profile'), actions: [IconButton(tooltip: 'Edit', icon: const Icon(Icons.edit_outlined), onPressed: () => _edit(context, s))]),
      body: ListView(padding: Space.page, children: [
        Readable(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: Space.md),
            Center(
              child: Semantics(
                button: true,
                label: s.photoVersion > 0 ? 'Change your photo' : 'Add a photo',
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => _photo(context, s),
                  child: Stack(clipBehavior: Clip.none, children: [
                    Avatar(name: s.name, seed: s.id, color: s.avatarColor, size: 88, photoVersion: s.photoVersion),
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(color: context.colors.primary, shape: BoxShape.circle, border: Border.all(color: context.colors.surface, width: 2)),
                        child: Icon(Icons.photo_camera_outlined, size: 16, color: context.colors.onPrimary),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
            Center(
              child: TextButton(onPressed: () => _photo(context, s), child: Text(s.photoVersion > 0 ? 'Change photo' : 'Add a photo')),
            ),
            Center(child: Text(s.displayName, style: context.text.headlineSmall)),
            Center(child: Text([roleLabel, u.so('department'), if (s.isStudent && u['year'] != null) 'Year ${u.i('year')}'].whereType<String>().join(' · '))),
            const SizedBox(height: Space.xl),
            AppCard(
              padding: const EdgeInsets.symmetric(vertical: Space.xs),
              child: Column(children: [
                if (s.isPersonal)
                  const ListTile(leading: Icon(Icons.lock_person_outlined), title: Text('Personal space'), subtitle: Text('Not linked to any institution. Only you can see it.'))
                else
                  ListTile(leading: const Icon(Icons.apartment_outlined), title: Text(s.institutionName), subtitle: Text(s.institution.s('currentTerm'))),
                const AccountSwitchTile(),
                ListTile(leading: const Icon(Icons.mail_outline), title: Text(u.s('email')), subtitle: const Text('Email')),
                if (!s.isPersonal) ListTile(
                  leading: const Icon(Icons.badge_outlined),
                  title: Text(_revealId ? (u.so('memberNumber') ?? '—') : Fmt.masked(u.so('memberNumber'))),
                  subtitle: Text(s.isStudent ? 'Student ID' : 'Staff ID'),
                  trailing: u.so('memberNumber') == null
                      ? null
                      : IconButton(
                          tooltip: _revealId ? 'Hide' : 'Show for 10 seconds',
                          icon: Icon(_revealId ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                          onPressed: () {
                            setState(() => _revealId = !_revealId);
                            if (_revealId) Future.delayed(const Duration(seconds: 10), () => mounted ? setState(() => _revealId = false) : null);
                          },
                        ),
                ),
                if (s.isTeacher && u.so('officeLocation') != null)
                  ListTile(leading: const Icon(Icons.meeting_room_outlined), title: Text(u.s('officeLocation')), subtitle: const Text('Office')),
              ]),
            ),
            const SectionHeader('Account'),
            AppCard(
              padding: const EdgeInsets.symmetric(vertical: Space.xs),
              child: Column(children: [
                ListTile(
                  leading: const Icon(Icons.settings_outlined),
                  title: const Text('Settings'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
                ),
                ListTile(leading: const Icon(Icons.password), title: const Text('Change password'), onTap: () => _password(context)),
                ListTile(
                  leading: const Icon(Icons.devices_other),
                  title: const Text('Sign out on all devices'),
                  subtitle: const Text('Including this one'),
                  onTap: () async {
                    if (!await confirm(context, title: 'Sign out everywhere?', message: 'Every phone and browser signed in to your account will need to sign in again.', action: 'Sign out')) return;
                    if (!context.mounted) return;
                    await signOutWithLoader(context, ref, before: () => ref.read(apiProvider).post('/auth/sign-out-everywhere'));
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.logout),
                  title: const Text('Sign out'),
                  onTap: () async {
                    if (!await confirm(context, title: 'Sign out?', message: 'You can sign back in any time.', action: 'Sign out')) return;
                    if (context.mounted) await signOutWithLoader(context, ref);
                  },
                ),
              ]),
            ),
            const SectionHeader('Privacy'),
            AppCard(
              padding: const EdgeInsets.all(Space.md),
              child: Text(
                switch (s.role) {
                  Role.student =>
                    'Your marks and attendance are visible to you, to the teachers of those courses, and to your institution\'s administrators. Other students never see them. Notes, tasks, files and habits are visible only to you.',
                  Role.teacher => 'Students see your name, office and announcements. Your notes, tasks, files and habits are visible only to you.',
                  Role.admin => 'People at your institution see your name on announcements and alerts you publish. Your own notes and files are visible only to you.',
                  Role.personal => 'Everything in your personal space is visible only to you. No institution, teacher or other person can see it.',
                },
                style: context.text.bodySmall,
              ),
            ),
            const SizedBox(height: Space.md),
            if (!s.isAdmin)
              TextButton.icon(
                onPressed: () => _delete(context),
                icon: Icon(Icons.delete_forever_outlined, color: context.tones.danger),
                label: Text('Delete my account', style: TextStyle(color: context.tones.danger)),
              ),
          ]),
        ),
      ]),
    );
  }

  /// Your own photo, from the gallery or the camera roll. Shrunk on the phone before it's sent.
  Future<void> _photo(BuildContext context, Session s) async {
    Future<void> pick() async {
      final r = await FilePicker.platform.pickFiles(type: FileType.image, withData: true, compressionQuality: 70);
      final f = r?.files.single;
      if (f == null || f.bytes == null || !context.mounted) return;
      if (f.bytes!.length > 1500000) return toast(context, 'That photo is too large. Choose one under 1.5 MB.');
      final ext = (f.extension ?? 'jpg').toLowerCase();
      await guard(
        context,
        () => withBusy(context, 'Saving your photo…', () async {
          final me = await ref.read(apiProvider).put('/auth/me/photo', {'photoBase64': base64Encode(f.bytes!), 'photoType': ext == 'png' ? 'image/png' : 'image/jpeg'});
          ref.read(sessionProvider.notifier).replaceUser((me as Map).cast<String, dynamic>());
        }),
        success: 'Photo updated.',
      );
    }

    if (s.photoVersion == 0) return pick();
    await showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Your photo', style: ctx.text.titleLarge),
          const SizedBox(height: Space.sm),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choose a new photo'),
            onTap: () {
              Navigator.pop(ctx);
              pick();
            },
          ),
          ListTile(
            leading: Icon(Icons.delete_outline, color: ctx.tones.danger),
            title: Text('Remove photo', style: TextStyle(color: ctx.tones.danger)),
            subtitle: const Text('Your initials show instead'),
            onTap: () async {
              Navigator.pop(ctx);
              await guard(
                context,
                () => withBusy(context, 'Removing your photo…', () async {
                  final me = await ref.read(apiProvider).delete('/auth/me/photo');
                  ref.read(sessionProvider.notifier).replaceUser((me as Map).cast<String, dynamic>());
                }),
                success: 'Photo removed.',
              );
            },
          ),
        ]));
  }

  Future<void> _edit(BuildContext context, Session s) async {
    final u = s.user;
    final name = TextEditingController(text: s.name);
    final dept = TextEditingController(text: u.so('department'));
    final office = TextEditingController(text: u.so('officeLocation'));
    final title = TextEditingController(text: u.so('title'));
    var color = u.s('avatarColor', _avatarColors.first);
    await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Edit profile', style: ctx.text.titleLarge),
            const SizedBox(height: Space.md),
            Wrap(spacing: Space.sm, children: [
              for (final c in _avatarColors)
                InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => set(() => color = c),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: parseHex(c),
                      shape: BoxShape.circle,
                      border: Border.all(color: color == c ? ctx.colors.onSurface : Colors.transparent, width: 3),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: Space.md),
            if (s.isTeacher) ...[
              TextField(controller: title, decoration: const InputDecoration(labelText: 'Title', hintText: 'Dr., Prof., Ms.…')),
              const SizedBox(height: Space.md),
            ],
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
            const SizedBox(height: Space.md),
            TextField(controller: dept, decoration: const InputDecoration(labelText: 'Department')),
            if (s.isTeacher) ...[
              const SizedBox(height: Space.md),
              TextField(controller: office, decoration: const InputDecoration(labelText: 'Office', hintText: 'Shown to your students')),
            ],
            const SizedBox(height: Space.lg),
            PrimaryButton(
              label: 'Save',
              onPressed: () async {
                final ok = await guard(ctx, () async {
                  final res = await ref.read(apiProvider).put('/auth/me', {
                    'name': name.text.trim(),
                    'department': dept.text.trim(),
                    'avatarColor': color,
                    if (s.isTeacher) 'officeLocation': office.text.trim(),
                    if (s.isTeacher) 'title': title.text.trim(),
                  }) as Json;
                  ref.read(sessionProvider.notifier).replaceUser(res);
                });
                if (ok && ctx.mounted) Navigator.pop(ctx);
              },
            ),
          ]);
        }));
  }

  Future<void> _password(BuildContext context) async {
    final cur = TextEditingController();
    final next = TextEditingController();
    await showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Change password', style: ctx.text.titleLarge),
          const SizedBox(height: Space.md),
          TextField(controller: cur, obscureText: true, decoration: const InputDecoration(labelText: 'Current password')),
          const SizedBox(height: Space.md),
          TextField(controller: next, obscureText: true, decoration: const InputDecoration(labelText: 'New password', helperText: 'At least 8 characters. Other devices will be signed out.')),
          const SizedBox(height: Space.lg),
          PrimaryButton(
            label: 'Change password',
            onPressed: () async {
              final ok = await guard(ctx, () async {
                final res = await ref.read(apiProvider).post('/auth/change-password', {'currentPassword': cur.text, 'newPassword': next.text}) as Json;
                ref.read(sessionProvider.notifier).replaceSession(res);
              }, success: 'Password changed.');
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ]));
  }

  Future<void> _delete(BuildContext context) async {
    final pw = TextEditingController();
    await showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Delete your account', style: ctx.text.titleLarge),
          const SizedBox(height: Space.sm),
          Text((ref.read(sessionProvider)?.isPersonal ?? false)
              ? 'This permanently deletes your personal space: courses, marks, notes, tasks, files, habits and everything else in it. It can\'t be undone.'
              : 'This permanently deletes your notes, tasks, files, habits, saved places and history, and removes your name from the account. '
                  'It can\'t be undone. Official records your institution keeps (marks, attendance) stay with them, without your name.'),
          const SizedBox(height: Space.md),
          TextField(controller: pw, obscureText: true, decoration: const InputDecoration(labelText: 'Enter your password to confirm')),
          const SizedBox(height: Space.lg),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: ctx.tones.danger, minimumSize: const Size.fromHeight(48)),
            onPressed: () async {
              if (pw.text.isEmpty) return toast(ctx, 'Enter your password to confirm.');
              await signOutWithLoader(ctx, ref,
                  label: 'Deleting your account…', before: () => ref.read(apiProvider).post('/auth/delete-account', {'password': pw.text}));
            },
            child: const Text('Delete permanently'),
          ),
        ]));
  }
}
