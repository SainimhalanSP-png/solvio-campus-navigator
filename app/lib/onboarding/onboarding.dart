import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../shell/app_shell.dart' show BrandMark;
import '../shell/reminders.dart';
import '../shell/sign_out.dart';
import '../ui/components.dart';

enum _Step { welcome, space, campus, account, personal, access, permissions, tour }

/// First run: welcome → institution or personal →
///   institution: country → state/region → university → sign in with that university's rule
///   personal:    sign in or create an account with any email
/// → accessibility (institution only: it's about campus routes) → why we ask for permissions → a short tour.
/// Signed-in users who haven't finished start after the sign-in step.
class Onboarding extends ConsumerStatefulWidget {
  const Onboarding({super.key, this.signedIn = false});
  final bool signedIn;

  @override
  ConsumerState<Onboarding> createState() => _OnboardingState();
}

class _OnboardingState extends ConsumerState<Onboarding> {
  late _Step _step;
  bool _personal = false;
  Json? _institution;

  @override
  void initState() {
    super.initState();
    _personal = ref.read(sessionProvider)?.isPersonal ?? false;
    _step = widget.signedIn ? (_personal ? _Step.permissions : _Step.access) : _Step.welcome;
    // Adding the other kind of account from inside the app: go straight to its sign-in.
    final adding = widget.signedIn ? null : ref.read(addingSpaceProvider);
    if (adding != null) {
      _personal = adding == 'personal';
      _step = _personal ? _Step.personal : _Step.campus;
    }
  }

  bool get _adding => !widget.signedIn && ref.read(addingSpaceProvider) != null;

  /// Back from the first sign-in step: while adding an account, that's back to the one kept aside.
  void _backToSpace() => _adding ? ref.read(sessionProvider.notifier).cancelAddingOther() : _go(_Step.space);

  void _go(_Step s) => setState(() => _step = s);

  void _finish() => ref.read(settingsProvider.notifier).update((x) => x.copyWith(onboarded: true, tutorialSeen: true));

  /// After signing in, continue unless the account's synced settings say onboarding was finished before.
  void _signedIn() {
    if (ref.read(settingsProvider).onboarded) return;
    _go(_personal ? _Step.permissions : _Step.access);
  }

  List<_Step> get _steps {
    if (widget.signedIn) return _personal ? const [_Step.permissions, _Step.tour] : const [_Step.access, _Step.permissions, _Step.tour];
    return _personal
        ? const [_Step.welcome, _Step.space, _Step.personal, _Step.permissions, _Step.tour]
        : const [_Step.welcome, _Step.space, _Step.campus, _Step.account, _Step.access, _Step.permissions, _Step.tour];
  }

  @override
  Widget build(BuildContext context) {
    final steps = _steps;
    final progress = (steps.indexOf(_step) + 1) / steps.length;
    final Widget page = switch (_step) {
      _Step.welcome => _Welcome(onNext: () => _go(_Step.space)),
      _Step.space => _SpaceChoice(onPicked: (personal) {
          setState(() => _personal = personal);
          _go(personal ? _Step.personal : _Step.campus);
        }),
      _Step.campus => _CampusPicker(
          onBack: _backToSpace,
          onPicked: (i) {
            if (i['onSolvio'] == false) {
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => _NotOnSolvio(institution: i)));
              return;
            }
            _institution = i;
            _go(_Step.account);
          },
        ),
      _Step.account => _Account(institution: _institution!, onBack: () => _go(_Step.campus), onDone: _signedIn),
      _Step.personal => _PersonalAccount(onBack: _backToSpace, onDone: _signedIn),
      _Step.access => _Access(onNext: () => _go(_Step.permissions)),
      _Step.permissions => _Permissions(onNext: () => _go(_Step.tour)),
      _Step.tour => _Tour(onDone: _finish),
    };
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          if (_adding)
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.sm, Space.xs, Space.lg, 0),
              child: Row(children: [
                TextButton.icon(
                  onPressed: () => ref.read(sessionProvider.notifier).cancelAddingOther(),
                  icon: const Icon(Icons.arrow_back),
                  label: Text(_personal ? 'Back to your institution account' : 'Back to your personal space'),
                ),
              ]),
            ),
          if (_step != _Step.welcome)
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.lg, 0),
              child: Readable(
                maxWidth: 520,
                child: LinearProgressIndicator(value: progress, minHeight: 4, borderRadius: BorderRadius.circular(4)),
              ),
            ),
          Expanded(
            child: AnimatedSwitcher(
              duration: motion(context, ref, 280),
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(position: Tween(begin: const Offset(0.04, 0), end: Offset.zero).animate(a), child: child),
              ),
              child: KeyedSubtree(key: ValueKey(_step), child: page),
            ),
          ),
        ]),
      ),
    );
  }
}

class _Page extends StatelessWidget {
  const _Page({required this.title, this.subtitle, required this.children, this.footer});
  final String title;
  final String? subtitle;
  final List<Widget> children;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Expanded(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Space.lg, Space.xl, Space.lg, Space.lg),
          child: Readable(
            maxWidth: 520,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: context.text.headlineMedium),
              if (subtitle != null) ...[
                const SizedBox(height: Space.sm),
                Text(subtitle!, style: context.text.bodyLarge?.copyWith(color: context.colors.onSurfaceVariant)),
              ],
              const SizedBox(height: Space.xl),
              ...children,
            ]),
          ),
        ),
      ),
      if (footer != null)
        Padding(padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg), child: Readable(maxWidth: 520, child: footer!)),
    ]);
  }
}

// ---- Welcome --------------------------------------------------------------------------------

class _Welcome extends StatelessWidget {
  const _Welcome({required this.onNext});
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    Widget point(IconData i, String t, String s) => Padding(
          padding: const EdgeInsets.only(bottom: Space.lg),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            IconTile(i, color: context.colors.primary),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t, style: context.text.titleSmall),
                Text(s, style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant)),
              ]),
            ),
          ]),
        );
    return _Page(
      title: 'Solvio',
      subtitle: 'Your campus, your timetable and your marks — in one place.',
      footer: PrimaryButton(label: 'Get started', icon: Icons.arrow_forward, onPressed: () async => onNext()),
      children: [
        const BrandMark(size: 64),
        const SizedBox(height: Space.xl),
        point(Icons.apartment_outlined, 'With your institution', 'Timetable, campus map, attendance and marks, published by your college or university.'),
        point(Icons.lock_person_outlined, 'Or just for you', 'A personal space to keep your own marks, attendance and timetable. Nothing from an institution, and no one else can see it.'),
        point(Icons.event_note_outlined, 'Plan the week', 'Classes, deadlines and your own tasks in one calendar.'),
      ],
    );
  }
}

// ---- Server address (shared by both paths) ------------------------------------------------------

Future<void> _askServer(BuildContext context, WidgetRef ref) async {
  final c = TextEditingController(text: ref.read(serverUrlProvider));
  final v = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Server address'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Solvio runs on its own servers. Your institution gives you its address; for personal use, use the address of the Solvio server you signed up with.'),
        const SizedBox(height: Space.md),
        TextField(controller: c, decoration: const InputDecoration(labelText: 'Address', hintText: 'https://solvio.example.edu'), keyboardType: TextInputType.url),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Connect')),
      ],
    ),
  );
  if (v != null && v.startsWith('http://') && requiresHttps) {
    if (context.mounted) toast(context, 'The app only connects to secure addresses that start with https://.');
    return;
  }
  if (v != null && v.isNotEmpty) ref.read(serverUrlProvider.notifier).set(v);
}

class _ServerCard extends ConsumerWidget {
  const _ServerCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) => AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const IconTile(Icons.dns_outlined),
          const SizedBox(height: Space.md),
          Text('First, connect to a Solvio server', style: context.text.titleMedium),
          const SizedBox(height: Space.xs),
          Text('It looks like https://solvio.your-college.edu. Your IT office, a teacher or the welcome email will have it.', style: context.text.bodyMedium),
          const SizedBox(height: Space.lg),
          PrimaryButton(label: 'Enter address', icon: Icons.link, onPressed: () => _askServer(context, ref)),
        ]),
      );
}

// ---- Institution or personal ------------------------------------------------------------------

class _SpaceChoice extends ConsumerWidget {
  const _SpaceChoice({required this.onPicked});
  final ValueChanged<bool> onPicked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(serverUrlProvider).isEmpty) {
      return const _Page(
        title: 'Connect',
        subtitle: 'Solvio keeps your data on its own server, not with a third-party cloud service.',
        children: [_ServerCard()],
      );
    }
    Widget option({required IconData icon, required String title, required String body, required List<String> points, required bool personal}) => Padding(
          padding: const EdgeInsets.only(bottom: Space.md),
          child: AppCard(
            onTap: () => onPicked(personal),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                IconTile(icon, color: personal ? context.tones.accent : context.colors.primary),
                const SizedBox(width: Space.md),
                Expanded(child: Text(title, style: context.text.titleMedium)),
                const Icon(Icons.chevron_right),
              ]),
              const SizedBox(height: Space.sm),
              Text(body, style: context.text.bodyMedium),
              const SizedBox(height: Space.sm),
              for (final p in points)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.check, size: 16, color: context.colors.onSurfaceVariant),
                    const SizedBox(width: Space.xs),
                    Expanded(child: Text(p, style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant))),
                  ]),
                ),
            ]),
          ),
        );
    return _Page(
      title: 'How will you use Solvio?',
      subtitle: 'The two are kept completely apart. You can have both, as separate accounts.',
      children: [
        option(
          icon: Icons.apartment_outlined,
          title: 'With my institution',
          body: 'Sign in with the account your college or university gives you.',
          points: const ['Timetable, attendance and marks entered by your institution', 'Campus map, events, clubs and groups', 'Sign in with your institution email or ID only'],
          personal: false,
        ),
        option(
          icon: Icons.lock_person_outlined,
          title: 'For personal use',
          body: 'Keep track of your studies yourself, with any email address.',
          points: const ['Your own courses, marks, GPA and attendance', 'Your own timetable, notes, files and focus timer', 'Nothing from any institution appears here'],
          personal: true,
        ),
        // Only for self-hosted builds without a built-in address: a quiet way to switch servers.
        if (!serverIsBuiltIn) TextButton.icon(onPressed: () => _askServer(context, ref), icon: const Icon(Icons.dns_outlined), label: const Text('Use a different server')),
      ],
    );
  }
}

// ---- Country → state/region → institution ------------------------------------------------------

class _CampusPicker extends ConsumerStatefulWidget {
  const _CampusPicker({required this.onPicked, required this.onBack});
  final ValueChanged<Json> onPicked;
  final VoidCallback onBack;

  @override
  ConsumerState<_CampusPicker> createState() => _CampusPickerState();
}

class _CampusPickerState extends ConsumerState<_CampusPicker> {
  Future<List<Json>>? _directory;
  Future<List<Json>>? _list;
  Json? _country; // {country, institutions, onSolvio, regions:[{region, institutions, onSolvio}]}
  String? _region; // '' = institutions with no recorded state/region
  String _q = '';
  String _within = ''; // search inside the chosen country/region
  static final _n = NumberFormat.decimalPattern();

  ApiClient get _api => ApiClient(baseUrl: ref.read(serverUrlProvider));

  @override
  void initState() {
    super.initState();
    _directory = _fetchDirectory();
  }

  Future<List<Json>> _fetchDirectory() => _api.get('/institutions/directory').then(asJsonList);

  // setState bodies use braces: an arrow would hand the Future back to setState, which Flutter rejects.
  void _load() => setState(() {
        _directory = _fetchDirectory();
      });

  void _search(String q) {
    _q = q.trim();
    setState(() {
      _list = _q.isEmpty ? null : _api.get('/institutions', {'q': _q}).then(asJsonList);
    });
  }

  void _pickCountry(Json c) {
    final regions = c.l('regions');
    setState(() {
      _country = c;
      _region = null;
      _list = null;
    });
    // Countries where nobody gave a region skip straight to the list.
    if (regions.length == 1 && regions.first.s('region').isEmpty) _pickRegion('');
  }

  void _pickRegion(String r) {
    setState(() {
      _region = r;
      _within = '';
    });
    _loadRegion();
  }

  void _loadRegion() {
    final country = _country!.s('country');
    setState(() {
      _list = _api
          .get('/institutions', {'country': country == 'Other' ? '' : country, 'region': _region ?? '', 'q': _within, 'limit': '500'})
          .then(asJsonList);
    });
  }

  String _count(Json x) {
    final total = x.i('institutions'), on = x.i('onSolvio');
    return '${_n.format(total)} institution${total == 1 ? '' : 's'}${on > 0 ? ' · ${_n.format(on)} on Solvio' : ''}';
  }

  void _up() {
    if (_region != null && !(_country!.l('regions').length == 1 && _region!.isEmpty)) {
      setState(() {
        _region = null;
        _list = null;
      });
    } else if (_country != null) {
      setState(() {
        _country = null;
        _region = null;
        _list = null;
      });
    } else {
      widget.onBack();
    }
  }

  Widget _tile(String title, String subtitle, VoidCallback onTap, {Widget? leading, Widget? badge}) => Padding(
        padding: const EdgeInsets.only(bottom: Space.sm),
        child: AppCard(
          onTap: onTap,
          padding: const EdgeInsets.all(Space.md),
          child: Row(children: [
            if (leading != null) ...[leading, const SizedBox(width: Space.md)],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: context.text.titleSmall),
                if (subtitle.isNotEmpty) Text(subtitle, style: context.text.bodySmall),
                if (badge != null) Padding(padding: const EdgeInsets.only(top: 4), child: badge),
              ]),
            ),
            const Icon(Icons.chevron_right),
          ]),
        ),
      );

  Widget _institutions(Future<List<Json>>? f) => FutureBuilder<List<Json>>(
        future: f,
        builder: (context, snap) {
          if (snap.hasError) return ErrorState(error: snap.error!, onRetry: _country == null ? () => _search(_q) : _loadRegion, compact: true);
          if (!snap.hasData) return const LoadingSkeleton(cards: 2, padding: EdgeInsets.zero);
          final list = snap.data!;
          if (list.isEmpty) {
            return const EmptyState(icon: Icons.apartment, title: 'No matches', message: 'Check the spelling, or try another state or region.', compact: true);
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final i in list)
              _tile(
                i.s('name'),
                [i.so('city'), i.so('region'), i.so('country')].whereType<String>().where((x) => x.isNotEmpty).join(', '),
                () => widget.onPicked(i),
                leading: Avatar(person: false, name: i.s('shortName', i.s('name')), color: i['onSolvio'] == false ? context.colors.outline : context.colors.primary),
                badge: i['onSolvio'] == false
                    ? const StatusBadge('Not on Solvio yet', dense: true)
                    : const StatusBadge('On Solvio', tone: Tone.success, dense: true, icon: Icons.check),
              ),
            if (list.length >= 500)
              Padding(
                padding: const EdgeInsets.all(Space.sm),
                child: Text('Showing the first 500. Search to find yours.', style: context.text.bodySmall, textAlign: TextAlign.center),
              ),
          ]);
        },
      );

  @override
  Widget build(BuildContext context) {
    final country = _country?.s('country');
    final String title;
    final String subtitle;
    if (_country == null) {
      title = 'Where do you study?';
      subtitle = 'Choose your country, then your state or region, then your institution.';
    } else if (_region == null) {
      title = country!;
      subtitle = 'Choose your state or region.';
    } else {
      title = _region!.isEmpty ? country! : _region!;
      subtitle = _region!.isEmpty ? 'Institutions in $country whose state isn\'t recorded.' : 'Choose your institution in $country.';
    }

    final List<Widget> body;
    if (_country == null) {
      body = [
        SearchField(hint: 'Or search by institution or city', onChanged: _search),
        const SizedBox(height: Space.md),
        if (_q.isNotEmpty)
          _institutions(_list)
        else
          FutureBuilder<List<Json>>(
            future: _directory,
            builder: (context, snap) {
              if (snap.hasError) {
                final e = snap.error;
                return ErrorState(error: e is ApiException && e.offline ? "Can't reach Solvio right now. Check your connection and try again." : e!, onRetry: _load, compact: true);
              }
              if (!snap.hasData) return const LoadingSkeleton(cards: 3, padding: EdgeInsets.zero);
              final countries = snap.data!;
              if (countries.isEmpty) {
                return const EmptyState(icon: Icons.public, title: 'No institutions yet', message: 'No institution has been set up on this server yet.', compact: true);
              }
              return Column(children: [
                for (final c in countries) _tile(c.s('country'), _count(c), () => _pickCountry(c), leading: const IconTile(Icons.public, size: 36)),
              ]);
            },
          ),
      ];
    } else if (_region == null) {
      final regions = _country!.l('regions');
      body = [
        for (final r in regions)
          _tile(r.s('region').isEmpty ? 'State not recorded' : r.s('region'), _count(r), () => _pickRegion(r.s('region')),
              leading: const IconTile(Icons.map_outlined, size: 36)),
      ];
    } else {
      body = [
        SearchField(
          hint: 'Search ${_region!.isEmpty ? country : _region}',
          onChanged: (v) {
            _within = v.trim();
            _loadRegion();
          },
        ),
        const SizedBox(height: Space.md),
        _institutions(_list),
      ];
    }

    return _Page(
      title: title,
      subtitle: subtitle,
      footer: Row(children: [
        TextButton.icon(onPressed: _up, icon: const Icon(Icons.arrow_back), label: Text(_country == null ? 'Back' : (_region == null ? 'Change country' : 'Change region'))),
        const Spacer(),
        if (_country == null)
          TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const _CreateInstitution())),
            child: const Text('Not listed?'),
          ),
      ]),
      children: body,
    );
  }
}

// ---- A real institution that hasn't set up Solvio yet ----------------------------------------------

class _NotOnSolvio extends StatelessWidget {
  const _NotOnSolvio({required this.institution});
  final Json institution;

  @override
  Widget build(BuildContext context) {
    final i = institution;
    final domains = _domains(i);
    return Scaffold(
      appBar: AppBar(),
      body: _Page(
        title: i.s('name'),
        subtitle: [i.so('region'), i.so('country')].whereType<String>().where((x) => x.isNotEmpty).join(', '),
        footer: Column(mainAxisSize: MainAxisSize.min, children: [
          PrimaryButton(
            label: 'I manage IT or administration here',
            icon: Icons.admin_panel_settings_outlined,
            tonal: true,
            onPressed: () async => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _CreateInstitution(claim: i))),
          ),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Back to the list')),
        ]),
        children: [
          AppCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const IconTile(Icons.hourglass_empty),
              const SizedBox(height: Space.md),
              Text('Not on Solvio yet', style: context.text.titleMedium),
              const SizedBox(height: Space.xs),
              Text(
                'Your timetable, marks and campus map come from your institution, so it has to set Solvio up first and add you. '
                'Until then there\'s nothing to sign in to. You can tell your IT office or registrar about Solvio.',
                style: context.text.bodyMedium,
              ),
              if (domains.isNotEmpty) ...[
                const SizedBox(height: Space.md),
                Text('When it\'s set up, you\'ll sign in with your ${_domainText(domains)} email.', style: context.text.bodySmall),
              ],
            ]),
          ),
          const SizedBox(height: Space.md),
          AppCard(
            child: Row(children: [
              Icon(Icons.lock_person_outlined, color: context.tones.accent),
              const SizedBox(width: Space.md),
              Expanded(
                child: Text('Meanwhile, you can use Solvio for personal use: your own courses, marks and attendance.', style: context.text.bodySmall),
              ),
            ]),
          ),
        ],
      ),
    );
  }
}

// ---- Institution sign-in ----------------------------------------------------------------------

List<String> _domains(Json inst) => ((inst['emailDomains'] as List?) ?? const []).map((e) => '$e'.toLowerCase()).toList();

bool _domainOk(String email, List<String> domains) {
  if (domains.isEmpty) return true;
  final at = email.lastIndexOf('@');
  if (at < 0) return false;
  final d = email.substring(at + 1).toLowerCase().trim();
  return domains.any((x) => d == x || d.endsWith('.$x'));
}

String _domainText(List<String> domains) => domains.map((d) => '@$d').join(' or ');

class _Account extends ConsumerStatefulWidget {
  const _Account({required this.institution, required this.onBack, required this.onDone});
  final Json institution;
  final VoidCallback onBack, onDone;

  @override
  ConsumerState<_Account> createState() => _AccountState();
}

class _AccountState extends ConsumerState<_Account> {
  bool _create = false;
  Role _role = Role.student;
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _id = TextEditingController(); // email or student/staff ID, depending on the institution
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  final _dept = TextEditingController();
  final _member = TextEditingController();
  int _year = 1;
  bool _obscure = true;

  bool get _byId => widget.institution.s('loginWith', 'email') == 'memberId';
  List<String> get _allowed => _domains(widget.institution);

  @override
  void dispose() {
    for (final c in [_name, _id, _email, _password, _code, _dept, _member]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    final s = ref.read(sessionProvider.notifier);
    final ok = await guard(context, () async {
      if (_create) {
        await s.register({
          'institutionId': widget.institution.s('id'),
          'role': _role.name,
          'name': _name.text.trim(),
          'email': _email.text.trim(),
          'password': _password.text,
          'joinCode': _code.text.trim().isEmpty ? null : _code.text.trim(),
          'department': _dept.text.trim().isEmpty ? null : _dept.text.trim(),
          'memberNumber': _member.text.trim().isEmpty ? null : _member.text.trim(),
          if (_role == Role.student) 'year': _year,
          if (_role == Role.student) 'semester': _year * 2 - 1,
        });
      } else {
        final done = await s.login(institutionId: widget.institution.s('id'), identifier: _id.text, password: _password.text);
        if (!done && mounted) {
          // 2-step sign-in: password was right, now the code from their authenticator app.
          final code = await _askCode();
          if (code == null) throw const ApiException(0, 'Sign-in cancelled.');
          await s.login(institutionId: widget.institution.s('id'), identifier: _id.text, password: _password.text, code: code);
        }
      }
    });
    if (ok && mounted) widget.onDone();
  }

  Future<String?> _askCode() {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.phonelink_lock_outlined),
        title: const Text('Enter your code'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Open your authenticator app and enter the 6-digit code for Solvio.'),
          const SizedBox(height: Space.md),
          TextField(
            controller: c,
            autofocus: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            autofillHints: const [AutofillHints.oneTimeCode],
            decoration: const InputDecoration(labelText: 'Code', counterText: ''),
            onSubmitted: (v) => Navigator.pop(ctx, v),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Sign in')),
        ],
      ),
    );
  }

  String? _emailRule(String? v) {
    final e = (v ?? '').trim();
    if (!e.contains('@')) return 'Enter a valid email';
    if (!_domainOk(e, _allowed)) return 'Use your institution email (${_domainText(_allowed)})';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final inst = widget.institution;
    final needsStudentCode = inst['openStudentSignup'] == false;
    final allowed = _allowed;
    final passwordField = TextFormField(
      controller: _password,
      obscureText: _obscure,
      autofillHints: [_create ? AutofillHints.newPassword : AutofillHints.password],
      decoration: InputDecoration(
        labelText: 'Password',
        helperText: _create ? 'At least 8 characters' : null,
        suffixIcon: IconButton(
          tooltip: _obscure ? 'Show password' : 'Hide password',
          icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
          onPressed: () => setState(() => _obscure = !_obscure),
        ),
      ),
      validator: (v) => _create && (v ?? '').length < 8 ? 'Use at least 8 characters' : ((v ?? '').isEmpty ? 'Enter your password' : null),
      onFieldSubmitted: (_) => _submit(),
    );

    return Form(
      key: _form,
      child: _Page(
        title: _create ? 'Create your account' : 'Sign in',
        subtitle: inst.s('name'),
        footer: Column(mainAxisSize: MainAxisSize.min, children: [
          PrimaryButton(label: _create ? 'Create account' : 'Sign in', onPressed: _submit),
          const SizedBox(height: Space.sm),
          Row(children: [
            TextButton(onPressed: widget.onBack, child: const Text('Change institution')),
            const Spacer(),
            TextButton(
              onPressed: () => setState(() => _create = !_create),
              child: Text(_create ? 'I have an account' : 'I have a join code'),
            ),
          ]),
        ]),
        children: [
          AppCard(
            padding: const EdgeInsets.all(Space.md),
            child: Row(children: [
              Icon(Icons.info_outline, color: context.colors.primary),
              const SizedBox(width: Space.md),
              Expanded(
                child: Text(
                  _create
                      ? 'Most institutions create your account for you. Use this only if you were given a join code${allowed.isEmpty ? '' : ', with your ${_domainText(allowed)} email'}.'
                      : _byId
                          ? 'Sign in with the student or staff ID and password your institution gave you.'
                          : allowed.isEmpty
                              ? 'Sign in with the email and password your institution gave you.'
                              : 'Sign in with your ${_domainText(allowed)} email and the password your institution gave you.',
                  style: context.text.bodySmall,
                ),
              ),
            ]),
          ),
          const SizedBox(height: Space.lg),
          if (!_create) ...[
            TextFormField(
              controller: _id,
              decoration: InputDecoration(
                labelText: _byId ? 'Student or staff ID' : 'Institution email',
                hintText: _byId ? null : (allowed.isEmpty ? null : 'you@${allowed.first}'),
                helperText: _byId ? 'Administrators can use their email.' : null,
              ),
              keyboardType: _byId ? TextInputType.text : TextInputType.emailAddress,
              autofillHints: [_byId ? AutofillHints.username : AutofillHints.email],
              validator: (v) => (v ?? '').trim().isEmpty ? (_byId ? 'Enter your ID' : 'Enter your email') : null,
            ),
            const SizedBox(height: Space.md),
            passwordField,
          ] else ...[
            SegmentedButton<Role>(
              segments: const [
                ButtonSegment(value: Role.student, label: Text('Student'), icon: Icon(Icons.school_outlined)),
                ButtonSegment(value: Role.teacher, label: Text('Teacher'), icon: Icon(Icons.co_present_outlined)),
              ],
              selected: {_role},
              onSelectionChanged: (v) => setState(() => _role = v.first),
            ),
            const SizedBox(height: Space.lg),
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Full name'),
              textCapitalization: TextCapitalization.words,
              validator: (v) => (v ?? '').trim().length < 2 ? 'Enter your name' : null,
            ),
            const SizedBox(height: Space.md),
            TextFormField(
              controller: _email,
              decoration: InputDecoration(labelText: 'Institution email', hintText: allowed.isEmpty ? null : 'you@${allowed.first}'),
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              validator: _emailRule,
            ),
            const SizedBox(height: Space.md),
            passwordField,
            const SizedBox(height: Space.md),
            TextFormField(
              controller: _member,
              decoration: InputDecoration(
                labelText: '${_role == Role.student ? 'Student' : 'Staff'} ID${_byId ? '' : ' (optional)'}',
                helperText: _byId ? 'You\'ll sign in with this.' : 'Only you can see it, and it\'s always shown masked.',
              ),
              validator: (v) => _byId && (v ?? '').trim().isEmpty ? 'Your institution signs people in by ID' : null,
            ),
            const SizedBox(height: Space.md),
            TextFormField(controller: _dept, decoration: const InputDecoration(labelText: 'Department (optional)')),
            if (_role == Role.student) ...[
              const SizedBox(height: Space.md),
              DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue: _year,
                decoration: const InputDecoration(labelText: 'Year of study'),
                items: [for (var y = 1; y <= 6; y++) DropdownMenuItem(value: y, child: Text('Year $y', overflow: TextOverflow.ellipsis))],
                onChanged: (v) => setState(() => _year = v ?? 1),
              ),
            ],
            if (_role == Role.teacher || needsStudentCode) ...[
              const SizedBox(height: Space.md),
              TextFormField(
                controller: _code,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: _role == Role.teacher ? 'Teacher join code' : 'Student join code',
                  helperText: 'Your administrator gives you this. It keeps the staff space for staff only.',
                ),
                validator: (v) => (v ?? '').trim().isEmpty ? 'A join code is needed' : null,
              ),
            ],
          ],
        ],
      ),
    );
  }
}

// ---- Personal sign-in ---------------------------------------------------------------------------

class _PersonalAccount extends ConsumerStatefulWidget {
  const _PersonalAccount({required this.onBack, required this.onDone});
  final VoidCallback onBack, onDone;

  @override
  ConsumerState<_PersonalAccount> createState() => _PersonalAccountState();
}

class _PersonalAccountState extends ConsumerState<_PersonalAccount> {
  bool _create = false;
  bool _obscure = true;
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    for (final c in [_name, _email, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<String> _timezone() async {
    try {
      return await FlutterTimezone.getLocalTimezone();
    } catch (_) {
      return 'UTC';
    }
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    final s = ref.read(sessionProvider.notifier);
    final ok = await guard(context, () async {
      if (_create) {
        await s.registerPersonal({'name': _name.text.trim(), 'email': _email.text.trim(), 'password': _password.text, 'timezone': await _timezone()});
      } else {
        await s.loginPersonal(email: _email.text, password: _password.text);
      }
    });
    if (ok && mounted) widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _form,
      child: _Page(
        title: _create ? 'Create a personal account' : 'Personal sign-in',
        subtitle: 'Any email works — your college one or your own.',
        footer: Column(mainAxisSize: MainAxisSize.min, children: [
          PrimaryButton(label: _create ? 'Create account' : 'Sign in', onPressed: _submit),
          const SizedBox(height: Space.sm),
          Row(children: [
            TextButton(onPressed: widget.onBack, child: const Text('Back')),
            const Spacer(),
            TextButton(
              onPressed: () => setState(() => _create = !_create),
              child: Text(_create ? 'I have an account' : 'New here? Create one'),
            ),
          ]),
        ]),
        children: [
          AppCard(
            padding: const EdgeInsets.all(Space.md),
            child: Row(children: [
              Icon(Icons.lock_person_outlined, color: context.tones.accent),
              const SizedBox(width: Space.md),
              Expanded(
                child: Text(
                  'This is separate from any institution account, even with the same email. Nothing you add here is shared with a college, and nothing a college publishes shows up here.',
                  style: context.text.bodySmall,
                ),
              ),
            ]),
          ),
          const SizedBox(height: Space.lg),
          if (_create) ...[
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Your name'),
              textCapitalization: TextCapitalization.words,
              validator: (v) => (v ?? '').trim().length < 2 ? 'Enter your name' : null,
            ),
            const SizedBox(height: Space.md),
          ],
          TextFormField(
            controller: _email,
            decoration: const InputDecoration(labelText: 'Email'),
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            validator: (v) => (v ?? '').contains('@') ? null : 'Enter a valid email',
          ),
          const SizedBox(height: Space.md),
          TextFormField(
            controller: _password,
            obscureText: _obscure,
            autofillHints: [_create ? AutofillHints.newPassword : AutofillHints.password],
            decoration: InputDecoration(
              labelText: 'Password',
              helperText: _create ? 'At least 8 characters' : null,
              suffixIcon: IconButton(
                tooltip: _obscure ? 'Show password' : 'Hide password',
                icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
            validator: (v) => _create && (v ?? '').length < 8 ? 'Use at least 8 characters' : ((v ?? '').isEmpty ? 'Enter your password' : null),
            onFieldSubmitted: (_) => _submit(),
          ),
        ],
      ),
    );
  }
}

// ---- First sign-in with a temporary password ------------------------------------------------------

/// Accounts an administrator creates start with a temporary password; the person sets their own
/// before anything else opens.
class SetPasswordScreen extends ConsumerStatefulWidget {
  const SetPasswordScreen({super.key});

  @override
  ConsumerState<SetPasswordScreen> createState() => _SetPasswordScreenState();
}

class _SetPasswordScreenState extends ConsumerState<SetPasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _again = TextEditingController();

  @override
  void dispose() {
    for (final c in [_current, _next, _again]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    await guard(context, () async {
      final res = await ref.read(apiProvider).post('/auth/change-password', {'currentPassword': _current.text, 'newPassword': _next.text}) as Json;
      ref.read(sessionProvider.notifier).replaceSession(res);
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    return Scaffold(
      body: SafeArea(
        child: Form(
          key: _form,
          child: _Page(
            title: 'Choose your password',
            subtitle: 'Welcome${s == null ? '' : ', ${s.firstName}'}. ${s?.institutionName ?? 'Your institution'} set up your account with a temporary password. Pick your own to continue.',
            footer: Column(mainAxisSize: MainAxisSize.min, children: [
              PrimaryButton(label: 'Save and continue', onPressed: _save),
              TextButton(onPressed: () => signOutWithLoader(context, ref), child: const Text('Sign out')),
            ]),
            children: [
              TextFormField(
                controller: _current,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Temporary password'),
                validator: (v) => (v ?? '').isEmpty ? 'Enter the password you were given' : null,
              ),
              const SizedBox(height: Space.md),
              TextFormField(
                controller: _next,
                obscureText: true,
                autofillHints: const [AutofillHints.newPassword],
                decoration: const InputDecoration(labelText: 'New password', helperText: 'At least 8 characters'),
                validator: (v) => (v ?? '').length < 8 ? 'Use at least 8 characters' : (v == _current.text ? 'Pick something different' : null),
              ),
              const SizedBox(height: Space.md),
              TextFormField(
                controller: _again,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'New password again'),
                validator: (v) => v != _next.text ? 'The two don\'t match' : null,
                onFieldSubmitted: (_) => _save(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---- Email verification -------------------------------------------------------------------------

/// A new account opens nothing until the person types the 6-digit code emailed to them, which proves the
/// address is theirs.
class VerifyEmailScreen extends ConsumerStatefulWidget {
  const VerifyEmailScreen({super.key});

  @override
  ConsumerState<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends ConsumerState<VerifyEmailScreen> {
  final _code = TextEditingController();
  Timer? _tick;
  int _wait = 45;

  @override
  void initState() {
    super.initState();
    _countdown();
  }

  void _countdown() {
    _tick?.cancel();
    setState(() => _wait = 45);
    _tick = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _wait--);
      if (_wait <= 0) t.cancel();
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _code.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    final code = _code.text.replaceAll(RegExp(r'\s'), '');
    if (!RegExp(r'^\d{6}$').hasMatch(code)) return toast(context, 'Enter the 6-digit code from the email.');
    await guard(context, () async {
      final me = await ref.read(apiProvider).post('/auth/verify-email', {'code': code});
      ref.read(sessionProvider.notifier).replaceUser((me as Map).cast<String, dynamic>());
    }, success: 'Email verified. Welcome to Solvio!');
  }

  Future<void> _resend() async {
    final ok = await guard(context, () => ref.read(apiProvider).post('/auth/verify-email/resend'), success: 'A new code is on its way.');
    if (ok && mounted) {
      _code.clear();
      _countdown();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    final email = s?.user.s('email') ?? 'your email';
    return Scaffold(
      body: SafeArea(
        child: _Page(
          title: 'Check your email',
          subtitle: 'We sent a 6-digit code to $email. Enter it to finish creating your account. It works for 10 minutes.',
          footer: Column(mainAxisSize: MainAxisSize.min, children: [
            PrimaryButton(label: 'Verify', icon: Icons.verified_outlined, onPressed: _verify),
            const SizedBox(height: Space.sm),
            Row(children: [
              TextButton(
                onPressed: () => signOutWithLoader(context, ref, label: 'Going back…'),
                child: const Text('Use a different email'),
              ),
              const Spacer(),
              TextButton(
                onPressed: _wait > 0 ? null : _resend,
                child: Text(_wait > 0 ? 'Resend in ${_wait}s' : 'Send a new code'),
              ),
            ]),
          ]),
          children: [
            TextField(
              controller: _code,
              autofocus: true,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              maxLength: 6,
              autofillHints: const [AutofillHints.oneTimeCode],
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: context.text.headlineMedium?.copyWith(letterSpacing: 12, fontWeight: FontWeight.w700),
              decoration: const InputDecoration(hintText: '••••••', counterText: '', labelText: 'Code'),
              onChanged: (v) {
                if (v.length == 6) _verify();
              },
            ),
            const SizedBox(height: Space.md),
            Text('Can\'t find it? Check your spam or promotions folder. The email comes from Solvio.',
                style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

// ---- Accessibility ------------------------------------------------------------------------------

class _Access extends ConsumerWidget {
  const _Access({required this.onNext});
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    void set(AppSettings Function(AppSettings) f) => ref.read(settingsProvider.notifier).update(f);
    return _Page(
      title: 'How do you get around?',
      subtitle: 'Routes adapt to this. You can change it any time in Settings.',
      footer: PrimaryButton(label: 'Continue', onPressed: () async => onNext()),
      children: [
        _Toggle(Icons.accessible, 'Step-free routes only', 'Never route me over stairs.', s.avoidStairs, (v) => set((x) => x.copyWith(avoidStairs: v))),
        _Toggle(Icons.elevator_outlined, 'Prefer lifts', 'Use a lift even when the stairs are a little quicker.', s.preferElevators,
            (v) => set((x) => x.copyWith(preferElevators: v))),
        _Toggle(Icons.landscape_outlined, 'Avoid steep slopes', 'Skip ramps and paths that are hard going.', s.avoidSteep, (v) => set((x) => x.copyWith(avoidSteep: v))),
        _Toggle(Icons.wc, 'Accessible restrooms', 'Only suggest restrooms with step-free access.', s.needsAccessibleRestroom,
            (v) => set((x) => x.copyWith(needsAccessibleRestroom: v))),
        const SizedBox(height: Space.md),
        Text('Walking pace', style: context.text.titleSmall),
        Slider(
          value: s.walkingMetersPerMinute.toDouble(),
          min: 40,
          max: 100,
          divisions: 6,
          label: s.walkingMetersPerMinute < 60 ? 'Relaxed' : (s.walkingMetersPerMinute > 85 ? 'Brisk' : 'Average'),
          onChanged: (v) => set((x) => x.copyWith(walkingMetersPerMinute: v.round())),
        ),
        const SizedBox(height: Space.md),
        Text('Text size', style: context.text.titleSmall),
        Slider(
          value: s.textScale,
          min: 0.9,
          max: 1.4,
          divisions: 5,
          label: '${(s.textScale * 100).round()}%',
          onChanged: (v) => set((x) => x.copyWith(textScale: v)),
        ),
        _Toggle(Icons.motion_photos_off_outlined, 'Reduce motion', 'Fewer animations.', s.reduceMotion, (v) => set((x) => x.copyWith(reduceMotion: v))),
        _Toggle(Icons.contrast, 'High contrast', 'Stronger colours and outlines.', s.highContrast, (v) => set((x) => x.copyWith(highContrast: v))),
        _Toggle(Icons.touch_app_outlined, 'Larger touch targets', 'Bigger buttons and rows.', s.largeTargets, (v) => set((x) => x.copyWith(largeTargets: v))),
      ],
    );
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle(this.icon, this.title, this.subtitle, this.value, this.onChanged);
  final IconData icon;
  final String title, subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Bleed(child: SwitchListTile(
        contentPadding: tileInset,
        secondary: Icon(icon),
        title: Text(title),
        subtitle: Text(subtitle),
        value: value,
        onChanged: onChanged,
      ));
}

// ---- Permissions --------------------------------------------------------------------------------

class _Permissions extends ConsumerWidget {
  const _Permissions({required this.onNext});
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final personal = ref.watch(sessionProvider)?.isPersonal ?? false;
    Widget item(IconData i, String t, String why) => Padding(
          padding: const EdgeInsets.only(bottom: Space.lg),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            IconTile(i),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t, style: context.text.titleSmall),
                const SizedBox(height: 2),
                Text(why, style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant)),
              ]),
            ),
          ]),
        );
    return _Page(
      title: 'What we ask for, and why',
      subtitle: 'Nothing is requested until you use the feature that needs it.',
      footer: Column(mainAxisSize: MainAxisSize.min, children: [
        PrimaryButton(
          label: 'Allow reminders',
          icon: Icons.notifications_active_outlined,
          onPressed: () async {
            await ref.read(remindersProvider).requestPermission();
            ref.read(settingsProvider.notifier).update((x) => x.copyWith(classReminders: true, deadlineReminders: true));
            onNext();
          },
        ),
        TextButton(
          onPressed: () {
            ref.read(settingsProvider.notifier).update((x) => x.copyWith(classReminders: false, deadlineReminders: false));
            onNext();
          },
          child: const Text('Not now'),
        ),
      ]),
      children: [
        item(Icons.notifications_outlined, 'Notifications',
            'A heads-up ${s.reminderBufferMinutes} minutes before class, and a day before something is due. Scheduled on your phone — nothing extra is sent anywhere.'),
        if (!personal)
          item(Icons.qr_code_scanner, 'Camera — only when you scan',
              'Indoors, GPS can\'t tell floors apart. Scanning a QR sign by a lift or entrance pins your exact spot. The camera is never used otherwise.'),
        item(Icons.folder_outlined, 'Files — only when you upload',
            personal ? 'For your private file locker. You choose each file.' : 'For your file locker and sharing in study groups. You choose each file.'),
        if (!personal)
          item(Icons.groups_outlined, 'Anonymous busyness (optional)',
              'If you allow it, "I\'m in the library" counts towards the crowd map without your name. Off by default; change it in Settings.'),
      ],
    );
  }
}

// ---- Tour -----------------------------------------------------------------------------------

class _Tour extends ConsumerStatefulWidget {
  const _Tour({required this.onDone});
  final VoidCallback onDone;

  @override
  ConsumerState<_Tour> createState() => _TourState();
}

class _TourState extends ConsumerState<_Tour> {
  final _pc = PageController();
  int _i = 0;

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    final teacher = s?.isTeacher ?? false;
    final pages = (s?.isPersonal ?? false)
        ? [
            (Icons.wb_sunny_outlined, 'Today', 'Today\'s classes, with one tap to mark yourself present or absent, and what\'s coming up.'),
            (Icons.insights_outlined, 'Academics', 'Add your courses and marks. Grades, GPA and attendance are worked out using your own grading rules.'),
            (Icons.event_note_outlined, 'Planner', 'Your weekly classes and your own tasks in one calendar, with reminders before class.'),
            (Icons.handyman_outlined, 'Tools', 'Notes, a private file locker, a focus timer and habits. All of it stays in your personal space.'),
          ]
        : [
      (Icons.wb_sunny_outlined, 'Today', teacher
          ? 'Your classes, attendance still to take, and students who might need a nudge.'
          : 'Your next class with the way there, what\'s due, and how your attendance is holding up.'),
      (Icons.map_outlined, 'The map', 'Search a room or tap a place. Pick fastest, step-free or indoor routes, then follow along step by step. Scan a QR sign to fix your position.'),
      (teacher ? Icons.co_present_outlined : Icons.insights_outlined, teacher ? 'Classes' : 'Academics', teacher
          ? 'Take attendance, enter marks, post coursework and announce room changes — students are told automatically.'
          : 'Your CGPA, credits and grades, plus a what-if planner for attendance and the marks you need.'),
      (Icons.search, 'Search anything', 'Typos are fine. Try "libary", "nearest toilet" or "my next class".'),
          ];
    return Column(children: [
      Expanded(
        child: PageView(
          controller: _pc,
          onPageChanged: (i) => setState(() => _i = i),
          children: [
            for (final p in pages)
              Padding(
                padding: const EdgeInsets.all(Space.xl),
                child: Readable(
                  maxWidth: 460,
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Container(
                      width: 120,
                      height: 120,
                      decoration: BoxDecoration(color: context.colors.primary.withValues(alpha: 0.08), shape: BoxShape.circle),
                      child: Icon(p.$1, size: 52, color: context.colors.primary),
                    ),
                    const SizedBox(height: Space.xl),
                    Text(p.$2, style: context.text.headlineSmall),
                    const SizedBox(height: Space.md),
                    Text(p.$3, textAlign: TextAlign.center, style: context.text.bodyLarge?.copyWith(color: context.colors.onSurfaceVariant)),
                  ]),
                ),
              ),
          ],
        ),
      ),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        for (var i = 0; i < pages.length; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            margin: const EdgeInsets.all(4),
            width: i == _i ? 22 : 8,
            height: 8,
            decoration: BoxDecoration(color: i == _i ? context.colors.primary : context.colors.outlineVariant, borderRadius: BorderRadius.circular(4)),
          ),
      ]),
      Padding(
        padding: const EdgeInsets.all(Space.lg),
        child: Readable(
          maxWidth: 520,
          child: Row(children: [
            TextButton(onPressed: widget.onDone, child: const Text('Skip')),
            const Spacer(),
            FilledButton(
              onPressed: () => _i == pages.length - 1
                  ? widget.onDone()
                  : _pc.nextPage(duration: motion(context, ref, 300), curve: Curves.easeOutCubic),
              child: Text(_i == pages.length - 1 ? 'Start using Solvio' : 'Next'),
            ),
          ]),
        ),
      ),
    ]);
  }
}

// ---- Create institution ---------------------------------------------------------------------------

class _CreateInstitution extends ConsumerStatefulWidget {
  const _CreateInstitution({this.claim});

  /// A real, listed institution being set up by its own administrator.
  final Json? claim;

  @override
  ConsumerState<_CreateInstitution> createState() => _CreateInstitutionState();
}

class _CreateInstitutionState extends ConsumerState<_CreateInstitution> {
  final _form = GlobalKey<FormState>();
  String _loginWith = 'email';
  String? _kind;
  double? _maxPoints;
  bool? _openSignup;
  DateTime? _termStart, _termEnd;
  double _radius = 700;
  bool _locating = false;
  static const _kinds = ['University', 'College', 'Institute', 'Polytechnic', 'School', 'Academy', 'Other'];
  final _c = {
    for (final k in [
      'name', 'shortName', 'city', 'region', 'country', 'address', 'website', 'latitude', 'longitude', 'emailDomains', 'timezone',
      'adminName', 'adminEmail', 'adminPassword', 'adminPassword2', 'termName', 'attendanceTarget', 'degreeCredits',
    ])
      k: TextEditingController()
  };

  @override
  void initState() {
    super.initState();
    FlutterTimezone.getLocalTimezone().then((tz) {
      if (mounted && _c['timezone']!.text.isEmpty) _c['timezone']!.text = tz;
    }).catchError((_) {});
    final claim = widget.claim;
    if (claim != null) {
      _c['name']!.text = claim.s('name');
      _c['country']!.text = claim.s('country');
      _c['region']!.text = claim.s('region');
      _c['city']!.text = claim.s('city');
      _c['website']!.text = claim.s('website');
      if (claim['latitude'] is num) _c['latitude']!.text = (claim['latitude'] as num).toStringAsFixed(6);
      if (claim['longitude'] is num) _c['longitude']!.text = (claim['longitude'] as num).toStringAsFixed(6);
      _c['emailDomains']!.text = _domains(claim).join(', ');
      _kind = 'University';
    }
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  String? _req(String? v) => (v ?? '').trim().isEmpty ? 'Required' : null;

  Widget _f(String k, String label,
          {bool obscure = false, String? helper, TextInputType? keyboard, String? Function(String?)? validator, Iterable<String>? autofill}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: Space.md),
        child: TextFormField(
          controller: _c[k],
          obscureText: obscure,
          keyboardType: keyboard,
          autofillHints: autofill,
          decoration: InputDecoration(labelText: label, helperText: helper, helperMaxLines: 3),
          validator: (v) => _req(v) ?? validator?.call(v),
        ),
      );

  Widget _section(String title, String subtitle) => Padding(
        padding: const EdgeInsets.only(top: Space.lg, bottom: Space.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: context.text.titleMedium),
          const SizedBox(height: 2),
          Text(subtitle, style: context.text.bodySmall?.copyWith(color: context.tones.muted)),
        ]),
      );

  /// A choice that must be made (no default), shown with an error under it if skipped.
  Widget _choice<T>(String label, T? value, List<(T, String)> options, ValueChanged<T> onPick) => FormField<T>(
        validator: (_) => value == null ? 'Choose one' : null,
        builder: (state) => Padding(
          padding: const EdgeInsets.only(bottom: Space.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: context.text.labelLarge),
            const SizedBox(height: Space.xs),
            Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
              for (final (v, text) in options)
                ChoiceChip(
                  label: Text(text),
                  selected: value == v,
                  onSelected: (_) {
                    onPick(v);
                    state.didChange(v);
                  },
                ),
            ]),
            if (state.hasError)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(state.errorText!, style: context.text.bodySmall?.copyWith(color: context.colors.error)),
              ),
          ]),
        ),
      );

  Widget _date(String label, DateTime? value, ValueChanged<DateTime> onPick) => FormField<DateTime>(
        validator: (_) => value == null
            ? 'Required'
            : (label.contains('ends') && _termStart != null && !value.isAfter(_termStart!) ? 'Must be after the start' : null),
        builder: (state) => Padding(
          padding: const EdgeInsets.only(bottom: Space.md),
          child: InkWell(
            borderRadius: BorderRadius.circular(Radii.sm),
            onTap: () async {
              final now = DateTime.now();
              final d = await showDatePicker(
                context: context,
                initialDate: value ?? _termStart ?? now,
                firstDate: DateTime(now.year - 2),
                lastDate: DateTime(now.year + 3),
              );
              if (d != null) {
                onPick(d);
                state.didChange(d);
              }
            },
            child: InputDecorator(
              decoration: InputDecoration(labelText: label, errorText: state.errorText, suffixIcon: const Icon(Icons.event_outlined)),
              child: Text(value == null ? 'Pick a date' : Fmt.dayLong(value)),
            ),
          ),
        ),
      );

  Future<void> _useMyLocation() async {
    setState(() => _locating = true);
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        if (mounted) toast(context, 'Location permission is off. Enter the coordinates instead.');
        return;
      }
      final p = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.best))
          .timeout(const Duration(seconds: 20));
      _c['latitude']!.text = p.latitude.toStringAsFixed(6);
      _c['longitude']!.text = p.longitude.toStringAsFixed(6);
      if (mounted) toast(context, 'Location set (±${p.accuracy.round()} m)');
    } catch (_) {
      if (mounted) toast(context, "Couldn't get your location. Enter the coordinates instead.");
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  String? _coord(String? v, double limit) {
    final d = double.tryParse((v ?? '').trim());
    if (d == null) return 'A number, e.g. ${limit == 90 ? '12.991600' : '80.233600'}';
    if (d.abs() > limit) return 'Must be between -$limit and $limit';
    return null;
  }

  String _iso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final listed = widget.claim != null;
    return Scaffold(
      appBar: AppBar(title: Text(listed ? 'Set up ${widget.claim!.s('name')}' : 'Add an institution')),
      body: Form(
        key: _form,
        child: ListView(padding: Space.page, children: [
          Readable(
            maxWidth: 560,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                listed
                    ? "We've filled in what the public record says. Check every detail and complete the rest: all of it is needed."
                    : "Your institution isn't in our list yet, so every detail comes from you. All of it is needed, so students get the same complete Solvio as everyone else.",
                style: context.text.bodyMedium,
              ),
              _section('The institution', 'As it appears on official documents.'),
              _choice<String>('Type', _kind, [for (final k in _kinds) (k, k)], (v) => setState(() => _kind = v)),
              _f('name', 'Full official name'),
              _f('shortName', 'Short name', helper: 'What students call it, e.g. IITM, UCL'),
              _f('website', 'Official website', keyboard: TextInputType.url, helper: 'e.g. https://www.example.edu',
                  validator: (v) => RegExp(r'^(https?://)?[a-z0-9-]+(\.[a-z0-9-]+)+(/\S*)?$', caseSensitive: false).hasMatch(v!.trim()) ? null : "That doesn't look like a web address"),
              _section('Where it is', 'Students find you by country, then state, then name.'),
              _f('country', 'Country'),
              _f('region', 'State, province or region'),
              _f('city', 'City'),
              _f('address', 'Street address', helper: 'Main entrance or administration building'),
              _f('timezone', 'Time zone', helper: 'IANA name, e.g. Europe/London, America/Chicago, Asia/Kolkata',
                  validator: (v) => v!.contains('/') || v.trim() == 'UTC' ? null : 'Use a name like Asia/Kolkata'),
              _section('Campus location and map', 'The centre of the campus. Solvio loads its paths, buildings and doors from OpenStreetMap around it.'),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: _f('latitude', 'Latitude', keyboard: const TextInputType.numberWithOptions(decimal: true, signed: true), validator: (v) => _coord(v, 90))),
                const SizedBox(width: Space.md),
                Expanded(child: _f('longitude', 'Longitude', keyboard: const TextInputType.numberWithOptions(decimal: true, signed: true), validator: (v) => _coord(v, 180))),
              ]),
              OutlinedButton.icon(
                onPressed: _locating ? null : _useMyLocation,
                icon: _locating ? const BookLoader(size: 20) : const Icon(Icons.my_location),
                label: const Text("Use where I'm standing (on campus)"),
              ),
              const SizedBox(height: Space.md),
              Text('Campus size: about ${_radius.round()} m from the centre', style: context.text.labelLarge),
              Slider(value: _radius, min: 200, max: 2500, divisions: 23, label: '${_radius.round()} m', onChanged: (v) => setState(() => _radius = v)),
              _section('How people sign in', 'Only these email addresses can join this institution.'),
              _choice<String>('Members sign in with', _loginWith, const [('email', 'Institution email'), ('memberId', 'Student / staff ID')],
                  (v) => setState(() => _loginWith = v)),
              _f('emailDomains', 'Institution email domains', helper: 'Every domain your students and staff use, e.g. example.edu, students.example.edu'),
              _choice<bool>('Can students join with a join code?', _openSignup, const [(true, 'Yes, with the code'), (false, 'No, admins add them')],
                  (v) => setState(() => _openSignup = v)),
              _section('Academics', 'Used for grade, credit and attendance tracking.'),
              _choice<double>('Grading scale', _maxPoints, const [(4, '4-point (GPA)'), (5, '5-point'), (10, '10-point (CGPA)')],
                  (v) => setState(() => _maxPoints = v)),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: _f('attendanceTarget', 'Minimum attendance %', keyboard: TextInputType.number, validator: (v) {
                    final d = double.tryParse(v!.trim());
                    return d == null || d < 0 || d > 100 ? '0 to 100' : null;
                  }),
                ),
                const SizedBox(width: Space.md),
                Expanded(
                  child: _f('degreeCredits', 'Credits for a degree', keyboard: TextInputType.number, validator: (v) {
                    final d = double.tryParse(v!.trim());
                    return d == null || d < 1 || d > 1000 ? '1 to 1000' : null;
                  }),
                ),
              ]),
              _f('termName', 'Current term', helper: 'e.g. Autumn 2026'),
              _date('Term starts', _termStart, (d) => setState(() => _termStart = d)),
              _date('Term ends', _termEnd, (d) => setState(() => _termEnd = d)),
              _section('You, the first administrator', 'Use your official email on one of the domains above.'),
              _f('adminName', 'Your full name', autofill: const [AutofillHints.name]),
              _f('adminEmail', 'Your official email', keyboard: TextInputType.emailAddress, autofill: const [AutofillHints.email], validator: (v) {
                final at = v!.trim().lastIndexOf('@');
                if (at < 1) return 'An email address';
                final d = v.trim().substring(at + 1).toLowerCase();
                final ok = _c['emailDomains']!.text.split(RegExp(r'[,\s]+')).map((x) => x.trim().toLowerCase().replaceFirst('@', '')).where((x) => x.isNotEmpty)
                    .any((x) => d == x || d.endsWith('.$x'));
                return ok ? null : 'Must be on one of the institution\'s domains';
              }),
              _f('adminPassword', 'Password', obscure: true, helper: 'At least 8 characters', autofill: const [AutofillHints.newPassword],
                  validator: (v) => v!.length < 8 ? 'At least 8 characters' : null),
              _f('adminPassword2', 'Repeat password', obscure: true,
                  validator: (v) => v != _c['adminPassword']!.text ? "Passwords don't match" : null),
              const SizedBox(height: Space.md),
              PrimaryButton(
                label: listed ? 'Set up ${widget.claim!.s('name')}' : 'Create institution',
                onPressed: () async {
                  if (!_form.currentState!.validate()) {
                    toast(context, 'Some details are missing or need a fix. They are marked in red.');
                    return;
                  }
                  await guard(context, () async {
                    final api = ApiClient(baseUrl: ref.read(serverUrlProvider));
                    final res = await api.post('/institutions', {
                      for (final e in _c.entries)
                        if (!['adminPassword2', 'latitude', 'longitude', 'attendanceTarget', 'degreeCredits'].contains(e.key)) e.key: e.value.text.trim(),
                      'latitude': double.parse(_c['latitude']!.text.trim()),
                      'longitude': double.parse(_c['longitude']!.text.trim()),
                      'attendanceTarget': double.parse(_c['attendanceTarget']!.text.trim()),
                      'degreeCredits': double.parse(_c['degreeCredits']!.text.trim()),
                      'mapRadius': _radius.round(),
                      'kind': _kind,
                      'loginWith': _loginWith,
                      'maxGradePoints': _maxPoints,
                      'openStudentSignup': _openSignup,
                      'termStart': _iso(_termStart!),
                      'termEnd': _iso(_termEnd!),
                      if (listed) 'claimId': widget.claim!.s('id'),
                    }) as Json;
                    await ref.read(sessionProvider.notifier).adoptToken(res.s('token'));
                    if (!context.mounted) return;
                    await showDialog<void>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text("You're set up"),
                        content: Text('Share these join codes:\n\nStudents: ${res.m('institution').s('studentJoinCode')}\nTeachers: ${res.m('institution').s('teacherJoinCode')}\n\n'
                            "Your campus map (paths, buildings and doors from OpenStreetMap) is loading now and will be ready in a minute. "
                            'You can check it, or load it again, under Manage → Map & lifts.'),
                        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Continue'))],
                      ),
                    );
                    if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
                  });
                },
              ),
              const SizedBox(height: Space.xl),
            ]),
          ),
        ]),
      ),
    );
  }
}
