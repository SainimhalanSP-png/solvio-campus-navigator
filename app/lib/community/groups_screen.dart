import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../ui/attach.dart';
import '../ui/components.dart';
import '../ui/composer.dart';
import '../ui/media.dart';
import 'community_screen.dart';
import 'safety.dart';
import 'threads_screen.dart';

const _groupsPath = '/community/groups';

/// The group chat open on screen right now, if any (its banners are skipped).
String? openGroupId;

const _groupKinds = {
  'course': ('Class', Icons.school_outlined),
  'department': ('Department', Icons.apartment_outlined),
  'club': ('Club', Icons.diversity_3_outlined),
  'project': ('Group', Icons.groups_rounded),
};

/// A steady colour per person, so each member's name has its own colour in the chat.
Color memberColor(BuildContext context, String id) {
  const hues = [12.0, 38.0, 95.0, 150.0, 190.0, 215.0, 260.0, 290.0, 330.0];
  final h = hues[id.codeUnits.fold<int>(0, (a, c) => (a * 31 + c) & 0x7fffffff) % hues.length];
  final dark = Theme.of(context).brightness == Brightness.dark;
  return HSLColor.fromAHSL(1, h, dark ? 0.65 : 0.6, dark ? 0.72 : 0.36).toColor();
}

Color _groupColor(BuildContext context, String kind) => switch (kind) {
      'course' => context.tones.info,
      'department' => context.tones.warning,
      'club' => context.colors.secondary,
      _ => context.colors.primary,
    };

/// The group's round picture: its initials on the kind's colour, with a small badge for the kind.
class GroupAvatar extends StatelessWidget {
  const GroupAvatar({super.key, required this.name, required this.kind, this.size = 48});
  final String name, kind;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(clipBehavior: Clip.none, children: [
        Avatar(name: name, color: _groupColor(context, kind), size: size, person: false),
        if (size >= 40)
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(color: context.colors.surface, shape: BoxShape.circle),
              child: Icon(_groupKinds[kind]?.$2 ?? Icons.groups_rounded, size: size * 0.28, color: _groupColor(context, kind)),
            ),
          ),
      ]),
    );
  }
}

/// Every group I'm in, newest activity first, with unread counts.
class GroupsView extends ConsumerStatefulWidget {
  const GroupsView({super.key});

  @override
  ConsumerState<GroupsView> createState() => _GroupsViewState();
}

class _GroupsViewState extends ConsumerState<GroupsView> {
  String _filter = 'all';
  String _q = '';
  StreamSubscription<RealtimeEvent>? _sub;

  @override
  void initState() {
    super.initState();
    // New messages anywhere move that group to the top and bump its unread count.
    _sub = ref.read(realtimeProvider).ofType('GROUP_MESSAGE').listen((_) => ref.invalidate(getJson(_groupsPath)));
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final groups = ref.watch(getJson(_groupsPath));
    final s = ref.watch(sessionProvider);
    // Signing out: this screen is still fading away for a moment with no account.
    if (s == null) return const SizedBox.shrink();
    return Scaffold(
      floatingActionButton: s.isAdmin
          ? null
          : FloatingActionButton.extended(
              heroTag: null,
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => NewGroupScreen(groups: asJsonList(groups.valueOrNull)))),
              icon: const Icon(Icons.group_add_outlined),
              label: const Text('New group'),
            ),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(getJson(_groupsPath)),
        child: AsyncView(groups, onRetry: () => ref.invalidate(getJson(_groupsPath)), builder: (raw) {
          final all = asJsonList(raw);
          final unread = all.where((g) => g.i('unread') > 0).length;
          final list = all.where((g) {
            if (_q.isNotEmpty && !g.s('name').toLowerCase().contains(_q.toLowerCase())) return false;
            return switch (_filter) {
              'unread' => g.i('unread') > 0,
              'mine' => g.s('kind') == 'project',
              'classes' => g.s('kind') == 'course' || g.s('kind') == 'department',
              'clubs' => g.s('kind') == 'club',
              _ => true,
            };
          }).toList();
          return ListView(padding: Space.page.copyWith(bottom: 96), children: [
            Readable(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SearchField(hint: 'Search groups', onChanged: (v) => setState(() => _q = v.trim())),
                const SizedBox(height: Space.sm),
                SizedBox(
                  height: 40,
                  child: ListView(scrollDirection: Axis.horizontal, children: [
                    for (final f in [('all', 'All'), ('unread', unread > 0 ? 'Unread · $unread' : 'Unread'), ('mine', 'My groups'), ('classes', 'Classes'), ('clubs', 'Clubs')])
                      Padding(
                        padding: const EdgeInsets.only(right: Space.sm),
                        child: ChoiceChip(label: Text(f.$2), selected: _filter == f.$1, onSelected: (_) => setState(() => _filter = f.$1)),
                      ),
                  ]),
                ),
                const SizedBox(height: Space.sm),
                if (all.isEmpty)
                  EmptyState(
                    icon: Icons.groups_outlined,
                    title: 'No groups yet',
                    message: 'Class and department groups appear here automatically. Start your own with New group.',
                    actionLabel: s.isAdmin ? null : 'New group',
                    onAction: s.isAdmin ? null : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => NewGroupScreen(groups: all))),
                  )
                else if (list.isEmpty)
                  const EmptyState(icon: Icons.search_off, title: 'Nothing here', compact: true)
                else
                  AppCard(
                    padding: const EdgeInsets.symmetric(vertical: Space.xs),
                    child: Column(children: [for (final g in list) _GroupTile(g: g)]),
                  ),
              ]),
            ),
          ]);
        }),
      ),
    );
  }
}

class _GroupTile extends StatelessWidget {
  const _GroupTile({required this.g});
  final Json g;

  @override
  Widget build(BuildContext context) {
    final unread = g.i('unread');
    final at = g.t('lastMessageAt')?.toLocal();
    return ListTile(
      leading: GroupAvatar(name: g.s('name'), kind: g.s('kind')),
      title: Text(g.s('name'), maxLines: 1, overflow: TextOverflow.ellipsis, style: unread > 0 ? const TextStyle(fontWeight: FontWeight.w700) : null),
      subtitle: Text(
        g.so('lastMessage') ?? '${_groupKinds[g.s('kind')]?.$1 ?? 'Group'} · ${g.i('memberCount')} member${g.i('memberCount') == 1 ? '' : 's'}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: unread > 0 ? TextStyle(color: context.colors.onSurface, fontWeight: FontWeight.w500) : null,
      ),
      trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
        if (at != null) Text(_listTime(at), style: context.text.labelSmall?.copyWith(color: unread > 0 ? context.colors.primary : null)),
        const SizedBox(height: 4),
        if (unread > 0)
          Container(
            constraints: const BoxConstraints(minWidth: 22),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(color: context.colors.primary, borderRadius: BorderRadius.circular(Radii.pill)),
            child: Text(unread > 99 ? '99+' : '$unread', textAlign: TextAlign.center, style: TextStyle(color: context.colors.onPrimary, fontSize: 12, fontWeight: FontWeight.w700)),
          )
        else if (g.b('announcementsOnly'))
          Icon(Icons.campaign_outlined, size: 16, color: context.colors.onSurfaceVariant),
      ]),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => GroupChatScreen(groupId: g.s('id'), name: g.s('name')))),
    );
  }
}

/// "14:02" today, "Yesterday", the weekday this week, else the date.
String _listTime(DateTime t) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(t.year, t.month, t.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return Fmt.time(t);
  if (diff == 1) return 'Yesterday';
  if (diff < 7) return DateFormat('EEEE').format(t);
  return DateFormat('d/M/yy').format(t);
}

/// Day separators in the chat: Today, Yesterday, Monday, 3 March 2026.
String _dayLabel(DateTime t) {
  final now = DateTime.now();
  final diff = DateTime(now.year, now.month, now.day).difference(DateTime(t.year, t.month, t.day)).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  if (diff < 7) return DateFormat('EEEE').format(t);
  return DateFormat(t.year == now.year ? 'd MMMM' : 'd MMMM y').format(t);
}

// =============================================================================================
// New group: pick people, then name it.
// =============================================================================================

class NewGroupScreen extends ConsumerStatefulWidget {
  const NewGroupScreen({super.key, required this.groups});

  /// My groups (to offer my classes as an optional link).
  final List<Json> groups;

  @override
  ConsumerState<NewGroupScreen> createState() => _NewGroupScreenState();
}

class _NewGroupScreenState extends ConsumerState<NewGroupScreen> {
  final _picked = <String, Json>{};
  final _name = TextEditingController();
  final _desc = TextEditingController();
  String _q = '';
  String? _course;
  bool _naming = false;
  Timer? _debounce;

  String get _path => '$_groupsPath/candidates?${_course == null ? '' : 'courseId=${Uri.encodeQueryComponent(_course!)}&'}q=${Uri.encodeQueryComponent(_q)}';

  @override
  void dispose() {
    _debounce?.cancel();
    _name.dispose();
    _desc.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_name.text.trim().isEmpty) {
      toast(context, 'Give the group a name.');
      return;
    }
    Json? g;
    final ok = await guard(
      context,
      () => withBusy(context, 'Creating group…', () async {
        final r = await ref.act(
          (api) => api.post(_groupsPath, {'name': _name.text.trim(), 'description': _desc.text.trim(), 'courseId': ?_course, 'memberIds': _picked.keys.toList()}),
          refresh: [_groupsPath],
        );
        if (r is Map) g = r.cast<String, dynamic>();
      }),
    );
    if (!ok || g == null || !mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => GroupChatScreen(groupId: g!.s('id'), name: g!.s('name'))));
  }

  @override
  Widget build(BuildContext context) {
    final courses = widget.groups.where((g) => g.s('kind') == 'course' && g.so('courseId') != null).toList();
    if (_naming) {
      return Scaffold(
        appBar: AppBar(title: const Text('New group'), leading: BackButton(onPressed: () => setState(() => _naming = false))),
        body: ListView(padding: Space.page, children: [
          Readable(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                ValueListenableBuilder(
                  valueListenable: _name,
                  builder: (_, v, _) => GroupAvatar(name: v.text.trim().isEmpty ? '?' : v.text.trim(), kind: 'project', size: 64),
                ),
                const SizedBox(width: Space.md),
                Expanded(
                  child: TextField(
                    controller: _name,
                    autofocus: true,
                    maxLength: 80,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(labelText: 'Group name', hintText: 'e.g. DB project — Team 2'),
                  ),
                ),
              ]),
              const SizedBox(height: Space.sm),
              TextField(
                controller: _desc,
                maxLines: 3,
                minLines: 1,
                maxLength: 500,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Description (optional)', hintText: "What's this group for?"),
              ),
              SectionHeader('Members · ${_picked.length + 1}', subtitle: 'You are the admin. You can add more people later.'),
              Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
                const Chip(avatar: Icon(Icons.star_rounded, size: 18), label: Text('You (admin)')),
                for (final p in _picked.values)
                  Chip(
                    avatar: Avatar(name: p.s('name'), seed: p.so('id'), color: parseHex(p.so('avatarColor')), size: 24, photoVersion: p.i('photoVersion')),
                    label: Text(p.s('name')),
                  ),
              ]),
              const SizedBox(height: Space.xl),
              PrimaryButton(label: 'Create group', icon: Icons.check, onPressed: _create),
            ]),
          ),
        ]),
      );
    }
    final people = ref.watch(getJson(_path));
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('New group'),
          Text(_picked.isEmpty ? 'Add members' : '${_picked.length} selected', style: context.text.labelSmall),
        ]),
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: null,
        tooltip: 'Next',
        onPressed: () => setState(() => _naming = true),
        child: const Icon(Icons.arrow_forward),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.md, 0),
          child: Readable(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SearchField(
                hint: 'Search by name or department',
                onChanged: (v) {
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 300), () => setState(() => _q = v.trim()));
                },
              ),
              if (courses.isNotEmpty)
                SizedBox(
                  height: 48,
                  child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.only(top: Space.sm), children: [
                    ChoiceChip(label: const Text('Anyone'), selected: _course == null, onSelected: (_) => setState(() => _course = null)),
                    for (final c in courses)
                      Padding(
                        padding: const EdgeInsets.only(left: Space.sm),
                        child: ChoiceChip(
                          label: Text(c.s('name').split(' · ').first),
                          tooltip: 'Only people in ${c.s('name')}',
                          selected: _course == c.s('courseId'),
                          onSelected: (_) => setState(() {
                            _course = c.s('courseId');
                            _picked.clear();
                          }),
                        ),
                      ),
                  ]),
                ),
              if (_picked.isNotEmpty)
                SizedBox(
                  height: 84,
                  child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.only(top: Space.sm), children: [
                    for (final p in _picked.values)
                      Padding(
                        padding: const EdgeInsets.only(right: Space.md),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(Radii.md),
                          onTap: () => setState(() => _picked.remove(p.s('userId'))),
                          child: SizedBox(
                            width: 56,
                            child: Column(children: [
                              Stack(clipBehavior: Clip.none, children: [
                                Avatar(name: p.s('name'), seed: p.so('id'), color: parseHex(p.so('avatarColor')), size: 44, photoVersion: p.i('photoVersion')),
                                Positioned(
                                  right: -4,
                                  bottom: -4,
                                  child: CircleAvatar(radius: 10, backgroundColor: context.colors.surfaceContainerHighest, child: const Icon(Icons.close, size: 14)),
                                ),
                              ]),
                              const SizedBox(height: 4),
                              Text(p.s('name').split(' ').first, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.labelSmall),
                            ]),
                          ),
                        ),
                      ),
                  ]),
                ),
            ]),
          ),
        ),
        Expanded(
          child: AsyncView(people, onRetry: () => ref.invalidate(getJson(_path)), builder: (raw) {
            final list = asJsonList(raw);
            if (list.isEmpty) {
              return EmptyState(icon: Icons.person_search_outlined, title: _q.isEmpty ? 'No one to add' : 'No one called "$_q"', compact: true);
            }
            return ListView.builder(
              padding: const EdgeInsets.only(bottom: 96),
              itemCount: list.length,
              itemBuilder: (_, i) {
                final p = list[i];
                final on = _picked.containsKey(p.s('userId'));
                return Readable(
                  child: CheckboxListTile(
                    value: on,
                    onChanged: (_) => setState(() => on ? _picked.remove(p.s('userId')) : _picked[p.s('userId')] = p),
                    secondary: Avatar(name: p.s('name'), seed: p.so('id'), color: parseHex(p.so('avatarColor')), photoVersion: p.i('photoVersion')),
                    title: Text(p.s('name')),
                    subtitle: Text([p.s('role') == 'teacher' ? 'Staff' : 'Student', if (p.so('department') != null) p.s('department')].join(' · ')),
                  ),
                );
              },
            );
          }),
        ),
      ]),
    );
  }
}

// =============================================================================================
// The group chat.
// =============================================================================================

class GroupChatScreen extends ConsumerStatefulWidget {
  const GroupChatScreen({super.key, required this.groupId, required this.name});
  final String groupId, name;

  @override
  ConsumerState<GroupChatScreen> createState() => _GroupChatScreenState();
}

class _GroupChatScreenState extends ConsumerState<GroupChatScreen> {
  final _c = TextEditingController();
  final _focus = FocusNode();
  final _subs = <StreamSubscription<RealtimeEvent>>[];

  /// Who is typing right now (first names), each with a timer that clears them.
  final _typing = <String, (String, Timer)>{};
  Json? _replyTo;
  DateTime? _sentTypingAt;
  bool _recording = false, _sending = false;
  String? _mention;
  Timer? _readRefresh;

  String get _base => '$_groupsPath/${widget.groupId}';
  String get _path => '$_base/messages';
  String get _membersPath => '$_base/members';

  @override
  void initState() {
    super.initState();
    openGroupId = widget.groupId;
    final rt = ref.read(realtimeProvider);
    _subs.add(rt.ofType('GROUP_MESSAGE').listen((e) {
      if (e.data['groupId'] != widget.groupId) return;
      ref.invalidate(getJson(_path));
      ref.invalidate(getJson(_groupsPath));
    }));
    _subs.add(rt.ofType('GROUP_TYPING').listen((e) {
      if (e.data['groupId'] != widget.groupId || !mounted) return;
      final uid = '${e.data['userId']}';
      _typing[uid]?.$2.cancel();
      setState(() => _typing[uid] = ('${e.data['name']}', Timer(const Duration(seconds: 5), () {
            if (mounted) setState(() => _typing.remove(uid));
          })));
    }));
    // Someone read the chat: refresh the ticks (batched, so a crowd reading at once is one fetch).
    _subs.add(rt.ofType('GROUP_READ').listen((e) {
      if (e.data['groupId'] != widget.groupId) return;
      _readRefresh?.cancel();
      _readRefresh = Timer(const Duration(milliseconds: 800), () => ref.invalidate(getJson(_path)));
    }));
    _c.addListener(_watchMention);
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    for (final t in _typing.values) {
      t.$2.cancel();
    }
    _readRefresh?.cancel();
    if (openGroupId == widget.groupId) openGroupId = null;
    _c.removeListener(_watchMention);
    _c.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// "@pri" at the cursor offers members whose name starts with it.
  void _watchMention() {
    final sel = _c.selection.baseOffset;
    final text = _c.text;
    String? m;
    if (sel >= 0 && sel <= text.length) {
      final before = text.substring(0, sel);
      final match = RegExp(r'(?:^|\s)@([\w]*)$').firstMatch(before);
      m = match?.group(1);
    }
    if (m != _mention) setState(() => _mention = m);
  }

  void _insertMention(String firstName) {
    final sel = _c.selection.baseOffset;
    final before = _c.text.substring(0, sel);
    final after = _c.text.substring(sel);
    final start = before.lastIndexOf('@');
    final next = '${before.substring(0, start)}@$firstName ';
    _c.value = TextEditingValue(text: next + after, selection: TextSelection.collapsed(offset: next.length));
  }

  void _onTyping() {
    final now = DateTime.now();
    if (_sentTypingAt != null && now.difference(_sentTypingAt!) < const Duration(seconds: 3)) return;
    _sentTypingAt = now;
    ref.read(apiProvider).post('$_base/typing').catchError((Object _) => null);
  }

  Future<bool> _post(Map<String, Object?> body) async {
    final reply = _replyTo?.s('id');
    final ok = await guard(context, () => ref.act((api) => api.post(_path, {...body, 'replyToId': ?reply}), refresh: [_path, _groupsPath]));
    if (ok && mounted) setState(() => _replyTo = null);
    return ok;
  }

  Future<void> _sendBytes(String name, Uint8List bytes, {String? kind, Map<String, Object?> extra = const {}}) async {
    if (bytes.length > maxUploadBytes) {
      toast(context, 'Files can be up to ${maxUploadBytes ~/ 1048576} MB');
      return;
    }
    setState(() => _sending = true);
    try {
      await guard(context, () async {
        final f = await ref.read(apiProvider).upload('/me/files', fileName: name, bytes: bytes, fields: {'purpose': 'chat'}) as Map;
        final caption = _c.text.trim();
        final ok = await _post({'fileId': f['id'], 'kind': ?kind, if (caption.isNotEmpty && kind != 'audio') 'body': caption, ...extra});
        if (ok && caption.isNotEmpty && kind != 'audio') _c.clear();
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _attach() async {
    final choice = await showAppSheet<String>(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Share', style: ctx.text.titleLarge),
          const SizedBox(height: Space.sm),
          ListTile(leading: const IconTile(Icons.attach_file_rounded), title: const Text('Photo or file'), onTap: () => Navigator.pop(ctx, 'file')),
          ListTile(
              leading: IconTile(Icons.poll_outlined, color: ctx.tones.accent),
              title: const Text('Poll'),
              subtitle: const Text('Ask the group to vote'),
              onTap: () => Navigator.pop(ctx, 'poll')),
        ]));
    if (!mounted || choice == null) return;
    if (choice == 'poll') {
      final poll = await _pollDialog();
      if (poll == null || !mounted) return;
      setState(() => _sending = true);
      try {
        await _post({'body': poll.$1, 'pollOptions': poll.$2});
      } finally {
        if (mounted) setState(() => _sending = false);
      }
      return;
    }
    final picked = await pickAttachment(context, ref);
    if (picked == null || !mounted) return;
    switch (picked) {
      case PickedBytes(:final name, :final bytes):
        await _sendBytes(name, bytes);
      case PickedLockerFile(:final id):
        setState(() => _sending = true);
        try {
          await _post({'fileId': id});
        } finally {
          if (mounted) setState(() => _sending = false);
        }
    }
  }

  Future<void> _mic() async {
    if (!Media.supported) {
      toast(context, 'Voice messages work in the phone app');
      return;
    }
    final ok = await Media.micPermission();
    if (!mounted) return;
    if (!ok) {
      toast(context, 'Allow the microphone in Settings to record voice messages');
      return;
    }
    setState(() => _recording = true);
  }

  Future<void> _voiceDone((String, int, List<int>)? r) async {
    setState(() => _recording = false);
    if (r == null) return;
    final (path, ms, wave) = r;
    final file = File(path);
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    await _sendBytes('voice-message.m4a', bytes, kind: 'audio', extra: {'durationMs': ms, 'waveform': wave});
    try {
      file.deleteSync();
    } catch (_) {}
  }

  Future<(String, List<String>)?> _pollDialog() async {
    final q = TextEditingController();
    final opts = [TextEditingController(), TextEditingController()];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('New poll'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: q, autofocus: true, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Question')),
              for (var i = 0; i < opts.length; i++)
                TextField(controller: opts[i], textCapitalization: TextCapitalization.sentences, decoration: InputDecoration(labelText: 'Option ${i + 1}')),
              if (opts.length < 6)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(onPressed: () => set(() => opts.add(TextEditingController())), icon: const Icon(Icons.add), label: const Text('Add option')),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Send')),
          ],
        ),
      ),
    );
    if (ok != true) return null;
    final list = opts.map((o) => o.text.trim()).where((o) => o.isNotEmpty).toList();
    if (q.text.trim().isEmpty || list.length < 2) {
      if (mounted) toast(context, 'A poll needs a question and at least two options.');
      return null;
    }
    return (q.text.trim(), list);
  }

  /// Long-press on a message: reply, copy, pin, see who read it, delete, report.
  Future<void> _actions(Json m, Json g) async {
    final mine = m.b('mine');
    final a = m.m('author');
    final text = m.so('body');
    await showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (g.b('canPost'))
            ListTile(
              leading: const Icon(Icons.reply_rounded),
              title: const Text('Reply'),
              onTap: () {
                Navigator.pop(ctx);
                setState(() => _replyTo = m);
                _focus.requestFocus();
              },
            ),
          if (text != null && text.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: const Text('Copy text'),
              onTap: () {
                Clipboard.setData(ClipboardData(text: text));
                Navigator.pop(ctx);
                toast(context, 'Copied');
              },
            ),
          if (g.b('admin'))
            ListTile(
              leading: const Icon(Icons.push_pin_outlined),
              title: Text(g.so('pinnedMessageId') == m.s('id') ? 'Unpin' : 'Pin for everyone'),
              onTap: () {
                Navigator.pop(ctx);
                final pin = g.so('pinnedMessageId') == m.s('id') ? '' : m.s('id');
                guard(context, () => ref.act((api) => api.put(_base, {'pinnedMessageId': pin}), refresh: [_path]));
              },
            ),
          if (mine)
            ListTile(
              leading: const Icon(Icons.done_all_rounded),
              title: const Text('Who has read it'),
              onTap: () {
                Navigator.pop(ctx);
                _readInfo(m);
              },
            ),
          if (!mine && a.so('id') != null)
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: Text('About ${a.s('name')}'),
              onTap: () {
                Navigator.pop(ctx);
                showPersonSheet(context, ref, a);
              },
            ),
          if (m.b('canDelete'))
            ListTile(
              leading: Icon(Icons.delete_outline, color: ctx.tones.danger),
              title: Text(mine ? 'Delete for everyone' : 'Delete (admin)', style: TextStyle(color: ctx.tones.danger)),
              onTap: () async {
                Navigator.pop(ctx);
                if (await confirm(context, title: 'Delete this message?', message: 'Everyone will see “Message removed”.', action: 'Delete', destructive: true) && mounted) {
                  await guard(context, () => ref.act((api) => api.delete('$_path/${m.s('id')}'), refresh: [_path, _groupsPath]));
                }
              },
            ),
          if (!mine) ...[
            const Divider(),
            ListTile(
              leading: const Icon(Icons.flag_outlined),
              title: const Text('Report message'),
              onTap: () {
                Navigator.pop(ctx);
                showReportSheet(context, ref, {'groupMessageId': m.s('id')},
                    what: 'this message', canBlock: !const {'teacher', 'admin'}.contains(a.s('role')), refresh: [_path]);
              },
            ),
          ],
        ]));
  }

  Future<void> _readInfo(Json m) async {
    await showAppSheet(context, builder: (ctx) => Consumer(builder: (ctx, ref, _) {
          final info = ref.watch(getJson('$_path/${m.s('id')}/info'));
          return AsyncView(info, compact: true, builder: (raw) {
            final d = (raw as Map).cast<String, dynamic>();
            Widget person(Json p) => Bleed(
                  child: ListTile(
                    contentPadding: tileInset,
                    leading: Avatar(name: p.s('name'), seed: p.so('id'), color: parseHex(p.so('avatarColor')), size: 36, photoVersion: p.i('photoVersion')),
                    title: Text(p.s('name')),
                    subtitle: p.t('at') == null ? null : Text(_listTime(p.t('at')!.toLocal()) == Fmt.time(p.t('at')!.toLocal()) ? 'Today ${Fmt.time(p.t('at')!.toLocal())}' : '${_listTime(p.t('at')!.toLocal())}, ${Fmt.time(p.t('at')!.toLocal())}'),
                  ),
                );
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Message info', style: ctx.text.titleLarge),
              const SizedBox(height: Space.sm),
              Row(children: [
                Icon(Icons.done_all_rounded, color: ctx.tones.info),
                const SizedBox(width: Space.sm),
                Text('Read by ${d.l('readBy').length}', style: ctx.text.titleSmall),
              ]),
              for (final p in d.l('readBy')) person(p),
              const SizedBox(height: Space.md),
              Row(children: [
                const Icon(Icons.done_rounded),
                const SizedBox(width: Space.sm),
                Text('Not read yet · ${d.l('notYet').length}', style: ctx.text.titleSmall),
              ]),
              for (final p in d.l('notYet')) person(p),
            ]);
          });
        }));
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(getJson(_path));
    final d = data.valueOrNull is Map ? (data.value as Map).cast<String, dynamic>() : null;
    final g = d?.m('group');
    final pinned = d?.mo('pinned');
    final typingNames = _typing.values.map((t) => t.$1).toList();
    final subtitle = typingNames.isNotEmpty
        ? (typingNames.length == 1 ? '${typingNames.first} is typing…' : typingNames.length == 2 ? '${typingNames[0]} and ${typingNames[1]} are typing…' : '${typingNames.length} people are typing…')
        : g == null
            ? null
            : '${g.i('memberCount')} member${g.i('memberCount') == 1 ? '' : 's'}${g.i('onlineCount') > 1 ? ' · ${g.i('onlineCount') - 1} online' : ''}';
    final name = g?.so('name') ?? widget.name;
    final members = _mention == null ? null : ref.watch(getJson(_membersPath)).valueOrNull;
    final suggestions = _mention == null
        ? const <Json>[]
        : asJsonList(members).where((p) => !p.b('me') && p.s('name').toLowerCase().startsWith(_mention!.toLowerCase())).take(5).toList();

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          borderRadius: BorderRadius.circular(Radii.md),
          onTap: g == null ? null : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => GroupInfoScreen(groupId: widget.groupId))),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
            child: Row(children: [
              GroupAvatar(name: name, kind: g?.s('kind') ?? 'project', size: 38),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (subtitle != null)
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.labelSmall?.copyWith(
                        color: typingNames.isNotEmpty ? context.colors.primary : context.colors.onSurfaceVariant,
                        fontStyle: typingNames.isNotEmpty ? FontStyle.italic : null,
                      ),
                    ),
                ]),
              ),
            ]),
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Group info',
            icon: const Icon(Icons.info_outline),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => GroupInfoScreen(groupId: widget.groupId))),
          ),
        ],
      ),
      body: Column(children: [
        if (pinned != null)
          Material(
            color: context.colors.surfaceContainerHigh,
            child: InkWell(
              onTap: () => showDialog<void>(
                context: context,
                builder: (ctx) => AlertDialog(
                  icon: const Icon(Icons.push_pin_rounded),
                  title: Text('Pinned · ${pinned.s('authorName')}'),
                  content: SelectableText(pinned.s('text')),
                  actions: [
                    if (g?.b('admin') ?? false)
                      TextButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          guard(context, () => ref.act((api) => api.put(_base, {'pinnedMessageId': ''}), refresh: [_path]));
                        },
                        child: const Text('Unpin'),
                      ),
                    FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
                  ],
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm),
                child: Row(children: [
                  Icon(Icons.push_pin_rounded, size: 18, color: context.colors.primary),
                  const SizedBox(width: Space.sm),
                  Expanded(
                    child: Text.rich(
                      TextSpan(children: [
                        TextSpan(text: '${pinned.s('authorName')}: ', style: const TextStyle(fontWeight: FontWeight.w600)),
                        TextSpan(text: pinned.s('text')),
                      ]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ]),
              ),
            ),
          ),
        Expanded(
          child: AsyncView(data, onRetry: () => ref.invalidate(getJson(_path)), builder: (raw) {
            final msgs = (raw as Map).cast<String, dynamic>().l('messages');
            if (msgs.isEmpty) return const EmptyState(icon: Icons.chat_outlined, title: 'No messages yet', message: 'Say hello to the group.');
            return ListView.builder(
              reverse: true,
              padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm),
              itemCount: msgs.length,
              itemBuilder: (_, i) {
                final idx = msgs.length - 1 - i;
                final m = msgs[idx];
                final prev = idx > 0 ? msgs[idx - 1] : null;
                final next = idx < msgs.length - 1 ? msgs[idx + 1] : null;
                final at = (m.t('createdAt') ?? DateTime.now()).toLocal();
                final prevAt = prev?.t('createdAt')?.toLocal();
                final newDay = prevAt == null || prevAt.day != at.day || prevAt.month != at.month || prevAt.year != at.year;
                final system = m.so('kind') == 'system';
                // Runs of messages by one person: their name on the first, their photo on the last.
                bool sameRun(Json? o) => o != null && o.so('kind') != 'system' && o.s('authorId') == m.s('authorId');
                final firstOfRun = newDay || !sameRun(prev);
                final lastOfRun = !sameRun(next) || (next?.t('createdAt')?.toLocal().day != at.day);
                return Readable(
                  child: Column(children: [
                    if (newDay) _DayChip(label: _dayLabel(at)),
                    if (system)
                      _SystemNote(text: m.s('body'))
                    else
                      _GroupMessage(
                        m: m,
                        firstOfRun: firstOfRun,
                        lastOfRun: lastOfRun,
                        groupId: widget.groupId,
                        onReply: (g?.b('canPost') ?? false) && !m.b('removed')
                            ? () {
                                HapticFeedback.selectionClick();
                                setState(() => _replyTo = m);
                                _focus.requestFocus();
                              }
                            : null,
                        onLongPress: g == null || m.b('removed') ? null : () => _actions(m, g),
                      ),
                  ]),
                );
              },
            );
          }),
        ),
        if (_sending) const LinearProgressIndicator(minHeight: 2),
        if (suggestions.isNotEmpty)
          Material(
            color: context.colors.surfaceContainer,
            child: Readable(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final p in suggestions)
                  ListTile(
                    dense: true,
                    leading: Avatar(name: p.s('name'), seed: p.so('id'), color: parseHex(p.so('avatarColor')), size: 28, photoVersion: p.i('photoVersion')),
                    title: Text(p.s('name')),
                    onTap: () => _insertMention(p.s('name').split(' ').first),
                  ),
              ]),
            ),
          ),
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.all(Space.sm),
            decoration: BoxDecoration(color: context.colors.surface, border: Border(top: BorderSide(color: context.colors.outlineVariant))),
            child: Readable(
              child: g != null && !g.b('canPost')
                  ? Padding(
                      padding: const EdgeInsets.all(Space.md),
                      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Icon(Icons.campaign_outlined, size: 18, color: context.colors.onSurfaceVariant),
                        const SizedBox(width: Space.sm),
                        const Flexible(child: Text('Only admins can send messages', textAlign: TextAlign.center)),
                      ]),
                    )
                  : Column(mainAxisSize: MainAxisSize.min, children: [
                      if (_replyTo != null) _ReplyDraft(m: _replyTo!, onClose: () => setState(() => _replyTo = null)),
                      _recording
                          ? VoiceRecorderBar(onDone: _voiceDone)
                          : ComposerBar(
                              controller: _c,
                              focusNode: _focus,
                              hint: 'Message ${name.length > 18 ? 'the group' : name}',
                              maxLines: 5,
                              leading: [IconButton(tooltip: 'Share a photo, file or poll', onPressed: _sending ? null : _attach, icon: const Icon(Icons.add_circle_outline))],
                              onMic: _mic,
                              onTyping: _onTyping,
                              onSend: (text) => _post({'body': text}),
                            ),
                    ]),
            ),
          ),
        ),
      ]),
    );
  }
}

class _DayChip extends StatelessWidget {
  const _DayChip({required this.label});
  final String label;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.sm),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 4),
          decoration: BoxDecoration(color: context.colors.surfaceContainerHighest, borderRadius: BorderRadius.circular(Radii.pill)),
          child: Text(label, style: context.text.labelSmall),
        ),
      );
}

/// "Priya added Sam" in the middle of the chat.
class _SystemNote extends StatelessWidget {
  const _SystemNote({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: Space.xl),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 6),
          decoration: BoxDecoration(
            color: context.tones.warning.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(Radii.sm),
          ),
          child: Text(text, textAlign: TextAlign.center, style: context.text.labelMedium?.copyWith(color: context.colors.onSurfaceVariant)),
        ),
      );
}

/// The message being answered, above the box, with an × to drop it.
class _ReplyDraft extends StatelessWidget {
  const _ReplyDraft({required this.m, required this.onClose});
  final Json m;
  final VoidCallback onClose;
  @override
  Widget build(BuildContext context) {
    final a = m.m('author');
    final color = m.b('mine') ? context.colors.primary : memberColor(context, m.s('authorId'));
    final kind = m.so('kind');
    final text = (m.so('body')?.isNotEmpty ?? false)
        ? m.s('body')
        : m.mo('poll') != null
            ? '📊 Poll'
            : kind == 'audio'
                ? '🎤 Voice message'
                : kind == 'image'
                    ? '📷 Photo'
                    : '📎 ${m.mo('file')?.s('name') ?? 'File'}';
    return Container(
      margin: const EdgeInsets.only(bottom: Space.sm),
      padding: const EdgeInsets.fromLTRB(Space.sm, Space.xs, 0, Space.xs),
      decoration: BoxDecoration(
        color: context.colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(Radii.sm),
        border: Border(left: BorderSide(color: color, width: 4)),
      ),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(m.b('mine') ? 'Replying to yourself' : 'Replying to ${a.s('name')}', style: context.text.labelMedium?.copyWith(color: color, fontWeight: FontWeight.w700)),
            Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.bodySmall),
          ]),
        ),
        IconButton(tooltip: 'Cancel reply', onPressed: onClose, icon: const Icon(Icons.close, size: 20)),
      ]),
    );
  }
}

/// One member's message: their name in their colour on the first of a run, their photo by the
/// last, a quoted reply, ticks on mine. Swipe right to reply; long-press for more.
class _GroupMessage extends ConsumerStatefulWidget {
  const _GroupMessage({required this.m, required this.firstOfRun, required this.lastOfRun, required this.groupId, this.onReply, this.onLongPress});
  final Json m;
  final bool firstOfRun, lastOfRun;
  final String groupId;
  final VoidCallback? onReply, onLongPress;

  @override
  ConsumerState<_GroupMessage> createState() => _GroupMessageState();
}

class _GroupMessageState extends ConsumerState<_GroupMessage> {
  double _drag = 0;

  @override
  Widget build(BuildContext context) {
    final m = widget.m;
    final mine = m.b('mine');
    final a = m.m('author');
    final nameColor = memberColor(context, m.s('authorId'));
    final fg = mine ? context.colors.onPrimary : context.colors.onSurface;
    final reply = m.mo('replyTo');
    final poll = m.mo('poll');

    Widget? top;
    if (!m.b('removed')) {
      top = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (!mine && widget.firstOfRun)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(
              '${a.s('name')}${a.s('role') == 'teacher' ? ' · Staff' : ''}',
              style: context.text.labelMedium?.copyWith(color: nameColor, fontWeight: FontWeight.w700),
            ),
          ),
        if (reply != null)
          Container(
            margin: const EdgeInsets.only(bottom: 6, top: 2),
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            decoration: BoxDecoration(
              color: fg.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(8),
              border: Border(left: BorderSide(color: mine ? fg : memberColor(context, reply.s('authorId')), width: 3)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(reply.s('authorName'), style: TextStyle(color: mine ? fg : memberColor(context, reply.s('authorId')), fontWeight: FontWeight.w700, fontSize: 12)),
              Text(reply.s('text'), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg.withValues(alpha: 0.85), fontSize: 13)),
            ]),
          ),
        if (poll != null)
          Container(
            margin: const EdgeInsets.only(bottom: 4),
            padding: const EdgeInsets.all(Space.sm),
            constraints: const BoxConstraints(minWidth: 240),
            decoration: BoxDecoration(color: context.colors.surface, borderRadius: BorderRadius.circular(Radii.sm)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.poll_outlined, size: 18, color: context.colors.primary),
                const SizedBox(width: 6),
                Expanded(child: Text(m.so('body') ?? 'Poll', style: context.text.titleSmall)),
              ]),
              const SizedBox(height: 6),
              PollView(
                poll: poll,
                onVote: (i) => guard(context,
                    () => ref.act((api) => api.post('$_groupsPath/${widget.groupId}/messages/${m.s('id')}/vote', {'option': i}), refresh: ['$_groupsPath/${widget.groupId}/messages'])),
              ),
            ]),
          ),
      ]);
    }

    // Ticks on my messages: ✓ sent, ✓✓ read by some, blue ✓✓ read by everyone.
    Widget? ticks;
    if (mine && !m.b('removed')) {
      final all = m.b('readByAll');
      final some = m.i('readCount') > 0;
      ticks = Icon(some ? Icons.done_all_rounded : Icons.done_rounded, size: 14, color: all ? const Color(0xFF7FD3FF) : fg.withValues(alpha: 0.7));
    }

    final bubble = m.b('removed')
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(border: Border.all(color: context.colors.outlineVariant), borderRadius: BorderRadius.circular(16)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.block, size: 16, color: context.colors.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(mine ? 'You deleted this message' : 'This message was deleted', style: context.text.bodySmall?.copyWith(fontStyle: FontStyle.italic)),
            ]),
          )
        : ChatBubble(
            // A poll's question is shown in the poll card, so the bubble doesn't repeat it.
            m: poll != null ? {...m, 'body': null} : m,
            mine: mine,
            top: top,
            meta: ticks,
          );

    final avatar = Avatar(name: a.s('name'), seed: a.so('id'), color: parseHex(a.so('avatarColor')), size: 30, photoVersion: a.i('photoVersion'));
    final row = Row(
      mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (!mine) ...[
          widget.lastOfRun ? GestureDetector(onTap: () => showPersonSheet(context, ref, a), child: avatar) : const SizedBox(width: 30),
          const SizedBox(width: 6),
        ],
        Flexible(child: GestureDetector(onLongPress: widget.onLongPress, child: bubble)),
      ],
    );

    return Padding(
      padding: EdgeInsets.only(top: widget.firstOfRun ? Space.sm : 2),
      child: GestureDetector(
        // Swipe right to reply.
        onHorizontalDragUpdate: widget.onReply == null ? null : (d) => setState(() => _drag = (_drag + d.delta.dx).clamp(0, 72)),
        onHorizontalDragEnd: widget.onReply == null
            ? null
            : (_) {
                if (_drag > 56) widget.onReply!();
                setState(() => _drag = 0);
              },
        child: Stack(alignment: Alignment.centerLeft, children: [
          if (_drag > 8)
            Opacity(
              opacity: (_drag / 56).clamp(0, 1),
              child: Icon(Icons.reply_rounded, color: context.colors.primary),
            ),
          AnimatedContainer(
            duration: Duration(milliseconds: _drag == 0 ? 180 : 0),
            transform: Matrix4.translationValues(_drag, 0, 0),
            child: row,
          ),
        ]),
      ),
    );
  }
}

// =============================================================================================
// Group info: details, settings, members and their roles.
// =============================================================================================

class GroupInfoScreen extends ConsumerWidget {
  const GroupInfoScreen({super.key, required this.groupId});
  final String groupId;

  String get _base => '$_groupsPath/$groupId';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(getJson(_base));
    final members = ref.watch(getJson('$_base/members'));
    final refresh = [_base, '$_base/members', '$_base/messages', _groupsPath];
    return Scaffold(
      appBar: AppBar(title: const Text('Group info')),
      body: AsyncView(info, onRetry: () => ref.invalidate(getJson(_base)), builder: (raw) {
        final g = (raw as Map).cast<String, dynamic>();
        final kind = g.s('kind');
        final admin = g.b('admin');
        final creator = g.mo('createdBy');
        return RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(getJson(_base));
            ref.invalidate(getJson('$_base/members'));
          },
          child: ListView(padding: Space.page.copyWith(bottom: Space.xxl), children: [
            Readable(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const SizedBox(height: Space.md),
                Center(child: GroupAvatar(name: g.s('name'), kind: kind, size: 96)),
                const SizedBox(height: Space.md),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Flexible(child: Text(g.s('name'), textAlign: TextAlign.center, style: context.text.headlineSmall)),
                  if (g.b('canEditInfo'))
                    IconButton(tooltip: 'Rename group', icon: const Icon(Icons.edit_outlined, size: 20), onPressed: () => _edit(context, ref, g, 'name', refresh)),
                ]),
                Text('${_groupKinds[kind]?.$1 ?? 'Group'} · ${g.i('memberCount')} member${g.i('memberCount') == 1 ? '' : 's'}',
                    textAlign: TextAlign.center, style: context.text.bodyMedium),
                const SizedBox(height: Space.lg),
                AppCard(
                  onTap: g.b('canEditDescription') ? () => _edit(context, ref, g, 'description', refresh) : null,
                  padding: const EdgeInsets.all(Space.md),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Description', style: context.text.labelMedium?.copyWith(color: context.colors.onSurfaceVariant)),
                        const SizedBox(height: 2),
                        Text(g.so('description') ?? (g.b('canEditDescription') ? 'Add a group description' : 'No description'),
                            style: g.so('description') == null ? context.text.bodyMedium?.copyWith(color: context.colors.primary) : context.text.bodyLarge),
                        if (creator != null || g.t('createdAt') != null) ...[
                          const SizedBox(height: Space.sm),
                          Text(
                            ['Created', if (creator != null) 'by ${creator.s('name')}', if (g.t('createdAt') != null) 'on ${DateFormat('d MMM y').format(g.t('createdAt')!.toLocal())}'].join(' '),
                            style: context.text.bodySmall,
                          ),
                        ],
                      ]),
                    ),
                    if (g.b('canEditDescription')) const Icon(Icons.chevron_right),
                  ]),
                ),
                if (admin) ...[
                  const SectionHeader('Group settings', subtitle: 'Only admins can change these.'),
                  AppCard(
                    padding: const EdgeInsets.symmetric(vertical: Space.xs),
                    child: Column(children: [
                      SwitchListTile(
                        title: const Text('Only admins can send messages'),
                        subtitle: const Text('Turn the group into announcements'),
                        value: g.b('announcementsOnly'),
                        onChanged: (v) => guard(context, () => withBusy(context, 'Saving…', () => ref.act((api) => api.put(_base, {'announcementsOnly': v}), refresh: refresh))),
                      ),
                      if (kind == 'project')
                        SwitchListTile(
                          title: const Text('Only admins can edit group info'),
                          subtitle: const Text('Name and description'),
                          value: g.b('infoAdminsOnly'),
                          onChanged: (v) => guard(context, () => withBusy(context, 'Saving…', () => ref.act((api) => api.put(_base, {'infoAdminsOnly': v}), refresh: refresh))),
                        ),
                    ]),
                  ),
                ],
                SectionHeader('${g.i('memberCount')} members', subtitle: g.i('onlineCount') > 0 ? '${g.i('onlineCount')} online now' : null),
                AppCard(
                  padding: const EdgeInsets.symmetric(vertical: Space.xs),
                  child: Column(children: [
                    if (g.b('canAddMembers'))
                      ListTile(
                        leading: IconTile(Icons.person_add_alt_1_rounded, color: context.colors.primary),
                        title: const Text('Add members'),
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _AddMembersScreen(groupId: groupId))),
                      ),
                    if (kind == 'club')
                      const ListTile(leading: Icon(Icons.info_outline), title: Text('Members join and leave through the club page')),
                    if (kind == 'course' || kind == 'department')
                      const ListTile(leading: Icon(Icons.info_outline), title: Text('Membership follows enrolment')),
                    AsyncView(members, compact: true, builder: (raw) {
                      return Column(children: [
                        for (final p in asJsonList(raw)) _MemberTile(p: p, g: g, groupId: groupId, refresh: refresh),
                      ]);
                    }),
                  ]),
                ),
                if (g.b('canLeave')) ...[
                  const SizedBox(height: Space.lg),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: context.tones.danger, minimumSize: const Size.fromHeight(48)),
                    onPressed: () async {
                      final owner = g.b('owner');
                      if (!await confirm(context,
                              title: 'Exit "${g.s('name')}"?',
                              message: owner ? 'You created this group. An admin (or the longest-standing member) takes over.' : 'You can be added again by an admin.',
                              action: 'Exit group',
                              destructive: true) ||
                          !context.mounted) {
                        return;
                      }
                      final ok = await guard(context, () => withBusy(context, 'Leaving…', () => ref.act((api) => api.delete('$_base/membership'), refresh: [_groupsPath])));
                      if (ok && context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
                    },
                    icon: const Icon(Icons.logout),
                    label: const Text('Exit group'),
                  ),
                ],
              ]),
            ),
          ]),
        );
      }),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, Json g, String field, List<String> refresh) async {
    final c = TextEditingController(text: g.so(field));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(field == 'name' ? 'Group name' : 'Description'),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLength: field == 'name' ? 80 : 500,
          maxLines: field == 'name' ? 1 : 4,
          textCapitalization: TextCapitalization.sentences,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await guard(context, () => withBusy(context, 'Saving…', () => ref.act((api) => api.put(_base, {field: c.text.trim()}), refresh: refresh)));
  }
}

class _MemberTile extends ConsumerWidget {
  const _MemberTile({required this.p, required this.g, required this.groupId, required this.refresh});
  final Json p, g;
  final String groupId;
  final List<String> refresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = p.b('me');
    final s = ref.watch(sessionProvider);
    final canManage = g.b('admin') && g.s('kind') == 'project' && !me;
    final seen = p.t('lastSeenAt');
    return ListTile(
      leading: Stack(clipBehavior: Clip.none, children: [
        Avatar(name: p.s('name'), seed: p.so('id'), color: parseHex(p.so('avatarColor')), size: 40, photoVersion: p.i('photoVersion')),
        if (p.b('online'))
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(color: context.tones.success, shape: BoxShape.circle, border: Border.all(color: context.colors.surface, width: 2)),
            ),
          ),
      ]),
      title: Text(me ? 'You' : p.s('name')),
      subtitle: Text([
        p.s('role') == 'teacher' ? 'Staff' : 'Student',
        if (!me && p.b('online')) 'online' else if (!me && seen != null) lastSeenText(seen),
      ].join(' · ')),
      trailing: p.b('owner')
          ? const StatusBadge('Creator', tone: Tone.primary, dense: true)
          : p.b('admin')
              ? const StatusBadge('Admin', tone: Tone.success, dense: true)
              : null,
      onTap: me
          ? null
          : () => showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                ListTile(
                  leading: Avatar(name: p.s('name'), seed: p.so('id'), color: parseHex(p.so('avatarColor')), size: 44, photoVersion: p.i('photoVersion')),
                  title: Text(p.s('name'), style: ctx.text.titleMedium),
                  subtitle: Text(p.so('department') ?? ''),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: Text('View ${p.s('name').split(' ').first}'),
                  onTap: () {
                    Navigator.pop(ctx);
                    showPersonSheet(context, ref, p);
                  },
                ),
                if ((s?.isStudent ?? false) && p.s('role') == 'student')
                  ListTile(
                    leading: const Icon(Icons.chat_bubble_outline_rounded),
                    title: Text('Message ${p.s('name').split(' ').first}'),
                    subtitle: const Text('Private chat'),
                    onTap: () {
                      Navigator.pop(ctx);
                      startChat(context, ref, p);
                    },
                  ),
                if (canManage && !p.b('owner'))
                  ListTile(
                    leading: Icon(p.b('admin') ? Icons.remove_moderator_outlined : Icons.add_moderator_outlined),
                    title: Text(p.b('admin') ? 'Dismiss as admin' : 'Make group admin'),
                    onTap: () {
                      Navigator.pop(ctx);
                      guard(
                        context,
                        () => withBusy(context, 'Saving…',
                            () => ref.act((api) => api.put('$_groupsPath/$groupId/members/${p.s('userId')}', {'admin': !p.b('admin')}), refresh: refresh)),
                      );
                    },
                  ),
                if (canManage && !p.b('owner'))
                  ListTile(
                    leading: Icon(Icons.person_remove_outlined, color: ctx.tones.danger),
                    title: Text('Remove ${p.s('name').split(' ').first}', style: TextStyle(color: ctx.tones.danger)),
                    onTap: () async {
                      Navigator.pop(ctx);
                      if (await confirm(context, title: 'Remove ${p.s('name')}?', action: 'Remove', destructive: true) && context.mounted) {
                        await guard(context,
                            () => withBusy(context, 'Removing…', () => ref.act((api) => api.delete('$_groupsPath/$groupId/members/${p.s('userId')}'), refresh: refresh)));
                      }
                    },
                  ),
              ])),
    );
  }
}

/// Admins add people: search, tick, add (everyone at once, in one "X added A, B and C" notice).
class _AddMembersScreen extends ConsumerStatefulWidget {
  const _AddMembersScreen({required this.groupId});
  final String groupId;

  @override
  ConsumerState<_AddMembersScreen> createState() => _AddMembersScreenState();
}

class _AddMembersScreenState extends ConsumerState<_AddMembersScreen> {
  final _picked = <String, Json>{};
  String _q = '';
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = '$_groupsPath/${widget.groupId}';
    final path = '$base/candidates?q=${Uri.encodeQueryComponent(_q)}';
    final people = ref.watch(getJson(path));
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Add members'),
          Text(_picked.isEmpty ? 'Pick people to add' : '${_picked.length} selected', style: context.text.labelSmall),
        ]),
      ),
      floatingActionButton: _picked.isEmpty
          ? null
          : FloatingActionButton.extended(
              heroTag: null,
              icon: const Icon(Icons.check),
              label: Text('Add ${_picked.length}'),
              onPressed: () async {
                final ok = await guard(
                  context,
                  () => withBusy(context, 'Adding…', () => ref.act((api) => api.post('$base/members', {'userIds': _picked.keys.toList()}),
                      refresh: [base, '$base/members', '$base/messages', _groupsPath])),
                  success: _picked.length == 1 ? '${_picked.values.first.s('name')} added' : '${_picked.length} people added',
                );
                if (ok && context.mounted) Navigator.pop(context);
              },
            ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.md, Space.sm),
          child: Readable(
            child: SearchField(
              hint: 'Search by name or department',
              onChanged: (v) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 300), () => setState(() => _q = v.trim()));
              },
            ),
          ),
        ),
        Expanded(
          child: AsyncView(people, onRetry: () => ref.invalidate(getJson(path)), builder: (raw) {
            final list = asJsonList(raw);
            if (list.isEmpty) return const EmptyState(icon: Icons.person_search_outlined, title: 'No one else to add', compact: true);
            return ListView.builder(
              padding: const EdgeInsets.only(bottom: 96),
              itemCount: list.length,
              itemBuilder: (_, i) {
                final p = list[i];
                final on = _picked.containsKey(p.s('userId'));
                return Readable(
                  child: CheckboxListTile(
                    value: on,
                    onChanged: (_) => setState(() => on ? _picked.remove(p.s('userId')) : _picked[p.s('userId')] = p),
                    secondary: Avatar(name: p.s('name'), seed: p.so('id'), color: parseHex(p.so('avatarColor')), photoVersion: p.i('photoVersion')),
                    title: Text(p.s('name')),
                    subtitle: Text([p.s('role') == 'teacher' ? 'Staff' : 'Student', if (p.so('department') != null) p.s('department')].join(' · ')),
                  ),
                );
              },
            );
          }),
        ),
      ]),
    );
  }
}
