import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'interactive.dart';
import 'membership.dart';
import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../map/campus_state.dart';
import '../map/graph.dart';
import '../shell/shell_state.dart';
import '../ui/components.dart';
import 'events_screen.dart';
import 'groups_screen.dart';

const _clubsPath = '/community/clubs';
const _clubCats = ['Technology', 'Arts', 'Sports', 'Music', 'Speaking', 'Science', 'Social', 'Culture', 'Other'];

class ClubsScreen extends StatelessWidget {
  const ClubsScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Clubs')), body: const ClubsView());
}

class ClubsView extends ConsumerStatefulWidget {
  const ClubsView({super.key});

  @override
  ConsumerState<ClubsView> createState() => _ClubsViewState();
}

class _ClubsViewState extends ConsumerState<ClubsView> {
  bool _recruiting = false;
  bool _mine = false;

  @override
  Widget build(BuildContext context) {
    final clubs = ref.watch(getJson(_clubsPath));
    final s = ref.watch(sessionProvider);
    if (s == null) return const SizedBox.shrink();
    return Scaffold(
      floatingActionButton: s.isAdmin
          ? null
          : FloatingActionButton.extended(heroTag: null, onPressed: () => editClub(context, ref), icon: const Icon(Icons.add), label: const Text('Start a club')),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(getJson(_clubsPath)),
        child: ListView(padding: Space.page.copyWith(bottom: 96), children: [
          Readable(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(spacing: Space.sm, children: [
                FilterChip(label: const Text('Recruiting'), selected: _recruiting, onSelected: (v) => setState(() => _recruiting = v)),
                FilterChip(label: const Text('My clubs'), selected: _mine, onSelected: (v) => setState(() => _mine = v)),
              ]),
              const SizedBox(height: Space.md),
              AsyncView(clubs, onRetry: () => ref.invalidate(getJson(_clubsPath)), builder: (raw) {
                final list = asJsonList(raw).where((c) => (!_recruiting || c.b('recruiting')) && (!_mine || c.s('status') == 'member')).toList();
                if (list.isEmpty) return const EmptyState(icon: Icons.diversity_3_outlined, title: 'No clubs match');
                return Column(children: [
                  for (final (i, c) in list.indexed)
                    StaggeredIn(
                      key: ValueKey(c.s('id')),
                      index: i,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: Space.md),
                        child: AppCard(
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ClubScreen(id: c.s('id')))),
                          child: Row(children: [
                            Avatar(name: c.s('name'), color: context.colors.secondary, size: 48, person: false),
                            const SizedBox(width: Space.md),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(c.s('name'), style: context.text.titleSmall),
                                Text('${c.s('category')} · ${c.i('memberCount')} member${c.i('memberCount') == 1 ? '' : 's'}', style: context.text.bodySmall),
                                if (c.so('meetingInfo') != null) Text(c.s('meetingInfo'), style: context.text.labelSmall),
                                if (c.b('canManage') && c.i('pendingCount') > 0)
                                  Padding(
                                    padding: const EdgeInsets.only(top: Space.xs),
                                    child: StatusBadge('${c.i('pendingCount')} waiting to join', tone: Tone.primary, icon: Icons.inbox_outlined, dense: true),
                                  ),
                              ]),
                            ),
                            const SizedBox(width: Space.sm),
                            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                              if (c.b('isLead'))
                                const StatusBadge('Lead', tone: Tone.primary, dense: true)
                              else if (c.s('status') == 'member')
                                const StatusBadge('Member', tone: Tone.success, dense: true)
                              else if (c.s('status') == 'pending')
                                const StatusBadge('Requested', tone: Tone.warning, dense: true)
                              else if (c.b('recruiting'))
                                const StatusBadge('Recruiting', tone: Tone.accent, dense: true),
                              if (c.s('joinMode') == 'approval' && c.s('status') == 'none')
                                const Padding(padding: EdgeInsets.only(top: 4), child: Icon(Icons.how_to_reg_outlined, size: 16)),
                            ]),
                          ]),
                        ),
                      ),
                    ),
                ]);
              }),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Everything about a club: what it does, when and where it meets, who leads it, its members,
/// upcoming events, how to join, and for the lead: requests, settings and member management.
class ClubScreen extends ConsumerWidget {
  const ClubScreen({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '$_clubsPath/$id';
    final refresh = [path, _clubsPath, '/community/groups'];
    final c = ref.watch(getJson(path));
    final s = ref.watch(sessionProvider);
    // Signing out: this screen is still fading away for a moment with no account.
    if (s == null) return const SizedBox.shrink();
    final d0 = c.valueOrNull is Map ? (c.value as Map).cast<String, dynamic>() : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(d0?.s('name') ?? 'Club'),
        actions: [
          if (d0 != null && d0.b('canManage'))
            IconButton(tooltip: 'Edit club', icon: const Icon(Icons.edit_outlined), onPressed: () => editClub(context, ref, existing: d0)),
        ],
      ),
      body: AsyncView(c, onRetry: () => ref.invalidate(getJson(path)), builder: (raw) {
        final d = (raw as Map).cast<String, dynamic>();
        final lead = d.mo('lead');
        final members = d.l('members');
        final manage = d.b('canManage');
        final status = d.s('status');
        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(getJson(path)),
          child: ListView(padding: Space.page.copyWith(bottom: Space.xxl), children: [
            Readable(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Avatar(name: d.s('name'), color: context.colors.secondary, size: 64, person: false),
                  const SizedBox(width: Space.lg),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(d.s('name'), style: context.text.headlineSmall),
                      Text('${d.s('category')} · ${d.i('memberCount')} member${d.i('memberCount') == 1 ? '' : 's'}', style: context.text.bodyMedium),
                      const SizedBox(height: Space.xs),
                      Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
                        StatusBadge(d.s('joinMode') == 'approval' ? 'Ask to join' : 'Open to all',
                            icon: d.s('joinMode') == 'approval' ? Icons.how_to_reg_outlined : Icons.lock_open_rounded,
                            tone: d.s('joinMode') == 'approval' ? Tone.info : Tone.success,
                            dense: true),
                        if (d.b('recruiting')) const StatusBadge('Recruiting', tone: Tone.accent, dense: true),
                      ]),
                    ]),
                  ),
                ]),
                if (d.b('recruiting')) ...[
                  const SizedBox(height: Space.md),
                  AppCard(
                    color: context.tones.accent.withValues(alpha: 0.1),
                    padding: const EdgeInsets.all(Space.md),
                    child: Row(children: [
                      Icon(Icons.campaign_outlined, color: context.tones.accent),
                      const SizedBox(width: Space.sm),
                      Expanded(child: Text(d.so('recruitingNote') ?? 'Recruiting new members.')),
                    ]),
                  ),
                ],
                const SizedBox(height: Space.lg),
                if (!s.isAdmin)
                  Row(children: [
                    Expanded(
                      child: JoinButton(
                        status: status,
                        joinMode: d.s('joinMode'),
                        name: d.s('name'),
                        path: '$path/membership',
                        refresh: refresh,
                        lockedIn: d.b('isLead'),
                      ),
                    ),
                    if (d.so('groupId') != null) ...[
                      const SizedBox(width: Space.sm),
                      IconButton.filledTonal(
                        tooltip: 'Club chat',
                        iconSize: 26,
                        icon: const Icon(Icons.forum_outlined),
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => GroupChatScreen(groupId: d.s('groupId'), name: d.s('name')))),
                      ),
                    ],
                  ]),
                if (status == 'pending')
                  Padding(
                    padding: const EdgeInsets.only(top: Space.sm),
                    child: Text("${lead?.s('name') ?? 'The lead'} will look at your request. You'll get a notification either way.",
                        style: context.text.bodySmall, textAlign: TextAlign.center),
                  ),
                if (manage && (d.s('joinMode') == 'approval' || d.l('requests').isNotEmpty)) ...[
                  SectionHeader('Waiting to join', subtitle: d.s('joinMode') == 'approval' ? 'Admit the people you want in.' : 'Switch to “Ask to join” to approve people first.'),
                  JoinRequestsSection(requests: d.l('requests'), basePath: '$path/requests', refresh: refresh),
                ],
                if (d.so('description') != null) ...[
                  const SectionHeader('About'),
                  SelectableText(d.s('description'), style: context.text.bodyLarge),
                ],
                const SectionHeader('Details'),
                AppCard(
                  padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.xs),
                  child: Column(children: [
                    InfoRow(icon: Icons.schedule, label: 'Meets', value: d.so('meetingInfo') ?? 'Not set yet'),
                    InfoRow(
                      icon: Icons.place_outlined,
                      label: 'Usual place',
                      value: d.so('venueName'),
                      trailing: d.so('poiId') == null
                          ? null
                          : TextButton.icon(
                              onPressed: () {
                                Navigator.of(context).popUntil((r) => r.isFirst);
                                showOnMap(ref, poiId: d.s('poiId'), navigate: true);
                              },
                              icon: const Icon(Icons.directions_walk, size: 18),
                              label: const Text('Get there'),
                            ),
                    ),
                    InfoRow(icon: Icons.person_outline, label: 'Led by', value: lead?.s('name'), onTap: lead == null ? null : () => showPeopleSheet(context, ref, 'Lead', [lead])),
                    InfoRow(icon: Icons.mail_outline, label: 'Contact', value: d.so('contactEmail'), selectable: true),
                    InfoRow(icon: Icons.category_outlined, label: 'Category', value: d.s('category')),
                    InfoRow(
                      icon: Icons.how_to_reg_outlined,
                      label: 'Joining',
                      value: d.s('joinMode') == 'approval' ? 'Ask to join — the lead admits new members' : 'Open — anyone can join with one tap',
                    ),
                    if (d.t('createdAt') != null) InfoRow(icon: Icons.cake_outlined, label: 'On Solvio since', value: Fmt.month(d.t('createdAt')!.toLocal())),
                  ]),
                ),
                SectionHeader('Members · ${members.length}'),
                PeopleStrip(
                  people: members,
                  title: 'Members',
                  onOpen: members.isEmpty
                      ? null
                      : () => showPeopleSheet(
                            context,
                            ref,
                            'Members',
                            members,
                            badge: (p) => p.b('lead') ? 'Lead' : (p.t('since') == null ? null : 'joined ${Fmt.relative(p.t('since')!)}'),
                            actions: [
                              (
                                'Make lead',
                                Icons.workspace_premium_outlined,
                                (p) => manage && !p.b('lead'),
                                (p) async {
                                  if (await confirm(context,
                                          title: 'Hand ${d.s('name')} to ${p.s('name')}?',
                                          message: "They become the lead and you become a regular member. Only they can undo it.",
                                          action: 'Hand over') &&
                                      context.mounted) {
                                    await guard(context,
                                        () => withBusy(context, 'Handing over…', () => ref.act((api) => api.post('$path/lead', {'userId': p.s('id')}), refresh: refresh)));
                                  }
                                },
                              ),
                              (
                                'Remove from club',
                                Icons.person_remove_outlined,
                                (p) => manage && !p.b('lead'),
                                (p) async {
                                  if (await confirm(context, title: 'Remove ${p.s('name')}?', message: 'They also leave the club chat.', action: 'Remove', destructive: true) &&
                                      context.mounted) {
                                    await guard(context,
                                        () => withBusy(context, 'Removing…', () => ref.act((api) => api.delete('$path/members/${p.s('id')}'), refresh: refresh)));
                                  }
                                },
                              ),
                            ],
                          ),
                ),
                if (manage) ...[
                  const SectionHeader('Lead tools'),
                  Bleed(
                    child: SwitchListTile(
                      contentPadding: tileInset,
                      title: const Text('Recruiting'),
                      subtitle: const Text('Every student is notified when you open recruiting.'),
                      value: d.b('recruiting'),
                      onChanged: (v) => guard(context, () => withBusy(context, 'Saving…', () => ref.act((api) => api.put(path, {'recruiting': v}), refresh: refresh))),
                    ),
                  ),
                  Bleed(
                    child: SwitchListTile(
                      contentPadding: tileInset,
                      title: const Text('Ask to join'),
                      subtitle: Text(d.s('joinMode') == 'approval'
                          ? 'On: you admit each new member. Turning it off lets everyone waiting in.'
                          : 'Off: anyone can join straight away.'),
                      value: d.s('joinMode') == 'approval',
                      onChanged: (v) => guard(context,
                          () => withBusy(context, 'Saving…', () => ref.act((api) => api.put(path, {'joinMode': v ? 'approval' : 'open'}), refresh: refresh))),
                    ),
                  ),
                  const SizedBox(height: Space.sm),
                  OutlinedButton.icon(onPressed: () => editEvent(context, ref, clubId: id), icon: const Icon(Icons.event), label: const Text('Create a club event')),
                ],
                const SectionHeader('Upcoming events'),
                if (d.l('events').isEmpty) const EmptyState(icon: Icons.event_outlined, title: 'No events planned', compact: true),
                for (final e in d.l('events')) EventCard(e: e),
              ]),
            ),
          ]),
        );
      }),
    );
  }
}

/// Start a club (you become its lead) or edit yours.
Future<void> editClub(BuildContext context, WidgetRef ref, {Json? existing}) async {
  final e = existing;
  final name = TextEditingController(text: e?.so('name'));
  final desc = TextEditingController(text: e?.so('description'));
  final meets = TextEditingController(text: e?.so('meetingInfo'));
  final email = TextEditingController(text: e?.so('contactEmail'));
  final note = TextEditingController(text: e?.so('recruitingNote'));
  var cat = e?.so('category') ?? 'Technology';
  var joinMode = e?.so('joinMode') ?? 'open';
  var recruiting = e?.b('recruiting') ?? true;
  final graph = ref.read(campusProvider).valueOrNull;
  final places = graph == null ? const <Poi>[] : (graph.pois.where((p) => p.category != PoiCategory.block).toList()..sort((a, b) => a.name.compareTo(b.name)));
  Poi? place = e?.so('poiId') == null ? null : places.where((p) => p.id == e!.s('poiId')).firstOrNull;
  final cats = {..._clubCats, cat}.toList();
  await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(e == null ? 'Start a club' : 'Edit club', style: ctx.text.titleLarge),
          const SizedBox(height: Space.xs),
          if (e == null) Text('You become its lead. It gets its own group chat, and you decide who gets in.', style: ctx.text.bodySmall),
          const SizedBox(height: Space.md),
          TextField(controller: name, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Club name')),
          const SizedBox(height: Space.md),
          Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
            for (final c in cats) ChoiceChip(label: Text(c), selected: cat == c, onSelected: (_) => set(() => cat = c)),
          ]),
          const SizedBox(height: Space.md),
          TextField(controller: desc, maxLines: 5, minLines: 3, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'What the club does')),
          const SizedBox(height: Space.md),
          TextField(controller: meets, decoration: const InputDecoration(labelText: 'When you meet', hintText: 'e.g. Tuesdays 18:00')),
          const SizedBox(height: Space.md),
          DropdownButtonFormField<Poi?>(
            initialValue: place,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Usual place (optional)'),
            items: [
              const DropdownMenuItem<Poi?>(value: null, child: Text('Not set')),
              for (final v in places) DropdownMenuItem<Poi?>(value: v, child: Text('${v.name} · ${v.building}', overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => set(() => place = v),
          ),
          const SizedBox(height: Space.md),
          TextField(controller: email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Contact email (optional)')),
          const SizedBox(height: Space.lg),
          JoinModePicker(value: joinMode, what: 'club', onChanged: (v) => set(() => joinMode = v)),
          if (e == null)
            Bleed(
              child: SwitchListTile(
                contentPadding: tileInset,
                title: const Text('Recruiting now'),
                subtitle: const Text('Shows a Recruiting badge on the club.'),
                value: recruiting,
                onChanged: (v) => set(() => recruiting = v),
              ),
            ),
          const SizedBox(height: Space.sm),
          TextField(controller: note, maxLines: 2, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Recruiting note (optional)', hintText: 'New members welcome — no experience needed.')),
          const SizedBox(height: Space.lg),
          PrimaryButton(
            label: e == null ? 'Start club' : 'Save changes',
            icon: e == null ? Icons.rocket_launch_outlined : Icons.check,
            onPressed: () async {
              if (name.text.trim().isEmpty) {
                toast(ctx, 'Give the club a name.');
                return;
              }
              final body = {
                'name': name.text.trim(),
                'category': cat,
                'description': desc.text.trim(),
                'meetingInfo': meets.text.trim(),
                'contactEmail': email.text.trim(),
                'joinMode': joinMode,
                'recruitingNote': note.text.trim(),
                'poiId': place?.id ?? '',
                if (e == null) 'recruiting': recruiting,
              };
              Json? made;
              final ok = await guard(
                ctx,
                () => withBusy(ctx, e == null ? 'Starting your club…' : 'Saving…', () async {
                  final r = await ref.act((api) => e == null ? api.post(_clubsPath, body) : api.put('$_clubsPath/${e.s('id')}', body),
                      refresh: [_clubsPath, '/community/groups', if (e != null) '$_clubsPath/${e.s('id')}']);
                  if (r is Map) made = r.cast<String, dynamic>();
                }),
                success: e == null ? 'Your club is live' : 'Saved',
              );
              if (!ok || !ctx.mounted) return;
              Navigator.pop(ctx);
              if (e == null && made != null && context.mounted) {
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => ClubScreen(id: made!.s('id'))));
              }
            },
          ),
        ]);
      }));
}
