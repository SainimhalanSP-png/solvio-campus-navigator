import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../shell/background_inbox.dart';
import '../ui/components.dart';

// ---- Notifications while the app is closed -------------------------------------------------------

/// Settings row: how this phone gets notified while Solvio is closed, and (on Android) turning on instant
/// alerts through a UnifiedPush app such as ntfy.
class ClosedAppNotificationsTile extends StatefulWidget {
  const ClosedAppNotificationsTile({super.key});

  @override
  State<ClosedAppNotificationsTile> createState() => _ClosedAppNotificationsTileState();
}

class _ClosedAppNotificationsTileState extends State<ClosedAppNotificationsTile> {
  String? _current;
  List<String> _available = const [];

  bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!_android) return;
    final cur = await BackgroundInbox.currentDistributor();
    final all = await BackgroundInbox.distributors();
    if (mounted) {
      setState(() {
        _current = cur;
        _available = all;
      });
    }
  }

  String _name(String id) => id.contains('ntfy') ? 'ntfy' : id.split('.').last;

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) {
      return Bleed(child: const ListTile(
        contentPadding: tileInset,
        leading: Icon(Icons.notifications_off_outlined),
        title: Text('Not available in the browser'),
        subtitle: Text('Install the app on your phone to get notifications while Solvio is closed.'),
      ));
    }
    if (!_android) {
      return Bleed(child: const ListTile(
        contentPadding: tileInset,
        leading: Icon(Icons.notifications_active_outlined),
        title: Text('On'),
        subtitle: Text('Your institution\'s server sends notifications through Apple, so they arrive even when Solvio is closed.'),
      ));
    }
    return Column(children: [
      Bleed(child: const ListTile(
        contentPadding: tileInset,
        leading: Icon(Icons.schedule_outlined),
        title: Text('Regular check: on'),
        subtitle: Text('Solvio checks for news about every 15 minutes, even when closed. Android picks the exact moment to save battery.'),
      )),
      Bleed(child: ListTile(
        contentPadding: tileInset,
        leading: Icon(_current == null ? Icons.bolt_outlined : Icons.bolt, color: _current == null ? null : context.tones.success),
        title: Text(_current == null ? 'Instant alerts: off' : 'Instant alerts: on, through ${_name(_current!)}'),
        subtitle: Text(_current == null
            ? (_available.isEmpty
                ? 'Install the free ntfy app to get alerts the moment they happen. No account needed; nothing personal goes through it.'
                : 'Tap to get alerts the moment they happen.')
            : 'Alerts arrive the moment something happens.'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          await showAppSheet<void>(context, builder: (ctx) => _InstantSheet(current: _current, available: _available, name: _name));
          await _load();
        },
      )),
    ]);
  }
}

class _InstantSheet extends StatelessWidget {
  const _InstantSheet({required this.current, required this.available, required this.name});
  final String? current;
  final List<String> available;
  final String Function(String) name;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text('Instant alerts', style: context.text.titleLarge),
        const SizedBox(height: Space.sm),
        Text(
          'Solvio doesn\'t use Google\'s or any other company\'s push service. Instead, a small free app called ntfy keeps one connection open '
          'for all your apps that support it. When something happens, your institution\'s server sends ntfy a "check now" signal, '
          'and Solvio fetches the news straight from your institution. ntfy never sees what it says.',
          style: context.text.bodyMedium,
        ),
        const SizedBox(height: Space.md),
        if (available.isEmpty) ...[
          PrimaryButton(
            label: 'Get ntfy',
            icon: Icons.download_outlined,
            onPressed: () async {
              await launchUrl(Uri.parse('https://play.google.com/store/apps/details?id=io.heckel.ntfy'), mode: LaunchMode.externalApplication);
            },
          ),
          const SizedBox(height: Space.sm),
          Text('After installing it, come back here and turn instant alerts on.', style: context.text.bodySmall),
        ] else
          for (final d in available)
            Bleed(child: ListTile(
              contentPadding: tileInset,
              leading: Icon(d == current ? Icons.radio_button_checked : Icons.radio_button_off),
              title: Text('Use ${name(d)}'),
              onTap: () async {
                await BackgroundInbox.useDistributor(d);
                if (context.mounted) {
                  toast(context, 'Instant alerts on');
                  Navigator.pop(context);
                }
              },
            )),
        if (current != null)
          TextButton(
            onPressed: () async {
              await BackgroundInbox.turnOffInstant();
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Turn instant alerts off'),
          ),
      ]);
}

// ---- 2-step sign-in (administrators) -------------------------------------------------------------

class TwoStepScreen extends ConsumerStatefulWidget {
  const TwoStepScreen({super.key});

  @override
  ConsumerState<TwoStepScreen> createState() => _TwoStepScreenState();
}

class _TwoStepScreenState extends ConsumerState<TwoStepScreen> {
  Json? _setup;
  final _code = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final on = ref.watch(sessionProvider)?.user.b('twoFactorEnabled') ?? false;
    final setup = _setup;
    return Scaffold(
      appBar: AppBar(title: const Text('2-step sign-in')),
      body: ListView(padding: Space.page, children: [
        Readable(
          maxWidth: 520,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            AppCard(
              child: Row(children: [
                Icon(on ? Icons.verified_user : Icons.gpp_maybe_outlined, size: 36, color: on ? context.tones.success : context.tones.warning),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Text(
                    on
                        ? 'On. Signing in as an administrator needs your password and a code from your authenticator app.'
                        : 'Off. Anyone who learns your password could change your whole institution. Turn this on.',
                    style: context.text.bodyMedium,
                  ),
                ),
              ]),
            ),
            const SizedBox(height: Space.lg),
            if (!on && setup == null) ...[
              Text('You\'ll need an authenticator app on your phone, such as Google Authenticator, Microsoft Authenticator, Aegis or 2FAS.',
                  style: context.text.bodyMedium),
              const SizedBox(height: Space.md),
              PrimaryButton(
                label: 'Set it up',
                icon: Icons.qr_code_2,
                onPressed: () async {
                  await guard(context, () async {
                    final r = await ref.read(apiProvider).post('/auth/2fa/setup', {}) as Json;
                    if (mounted) setState(() => _setup = r);
                  });
                },
              ),
            ],
            if (!on && setup != null) ...[
              Text('1. In your authenticator app, add an account and scan this code.', style: context.text.titleSmall),
              const SizedBox(height: Space.md),
              Center(
                child: Container(
                  padding: const EdgeInsets.all(Space.md),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(Radii.md)),
                  child: QrImageView(data: setup.s('uri'), size: 220, backgroundColor: Colors.white),
                ),
              ),
              const SizedBox(height: Space.sm),
              Center(child: Text('Can\'t scan? Enter this key instead:', style: context.text.bodySmall)),
              Center(
                child: TextButton.icon(
                  icon: const Icon(Icons.copy, size: 16),
                  label: Text(setup.s('secret').replaceAllMapped(RegExp(r'.{4}'), (m) => '${m[0]} ').trim(), style: const TextStyle(fontFamily: 'monospace')),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: setup.s('secret')));
                    toast(context, 'Key copied');
                  },
                ),
              ),
              const SizedBox(height: Space.md),
              Text('2. Enter the 6-digit code it shows.', style: context.text.titleSmall),
              const SizedBox(height: Space.sm),
              TextField(
                controller: _code,
                keyboardType: TextInputType.number,
                maxLength: 6,
                autofillHints: const [AutofillHints.oneTimeCode],
                decoration: const InputDecoration(labelText: 'Code', counterText: ''),
              ),
              const SizedBox(height: Space.md),
              PrimaryButton(
                label: 'Turn on',
                onPressed: () async {
                  await guard(context, () async {
                    final r = await ref.read(apiProvider).post('/auth/2fa/enable', {'code': _code.text.trim()}) as Json;
                    await ref.read(sessionProvider.notifier).adoptToken(r.s('token'));
                    if (!context.mounted) return;
                    setState(() => _setup = null);
                    toast(context, '2-step sign-in is on. Other devices have been signed out.');
                  });
                },
              ),
            ],
            if (on) ...[
              Text('To turn it off, confirm with your password and a current code.', style: context.text.bodyMedium),
              const SizedBox(height: Space.md),
              TextField(controller: _password, obscureText: true, decoration: const InputDecoration(labelText: 'Password')),
              const SizedBox(height: Space.sm),
              TextField(controller: _code, keyboardType: TextInputType.number, maxLength: 6, decoration: const InputDecoration(labelText: 'Code', counterText: '')),
              const SizedBox(height: Space.sm),
              PrimaryButton(
                label: 'Turn off',
                tonal: true,
                onPressed: () async {
                  await guard(context, () async {
                    await ref.read(apiProvider).post('/auth/2fa/disable', {'password': _password.text, 'code': _code.text.trim()});
                    await ref.read(sessionProvider.notifier).refresh();
                    if (context.mounted) toast(context, '2-step sign-in is off');
                  });
                },
              ),
            ],
          ]),
        ),
      ]),
    );
  }
}

// ---- Proving the institution is yours (administrators) -------------------------------------------

class VerifyInstitutionScreen extends ConsumerWidget {
  const VerifyInstitutionScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(getJson('/admin/verification'));
    return Scaffold(
      appBar: AppBar(title: const Text('Verify your institution')),
      body: AsyncView(data, builder: (raw) {
        final v = (raw as Map).cast<String, dynamic>();
        if (v.b('verified')) {
          return const EmptyState(icon: Icons.verified, title: 'Verified', message: 'Students and staff can join and sign in.');
        }
        final token = v.s('token');
        final domains = v.l('domains').map((e) => '$e').toList();
        Widget copyBox(String text) => AppCard(
              child: Row(children: [
                Expanded(child: SelectableText(text, style: const TextStyle(fontFamily: 'monospace'))),
                IconButton(
                  tooltip: 'Copy',
                  icon: const Icon(Icons.copy),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: text));
                    toast(context, 'Copied');
                  },
                ),
              ]),
            );
        return ListView(padding: Space.page, children: [
          Readable(
            maxWidth: 560,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(
                'So nobody can take over an institution they don\'t run, students and staff can only join once you prove this one is yours. '
                'Ask your IT team to do one of these (either is enough):',
                style: context.text.bodyMedium,
              ),
              const SectionHeader('Option 1 · A DNS record'),
              Text('Add a TXT record to ${domains.isEmpty ? 'your email domain' : domains.join(' or ')} with this value:', style: context.text.bodyMedium),
              const SizedBox(height: Space.sm),
              copyBox(token),
              const SectionHeader('Option 2 · A file on the website'),
              Text('Publish a text file containing the same value at:', style: context.text.bodyMedium),
              const SizedBox(height: Space.sm),
              copyBox(v.s('fileUrl', 'https://<your website>/.well-known/solvio-verification.txt')),
              const SizedBox(height: Space.lg),
              PrimaryButton(
                label: 'Check now',
                icon: Icons.verified_outlined,
                onPressed: () async {
                  await guard(context, () async {
                    final r = await ref.read(apiProvider).post('/admin/verification/check', {}) as Json;
                    ref.invalidate(getJson('/admin/verification'));
                    await ref.read(sessionProvider.notifier).refresh();
                    if (!context.mounted) return;
                    toast(context, r.b('verified') ? 'Verified through the ${r.s('via')}. Everyone can join now.' : r.s('message'));
                  });
                },
              ),
              const SizedBox(height: Space.sm),
              Text('Until then, you can already set everything up: people, courses and the map.', style: context.text.bodySmall),
            ]),
          ),
        ]);
      }),
    );
  }
}

// ---- Audit log (administrators) -------------------------------------------------------------------

class AuditLogScreen extends ConsumerWidget {
  const AuditLogScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(getJson('/admin/audit'));
    return Scaffold(
      appBar: AppBar(title: const Text('Admin activity')),
      body: AsyncView(data, builder: (raw) {
        final rows = asJsonList(raw);
        if (rows.isEmpty) {
          return const EmptyState(icon: Icons.history, title: 'Nothing yet', message: 'Every change made in Manage will be listed here.');
        }
        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(getJson('/admin/audit')),
          child: ListView.separated(
            padding: Space.page,
            itemCount: rows.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, i) {
              final e = rows[i];
              final at = DateTime.tryParse(e.s('at'))?.toLocal();
              return ListTile(
                leading: Icon(e.b('ok') ? Icons.check_circle_outline : Icons.error_outline,
                    color: e.b('ok') ? context.tones.success : context.tones.danger),
                title: Text(e.s('what')),
                subtitle: Text('${e.s('who')} · ${at == null ? '' : Fmt.relative(at)}${e.b('ok') ? '' : ' · refused'}'),
              );
            },
          ),
        );
      }),
    );
  }
}
