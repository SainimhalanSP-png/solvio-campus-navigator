import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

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

const _eventCats = ['symposium', 'hackathon', 'workshop', 'club', 'lecture', 'cultural', 'sports', 'other'];
const _eventsPath = '/community/events';

String _catLabel(String c) => c.isEmpty ? c : c[0].toUpperCase() + c.substring(1);

IconData _catIcon(String c) => switch (c) {
      'hackathon' => Icons.terminal_rounded,
      'workshop' => Icons.handyman_outlined,
      'symposium' => Icons.forum_outlined,
      'lecture' => Icons.school_outlined,
      'cultural' => Icons.theater_comedy_outlined,
      'sports' => Icons.sports_soccer_outlined,
      'club' => Icons.diversity_3_outlined,
      _ => Icons.event_outlined,
    };

class EventsScreen extends StatelessWidget {
  const EventsScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Events')), body: const EventsView());
}

class EventsView extends ConsumerStatefulWidget {
  const EventsView({super.key});

  @override
  ConsumerState<EventsView> createState() => _EventsViewState();
}

class _EventsViewState extends ConsumerState<EventsView> {
  String? _cat;
  bool _going = false;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    // Signing out: this screen is still fading away for a moment with no account.
    if (s == null) return const SizedBox.shrink();
    final events = ref.watch(getJson(_eventsPath));
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(heroTag: null, onPressed: () => editEvent(context, ref), icon: const Icon(Icons.add), label: const Text('Event')),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(getJson(_eventsPath)),
        child: ListView(padding: Space.page.copyWith(bottom: 96), children: [
          Readable(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                height: 40,
                child: ListView(scrollDirection: Axis.horizontal, children: [
                  FilterChip(label: const Text("I'm going"), selected: _going, onSelected: (v) => setState(() => _going = v)),
                  const SizedBox(width: Space.sm),
                  for (final c in _eventCats)
                    Padding(
                      padding: const EdgeInsets.only(right: Space.sm),
                      child: ChoiceChip(label: Text(_catLabel(c)), selected: _cat == c, onSelected: (v) => setState(() => _cat = v ? c : null)),
                    ),
                ]),
              ),
              const SizedBox(height: Space.md),
              AsyncView(events, onRetry: () => ref.invalidate(getJson(_eventsPath)), builder: (raw) {
                final list = asJsonList(raw).where((e) => (_cat == null || e.s('category') == _cat) && (!_going || e.s('status') == 'going')).toList();
                if (list.isEmpty) {
                  return EmptyState(
                    icon: Icons.event_outlined,
                    title: 'No upcoming events',
                    message: 'Running something? Tap + Event to publish it. You decide who gets in.',
                    actionLabel: 'Create an event',
                    onAction: () => editEvent(context, ref),
                  );
                }
                return Column(children: [for (final e in list) EventCard(e: e)]);
              }),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// An event in a list. Tap for everything about it.
class EventCard extends ConsumerWidget {
  const EventCard({super.key, required this.e});
  final Json e;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final start = (e.t('startsAt') ?? DateTime.now()).toLocal(), end = (e.t('endsAt') ?? DateTime.now()).toLocal();
    final soon = start.difference(DateTime.now());
    final status = e.s('status');
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.md),
      child: AppCard(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => EventScreen(id: e.s('id')))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 56,
            padding: const EdgeInsets.symmetric(vertical: Space.sm),
            decoration: BoxDecoration(color: context.tones.accent.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(Radii.md)),
            child: Column(children: [
              Text(Fmt.weekdayShort(start.weekday).toUpperCase(), style: context.text.labelSmall),
              Text('${start.day}', style: context.text.headlineSmall),
              Text(Fmt.month(start).split(' ').first.substring(0, 3), style: context.text.labelSmall),
            ]),
          ),
          const SizedBox(width: Space.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(e.s('title'), style: context.text.titleMedium)),
                if (e.b('live'))
                  const StatusBadge('Now', tone: Tone.success, dense: true)
                else if (soon.inHours < 24 && !soon.isNegative)
                  const StatusBadge('Soon', tone: Tone.warning, dense: true),
              ]),
              const SizedBox(height: 2),
              Text('${Fmt.time(start)}–${DateUtils.isSameDay(start, end) ? Fmt.time(end) : '${Fmt.day(end)}, ${Fmt.time(end)}'} · ${e.so('venue') ?? 'Venue to be announced'}', style: context.text.bodySmall),
              Text([e.so('clubName') ?? e.so('organizer'), _catLabel(e.s('category'))].whereType<String>().join(' · '), style: context.text.labelSmall),
              const SizedBox(height: Space.sm),
              Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
                StatusBadge('${e.i('goingCount')}${e.i('capacity') > 0 ? ' / ${e.i('capacity')}' : ''} going', icon: Icons.people_alt_outlined, dense: true),
                if (e.s('joinMode') == 'approval') const StatusBadge('Ask to join', icon: Icons.how_to_reg_outlined, tone: Tone.info, dense: true),
                if (e.b('full') && status != 'going') const StatusBadge('Full', tone: Tone.danger, dense: true),
                if (status == 'going') const StatusBadge("You're going", tone: Tone.success, icon: Icons.check, dense: true),
                if (status == 'pending') const StatusBadge('Request sent', tone: Tone.warning, icon: Icons.hourglass_top, dense: true),
                if (e.b('canManage') && e.i('pendingCount') > 0)
                  StatusBadge('${e.i('pendingCount')} waiting', tone: Tone.primary, icon: Icons.inbox_outlined, dense: true),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Everything about one event: when, where, who runs it, what to bring, prizes, who's going,
/// how to join, and (for its organisers) requests to answer and tools to change it.
class EventScreen extends ConsumerWidget {
  const EventScreen({super.key, required this.id});
  final String id;

  String get _path => '$_eventsPath/$id';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ev = ref.watch(getJson(_path));
    final refresh = [_path, _eventsPath];
    final d0 = ev.valueOrNull is Map ? (ev.value as Map).cast<String, dynamic>() : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(d0?.s('title') ?? 'Event', overflow: TextOverflow.ellipsis),
        actions: [
          if (d0 != null && d0.b('canManage'))
            PopupMenuButton<String>(
              tooltip: 'Organiser options',
              onSelected: (v) async {
                if (v == 'edit') {
                  await editEvent(context, ref, existing: d0);
                } else if (v == 'delete') {
                  final going = d0.i('goingCount');
                  if (await confirm(context,
                          title: 'Cancel "${d0.s('title')}"?',
                          message: going > 1 ? 'The $going people going will be told it\'s cancelled.' : 'This deletes the event.',
                          action: 'Cancel event',
                          destructive: true) &&
                      context.mounted) {
                    final ok = await guard(context, () => withBusy(context, 'Cancelling…', () => ref.act((api) => api.delete(_path), refresh: [_eventsPath])));
                    if (ok && context.mounted) Navigator.of(context).pop();
                  }
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: ListTile(dense: true, leading: Icon(Icons.edit_outlined), title: Text('Edit details'))),
                PopupMenuItem(value: 'delete', child: ListTile(dense: true, leading: Icon(Icons.event_busy_outlined), title: Text('Cancel event'))),
              ],
            ),
        ],
      ),
      body: AsyncView(ev, onRetry: () => ref.invalidate(getJson(_path)), builder: (raw) {
        final d = (raw as Map).cast<String, dynamic>();
        final start = (d.t('startsAt') ?? DateTime.now()).toLocal(), end = (d.t('endsAt') ?? DateTime.now()).toLocal();
        final closes = d.t('registrationClosesAt')?.toLocal();
        final sameDay = start.year == end.year && start.month == end.month && start.day == end.day;
        final dur = end.difference(start);
        final attendees = d.l('attendees');
        final manage = d.b('canManage');
        final status = d.s('status');
        final creator = d.mo('createdByUser');
        String? disabled;
        if (d.b('ended')) {
          disabled = 'This event has finished.';
        } else if (!d.b('signupsOpen')) {
          disabled = 'Sign-ups closed${closes == null ? '' : ' on ${Fmt.day(closes)}, ${Fmt.time(closes)}'}.';
        } else if (d.b('full')) {
          disabled = "It's full — all ${d.i('capacity')} places are taken.";
        }
        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(getJson(_path)),
          child: ListView(padding: Space.page.copyWith(bottom: Space.xxl), children: [
            Readable(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                // Header
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  IconTile(_catIcon(d.s('category')), size: 56, color: context.tones.accent),
                  const SizedBox(width: Space.md),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(d.s('title'), style: context.text.headlineSmall),
                      const SizedBox(height: Space.xs),
                      Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
                        StatusBadge(_catLabel(d.s('category')), icon: _catIcon(d.s('category')), dense: true),
                        if (d.b('live')) const StatusBadge('Happening now', tone: Tone.success, dense: true),
                        if (d.b('ended')) const StatusBadge('Finished', dense: true),
                        StatusBadge(d.s('joinMode') == 'approval' ? 'Ask to join' : 'Open to all',
                            icon: d.s('joinMode') == 'approval' ? Icons.how_to_reg_outlined : Icons.lock_open_rounded,
                            tone: d.s('joinMode') == 'approval' ? Tone.info : Tone.success,
                            dense: true),
                      ]),
                    ]),
                  ),
                ]),
                const SizedBox(height: Space.lg),
                // Your place
                JoinButton(
                  status: status,
                  joinMode: d.s('joinMode'),
                  name: d.s('title'),
                  path: '$_path/rsvp',
                  refresh: refresh,
                  isEvent: true,
                  disabledReason: disabled,
                  lockedIn: d.b('isOrganizer'),
                ),
                if (status == 'pending')
                  Padding(
                    padding: const EdgeInsets.only(top: Space.sm),
                    child: Text("The organisers will let you know. You'll get a notification either way.", style: context.text.bodySmall, textAlign: TextAlign.center),
                  ),
                if (manage && (d.s('joinMode') == 'approval' || d.l('requests').isNotEmpty)) ...[
                  SectionHeader('Waiting to join', subtitle: d.s('joinMode') == 'approval' ? 'Admit the people you want.' : 'Turn on “Ask to join” in Edit to approve people first.'),
                  JoinRequestsSection(requests: d.l('requests'), basePath: '$_path/requests', refresh: refresh),
                ],
                const SectionHeader('Details'),
                AppCard(
                  padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.xs),
                  child: Column(children: [
                    InfoRow(
                      icon: Icons.schedule,
                      label: 'When',
                      value: sameDay
                          ? '${Fmt.dayLong(start)}\n${Fmt.time(start)} – ${Fmt.time(end)} (${Fmt.minutes(dur.inMinutes)})'
                          : '${Fmt.day(start)}, ${Fmt.time(start)} → ${Fmt.day(end)}, ${Fmt.time(end)}',
                    ),
                    InfoRow(
                      icon: Icons.place_outlined,
                      label: 'Where',
                      value: d.so('venueName') == null
                          ? 'Venue to be announced'
                          : [d.s('venueName'), if (d.so('building') != null && !d.s('venueName').toLowerCase().contains(d.s('building').toLowerCase())) d.s('building'), if (d.so('floor') != null) floorName(d.i('floor'))].join(' · '),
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
                    InfoRow(
                      icon: Icons.people_alt_outlined,
                      label: 'Places',
                      value: d.i('capacity') > 0
                          ? '${d.i('goingCount')} of ${d.i('capacity')} taken · ${d.i('spotsLeft')} left'
                          : '${d.i('goingCount')} going · no limit',
                    ),
                    InfoRow(icon: Icons.groups_2_outlined, label: 'Team size', value: d.so('teamSize')),
                    InfoRow(
                      icon: Icons.event_available_outlined,
                      label: 'Sign-ups',
                      value: closes == null ? 'Open until it starts' : '${closes.isBefore(DateTime.now()) ? 'Closed' : 'Close'} ${Fmt.day(closes)}, ${Fmt.time(closes)}',
                    ),
                    InfoRow(
                      icon: Icons.badge_outlined,
                      label: 'Organised by',
                      value: [d.so('organizer'), if (d.so('clubName') != null) d.s('clubName')].whereType<String>().toSet().join(' · ').ifEmpty(creator?.s('name')),
                    ),
                    InfoRow(icon: Icons.alternate_email, label: 'Contact', value: d.so('contact'), selectable: true),
                    if (d.so('registrationUrl') != null)
                      InfoRow(
                        icon: Icons.link,
                        label: 'External registration',
                        value: d.s('registrationUrl'),
                        onTap: () => openLink(context, d.s('registrationUrl')),
                        trailing: const Icon(Icons.open_in_new, size: 18),
                      ),
                  ]),
                ),
                if (d.so('description') != null) ...[
                  const SectionHeader('About'),
                  SelectableText(d.s('description'), style: context.text.bodyLarge),
                ],
                if (d.so('requirements') != null) ...[
                  const SectionHeader('Who can take part · what to bring'),
                  AppCard(padding: const EdgeInsets.all(Space.md), child: SelectableText(d.s('requirements'))),
                ],
                if (d.so('prizes') != null) ...[
                  const SectionHeader('Prizes & perks'),
                  AppCard(
                    color: context.tones.warning.withValues(alpha: 0.10),
                    padding: const EdgeInsets.all(Space.md),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(Icons.emoji_events_outlined, color: context.tones.warning),
                      const SizedBox(width: Space.sm),
                      Expanded(child: SelectableText(d.s('prizes'))),
                    ]),
                  ),
                ],
                SectionHeader("Who's going", subtitle: attendees.isEmpty ? 'No one yet — be the first.' : null),
                PeopleStrip(
                  people: attendees,
                  title: "Who's going",
                  onOpen: attendees.isEmpty
                      ? null
                      : () => showPeopleSheet(
                            context,
                            ref,
                            "Who's going",
                            attendees,
                            badge: (p) => p.s('id') == creator?.so('id') ? 'Organiser' : null,
                            actions: [
                              (
                                'Remove from event',
                                Icons.person_remove_outlined,
                                (p) => manage && p.s('id') != creator?.so('id'),
                                (p) async {
                                  if (await confirm(context, title: 'Remove ${p.s('name')}?', message: "They'll lose their place.", action: 'Remove', destructive: true) &&
                                      context.mounted) {
                                    await guard(context,
                                        () => withBusy(context, 'Removing…', () => ref.act((api) => api.delete('$_path/attendees/${p.s('id')}'), refresh: refresh)));
                                  }
                                },
                              ),
                            ],
                          ),
                ),
                const SizedBox(height: Space.lg),
                if (creator != null || d.t('createdAt') != null)
                  Text(
                    ['Posted', if (creator != null) 'by ${creator.s('name')}', if (d.t('createdAt') != null) Fmt.relative(d.t('createdAt')!)].join(' '),
                    style: context.text.bodySmall,
                    textAlign: TextAlign.center,
                  ),
              ]),
            ),
          ]),
        );
      }),
    );
  }
}

extension on String {
  String? ifEmpty(String? other) => isEmpty ? other : this;
}

/// Create an event, or change one you run. Anyone can organise; club events come from the club page.
Future<void> editEvent(BuildContext context, WidgetRef ref, {String? clubId, Json? existing}) async {
  final e = existing;
  final title = TextEditingController(text: e?.so('title'));
  final desc = TextEditingController(text: e?.so('description'));
  final organizer = TextEditingController(text: e?.so('organizer'));
  final url = TextEditingController(text: e?.so('registrationUrl'));
  final requirements = TextEditingController(text: e?.so('requirements'));
  final prizes = TextEditingController(text: e?.so('prizes'));
  final teamSize = TextEditingController(text: e?.so('teamSize'));
  final contact = TextEditingController(text: e?.so('contact'));
  final capacity = TextEditingController(text: (e?.i('capacity') ?? 0) > 0 ? '${e!.i('capacity')}' : '');
  var cat = e?.so('category') ?? (clubId == null ? 'workshop' : 'club');
  var joinMode = e?.so('joinMode') ?? 'open';
  DateTime? start = e?.t('startsAt')?.toLocal();
  var minutes = e == null ? 60 : (e.t('endsAt')!.difference(e.t('startsAt')!).inMinutes);
  DateTime? closes = e?.t('registrationClosesAt')?.toLocal();
  final graph = ref.read(campusProvider).valueOrNull;
  final venues = graph == null ? const <Poi>[] : (graph.pois.where((p) => p.category != PoiCategory.block).toList()..sort((a, b) => a.name.compareTo(b.name)));
  Poi? venue = e?.so('poiId') == null ? null : venues.where((p) => p.id == e!.s('poiId')).firstOrNull;
  const durations = {30: '30 min', 60: '1 hour', 90: '1½ hours', 120: '2 hours', 180: '3 hours', 240: 'Half day', 480: 'Full day', 1440: '24 hours', 2880: '2 days'};
  if (!durations.containsKey(minutes)) minutes = durations.keys.reduce((a, b) => (a - minutes).abs() <= (b - minutes).abs() ? a : b);

  Future<DateTime?> pickWhen(BuildContext ctx, DateTime? initial) async {
    final d = await showDatePicker(context: ctx, initialDate: initial ?? DateTime.now(), firstDate: DateTime.now().subtract(const Duration(days: 1)), lastDate: DateTime.now().add(const Duration(days: 365)));
    if (d == null || !ctx.mounted) return null;
    final t = await showTimePicker(context: ctx, initialTime: initial == null ? const TimeOfDay(hour: 16, minute: 0) : TimeOfDay.fromDateTime(initial));
    return DateTime(d.year, d.month, d.day, t?.hour ?? 16, t?.minute ?? 0);
  }

  await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final hack = cat == 'hackathon';
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(e == null ? 'New event' : 'Edit event', style: ctx.text.titleLarge),
          const SizedBox(height: Space.xs),
          Text(e == null ? "You'll run it: you choose who gets in, and you can change anything later." : 'People going are not notified of small changes.', style: ctx.text.bodySmall),
          const SizedBox(height: Space.md),
          TextField(controller: title, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Title')),
          const SizedBox(height: Space.md),
          Text('Type', style: ctx.text.labelLarge),
          const SizedBox(height: Space.xs),
          Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
            for (final c in _eventCats) ChoiceChip(avatar: Icon(_catIcon(c), size: 16), label: Text(_catLabel(c)), selected: cat == c, onSelected: (_) => set(() => cat = c)),
          ]),
          const SizedBox(height: Space.md),
          TextField(controller: desc, maxLines: 5, minLines: 3, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'About', hintText: "What happens, who it's for, the agenda…")),
          const SizedBox(height: Space.md),
          Wrap(spacing: Space.sm, runSpacing: Space.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
            ActionChip(
              avatar: const Icon(Icons.event, size: 18),
              label: Text(start == null ? 'Starts' : '${Fmt.day(start!)} ${Fmt.time(start!)}'),
              onPressed: () async {
                final w = await pickWhen(ctx, start);
                if (w != null) set(() => start = w);
              },
            ),
            DropdownButton<int>(
              value: minutes,
              items: [for (final d in durations.entries) DropdownMenuItem(value: d.key, child: Text(d.value))],
              onChanged: (v) => set(() => minutes = v ?? 60),
            ),
          ]),
          const SizedBox(height: Space.md),
          DropdownButtonFormField<Poi>(
            initialValue: venue,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Venue on campus'),
            items: [for (final v in venues) DropdownMenuItem(value: v, child: Text('${v.name} · ${v.building}', overflow: TextOverflow.ellipsis))],
            onChanged: (v) => set(() => venue = v),
          ),
          const SizedBox(height: Space.lg),
          JoinModePicker(value: joinMode, what: 'event', onChanged: (v) => set(() => joinMode = v)),
          const SizedBox(height: Space.sm),
          TextField(
            controller: capacity,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Places (optional)', hintText: 'Leave empty for no limit', prefixIcon: Icon(Icons.people_alt_outlined)),
          ),
          const SizedBox(height: Space.sm),
          Row(children: [
            Expanded(
              child: Text(closes == null ? 'Sign-ups stay open until it starts' : 'Sign-ups close ${Fmt.day(closes!)}, ${Fmt.time(closes!)}', style: ctx.text.bodyMedium),
            ),
            TextButton(
              onPressed: () async {
                final w = await pickWhen(ctx, closes ?? start);
                if (w != null) set(() => closes = w);
              },
              child: Text(closes == null ? 'Set deadline' : 'Change'),
            ),
            if (closes != null) IconButton(tooltip: 'No deadline', onPressed: () => set(() => closes = null), icon: const Icon(Icons.close)),
          ]),
          if (hack) ...[
            const SizedBox(height: Space.sm),
            TextField(controller: teamSize, decoration: const InputDecoration(labelText: 'Team size', hintText: 'e.g. 2–4 people', prefixIcon: Icon(Icons.groups_2_outlined))),
          ],
          const SizedBox(height: Space.md),
          TextField(
            controller: requirements,
            maxLines: 4,
            minLines: 2,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: 'Who can take part · what to bring (optional)', hintText: hack ? 'Eligibility, rules, laptop, ID card…' : 'Laptop, ID card, prior knowledge…'),
          ),
          const SizedBox(height: Space.md),
          TextField(
            controller: prizes,
            maxLines: 3,
            minLines: 1,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: hack ? 'Prizes (optional)' : 'Perks (optional)', hintText: hack ? '1st: ₹10,000 · certificates for all' : 'Certificates, snacks…'),
          ),
          const SizedBox(height: Space.md),
          TextField(controller: organizer, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Organised by (optional)', hintText: 'Your name is shown if empty')),
          const SizedBox(height: Space.md),
          TextField(controller: contact, decoration: const InputDecoration(labelText: 'Contact (optional)', hintText: 'Email or phone for questions')),
          const SizedBox(height: Space.md),
          TextField(controller: url, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'External registration link (optional)', hintText: 'https://…')),
          const SizedBox(height: Space.lg),
          PrimaryButton(
            label: e == null ? 'Publish' : 'Save changes',
            icon: e == null ? Icons.campaign_outlined : Icons.check,
            onPressed: () async {
              if (title.text.trim().isEmpty) {
                toast(ctx, 'Give it a title.');
                return;
              }
              if (start == null) {
                toast(ctx, 'Pick when it starts.');
                return;
              }
              final cap = int.tryParse(capacity.text.trim());
              if (capacity.text.trim().isNotEmpty && (cap == null || cap <= 0)) {
                toast(ctx, 'Places must be a number, or empty for no limit.');
                return;
              }
              final body = {
                'title': title.text.trim(),
                'description': desc.text.trim(),
                'category': cat,
                'startsAt': start!.toUtc().toIso8601String(),
                'endsAt': start!.add(Duration(minutes: minutes)).toUtc().toIso8601String(),
                'poiId': venue?.id ?? '',
                'organizer': organizer.text.trim(),
                'registrationUrl': url.text.trim(),
                'joinMode': joinMode,
                'capacity': cap ?? 0,
                'requirements': requirements.text.trim(),
                'prizes': prizes.text.trim(),
                'teamSize': hack ? teamSize.text.trim() : '',
                'contact': contact.text.trim(),
                'registrationClosesAt': closes?.toUtc().toIso8601String() ?? '',
                if (e == null) 'clubId': ?clubId,
              };
              final ok = await guard(
                ctx,
                () => withBusy(
                  ctx,
                  e == null ? 'Publishing…' : 'Saving…',
                  () => ref.act(
                    (api) => e == null ? api.post(_eventsPath, body) : api.put('$_eventsPath/${e.s('id')}', body),
                    refresh: [_eventsPath, if (e != null) '$_eventsPath/${e.s('id')}', if (clubId != null) '/community/clubs/$clubId', if (e?.so('clubId') != null) '/community/clubs/${e!.s('clubId')}'],
                  ),
                ),
                success: e == null ? 'Published' : 'Saved',
              );
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ]);
      }));
}
