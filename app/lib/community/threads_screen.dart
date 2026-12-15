import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../ui/components.dart';
import '../ui/attach.dart';
import '../ui/composer.dart';
import '../ui/media.dart';
import 'safety.dart';

const _threadsPath = '/community/threads';

/// The chat open on screen right now, if any (its new-message banners are skipped).
String? openThreadId;

/// Chat icon in the top bar for students: opens every chat, with a badge for chat requests waiting
/// for an answer.
class ChatsButton extends ConsumerStatefulWidget {
  const ChatsButton({super.key});

  @override
  ConsumerState<ChatsButton> createState() => _ChatsButtonState();
}

class _ChatsButtonState extends ConsumerState<ChatsButton> {
  StreamSubscription<RealtimeEvent>? _sub;

  @override
  void initState() {
    super.initState();
    // A new request, message or "accepted" notice refreshes the badge right away.
    _sub = ref.read(realtimeProvider).ofType('NOTIFICATION').listen((e) {
      if ('${e.data}'.contains('thread:')) ref.invalidate(getJson(_threadsPath));
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = asJsonList(ref.watch(getJson(_threadsPath)).valueOrNull);
    final requests = list.where((t) => t.s('status') == 'pending' && !t.b('requestedByMe')).length;
    return IconButton(
      tooltip: requests > 0 ? 'Chats · $requests request${requests == 1 ? '' : 's'}' : 'Chats',
      icon: Badge(isLabelVisible: requests > 0, label: Text('$requests'), child: const Icon(Icons.chat_bubble_outline_rounded)),
      onPressed: () {
        ref.invalidate(getJson(_threadsPath));
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ThreadsScreen()));
      },
    );
  }
}

/// Opens a chat with another student (creating it if needed). Nothing reaches them until the first
/// message, which they see as a chat request.
Future<void> startChat(BuildContext context, WidgetRef ref, Json person) async {
  Json? t;
  await guard(context, () async {
    final r = await withBusy(context, 'Opening chat…', () => ref.act((api) => api.post('/community/chats', {'userId': person.s('id')}), refresh: [_threadsPath]));
    if (r is Map) t = r.cast<String, dynamic>();
  });
  if (t == null || !context.mounted) return;
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => ThreadScreen(id: t!.s('id'), title: person.s('name'))));
}

/// A person's card, opened by tapping their name or photo. The ⋮ menu offers Chat between students.
Future<void> showPersonSheet(BuildContext context, WidgetRef ref, Json person) async {
  final s = ref.read(sessionProvider);
  if (person.b('anonymous') || person.so('id') == null || s == null) return;
  final me = person.s('id') == s.id;
  final canChat = !me && s.isStudent && person.s('role') == 'student';
  final role = person.s('role');
  final dept = person.so('department');
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.sm, Space.lg),
        child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Avatar(name: person.s('name'), seed: person.so('id'), color: parseHex(person.so('avatarColor')), size: 64, photoVersion: person.i('photoVersion')),
          const SizedBox(width: Space.md),
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SizedBox(height: Space.xs),
              Text(person.s('name'), style: ctx.text.titleLarge),
              const SizedBox(height: 2),
              Text(
                [role == 'teacher' ? 'Staff' : role == 'admin' ? 'Admin' : 'Student', if (dept != null && dept.isNotEmpty) dept].join(' · '),
                style: ctx.text.bodyMedium?.copyWith(color: ctx.colors.onSurfaceVariant),
              ),
              if (me) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text('This is you', style: ctx.text.labelMedium)),
            ]),
          ),
          if (canChat)
            PopupMenuButton<String>(
              tooltip: 'More',
              icon: const Icon(Icons.more_vert),
              onSelected: (v) {
                if (v != 'chat') return;
                Navigator.of(ctx).pop();
                startChat(context, ref, person);
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'chat', child: ListTile(leading: Icon(Icons.chat_bubble_outline_rounded), title: Text('Chat'), contentPadding: EdgeInsets.zero)),
              ],
            ),
        ]),
      ),
    ),
  );
}

/// Every private conversation: chat requests waiting for you first, then your chats (student chats
/// and lost & found conversations). Only the two people in a conversation can read it.
class ThreadsScreen extends ConsumerWidget {
  const ThreadsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(getJson(_threadsPath));
    return Scaffold(
      appBar: AppBar(title: const Text('Chats')),
      body: AsyncView(t, onRetry: () => ref.invalidate(getJson(_threadsPath)), builder: (raw) {
        final list = asJsonList(raw);
        if (list.isEmpty) {
          return const EmptyState(
            icon: Icons.chat_bubble_outline_rounded,
            title: 'No chats yet',
            message: "Tap a student's name or photo in Community, then ⋮ → Chat. They can reply once they accept your request.",
          );
        }
        final requests = list.where((x) => x.s('status') == 'pending' && !x.b('requestedByMe')).toList();
        final rest = list.where((x) => !requests.contains(x)).toList();
        Widget tile(Json x) {
          final w = x.m('with');
          final sent = x.s('status') == 'pending' && x.b('requestedByMe');
          final incoming = requests.contains(x);
          return ListTile(
            leading: Avatar(name: w.s('name'), seed: w.so('id'), color: parseHex(w.so('avatarColor')), photoVersion: w.i('photoVersion')),
            title: Text(w.s('name')),
            subtitle: Text(
              incoming ? 'Wants to chat' : sent ? 'Request sent · waiting for them to accept' : (x.so('lastMessage') ?? (x.b('chat') ? 'Chat' : x.s('subject'))),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: incoming
                ? const StatusBadge('Request', tone: Tone.primary, dense: true)
                : x.t('lastMessageAt') == null
                    ? null
                    : Text(Fmt.relative(x.t('lastMessageAt')!), style: context.text.labelSmall),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ThreadScreen(id: x.s('id'), title: w.s('name')))),
            // Long-press: report or block straight from the list; a blocked person's chat leaves the list at once.
            onLongPress: () => showSafetyActions(context, ref, {'threadId': x.s('id')}, what: 'this chat', who: w.s('name')),
          );
        }

        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(getJson(_threadsPath)),
          child: ListView(padding: const EdgeInsets.only(bottom: Space.xl), children: [
            if (requests.isNotEmpty) ...[
              const Readable(child: SectionHeader('Chat requests', subtitle: 'They can’t see your reply until you accept.', padding: EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.xs))),
              for (final x in requests) Readable(child: tile(x)),
              if (rest.isNotEmpty) const Readable(child: SectionHeader('Chats', padding: EdgeInsets.fromLTRB(Space.md, Space.lg, Space.md, Space.xs))),
            ],
            for (final x in rest) Readable(child: tile(x)),
          ]),
        );
      }),
    );
  }
}

class ThreadScreen extends ConsumerStatefulWidget {
  const ThreadScreen({super.key, required this.id, required this.title});
  final String id, title;

  @override
  ConsumerState<ThreadScreen> createState() => _ThreadScreenState();
}

/// "last seen 7:42 PM" today, otherwise "last seen 12 Dec, 7:42 PM" (with the year if it's not this year).
String lastSeenText(DateTime at, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final t = at.toLocal();
  final time = Fmt.time(t);
  if (t.year == n.year && t.month == n.month && t.day == n.day) return 'last seen $time';
  final date = t.year == n.year ? DateFormat('d MMM').format(t) : DateFormat('d MMM y').format(t);
  return 'last seen $date, $time';
}

class _ThreadScreenState extends ConsumerState<ThreadScreen> {
  final _c = TextEditingController();
  final _subs = <StreamSubscription<RealtimeEvent>>[];
  Timer? _typingOff, _presence;
  DateTime? _sentTypingAt;
  bool _theyType = false, _recording = false, _sendingFile = false;

  String get _path => '/community/threads/${widget.id}/messages';
  String get _info => '/community/threads/${widget.id}';

  @override
  void initState() {
    super.initState();
    openThreadId = widget.id;
    final rt = ref.read(realtimeProvider);
    // New messages and "accepted" notices arrive as inbox notifications linking to this thread.
    _subs.add(rt.ofType('NOTIFICATION').listen((e) {
      if ('${e.data}'.contains(widget.id)) {
        if (mounted) setState(() => _theyType = false);
        ref.invalidate(getJson(_path));
        ref.invalidate(getJson(_info));
      }
    }));
    _subs.add(rt.ofType('TYPING').listen((e) {
      if (e.data['threadId'] != widget.id || !mounted) return;
      setState(() => _theyType = true);
      _typingOff?.cancel();
      _typingOff = Timer(const Duration(seconds: 5), () {
        if (mounted) setState(() => _theyType = false);
      });
    }));
    // Online / last seen changes while the chat is open.
    _presence = Timer.periodic(const Duration(seconds: 30), (_) => ref.invalidate(getJson(_info)));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _typingOff?.cancel();
    _presence?.cancel();
    if (openThreadId == widget.id) openThreadId = null;
    _c.dispose();
    super.dispose();
  }

  /// Tells the other person "typing…", at most every 3 seconds.
  void _typing() {
    final now = DateTime.now();
    if (_sentTypingAt != null && now.difference(_sentTypingAt!) < const Duration(seconds: 3)) return;
    _sentTypingAt = now;
    ref.read(apiProvider).post('$_info/typing').catchError((Object _) => null);
  }

  Future<void> _answer(bool accept) async {
    if (!accept &&
        !await confirm(context,
            title: 'Decline this chat?', message: "They won't be told, and they can't send you more messages in this chat.", action: 'Decline', destructive: true)) {
      return;
    }
    if (!mounted) return;
    final ok = await guard(
      context,
      () => withBusy(context, accept ? 'Accepting…' : 'Declining…',
          () => ref.act((api) => api.post('$_info/${accept ? 'accept' : 'decline'}'), refresh: [_info, _threadsPath])),
      success: accept ? 'Chat accepted' : null,
    );
    if (ok && !accept && mounted) Navigator.of(context).pop();
  }

  Future<bool> _post(Map<String, Object?> body) =>
      guard(context, () => ref.act((api) => api.post(_path, body), refresh: [_path, _info, _threadsPath]));

  /// Uploads [bytes] for this chat only and sends it.
  Future<void> _sendBytes(String name, Uint8List bytes, {String? kind, Map<String, Object?> extra = const {}}) async {
    if (bytes.length > maxUploadBytes) {
      toast(context, 'Files can be up to ${maxUploadBytes ~/ 1048576} MB');
      return;
    }
    setState(() => _sendingFile = true);
    try {
      await guard(context, () async {
        final f = await ref.read(apiProvider).upload('/me/files', fileName: name, bytes: bytes, fields: {'purpose': 'chat'}) as Map;
        await ref.act((api) => api.post(_path, {'fileId': f['id'], 'kind': ?kind, ...extra}), refresh: [_path, _info, _threadsPath]);
      });
    } finally {
      if (mounted) setState(() => _sendingFile = false);
    }
  }

  Future<void> _attach() async {
    final choice = await pickAttachment(context, ref);
    if (choice == null || !mounted) return;
    switch (choice) {
      case PickedBytes(:final name, :final bytes):
        await _sendBytes(name, bytes);
      case PickedLockerFile(:final id):
        setState(() => _sendingFile = true);
        try {
          await _post({'fileId': id});
        } finally {
          if (mounted) setState(() => _sendingFile = false);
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

  @override
  Widget build(BuildContext context) {
    final msgs = ref.watch(getJson(_path));
    final info = ref.watch(getJson(_info)).valueOrNull;
    final t = info is Map ? info.cast<String, dynamic>() : null;
    final w = t?.m('with');
    final title = (w != null && w.s('name').isNotEmpty) ? w.s('name') : widget.title;
    final chat = t?.b('chat') ?? false;
    final status = t?.s('status') ?? 'accepted';
    final incoming = status == 'pending' && !(t?.b('requestedByMe') ?? true);
    final canSend = t?.b('canSend') ?? false;
    final accepted = chat && status == 'accepted';
    final seen = t?.t('lastSeenAt');
    final presence = !accepted
        ? null
        : _theyType
            ? 'typing…'
            : (t?.b('online') ?? false)
                ? 'Online'
                : seen != null
                    ? lastSeenText(seen)
                    : null;

    Widget banner(String text) => Container(
          width: double.infinity,
          padding: const EdgeInsets.all(Space.sm),
          color: context.colors.surfaceContainerHighest.withValues(alpha: 0.5),
          child: Text(text, textAlign: TextAlign.center, style: context.text.labelSmall),
        );

    Widget avatar(double size) => w == null
        ? SizedBox(width: size)
        : Avatar(name: w.s('name'), seed: w.so('id'), color: parseHex(w.so('avatarColor')), size: size, photoVersion: w.i('photoVersion'));

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          borderRadius: BorderRadius.circular(Radii.md),
          onTap: w == null ? null : () => showPersonSheet(context, ref, w),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
            child: Row(children: [
              if (w != null) ...[avatar(38), const SizedBox(width: 10)],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (presence != null)
                    Text(
                      presence,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.labelSmall?.copyWith(
                        color: _theyType || presence == 'Online' ? context.colors.primary : context.colors.onSurfaceVariant,
                        fontStyle: _theyType ? FontStyle.italic : null,
                      ),
                    ),
                ]),
              ),
            ]),
          ),
        ),
        actions: [
          IconButton(
              tooltip: 'Refresh',
              onPressed: () {
                ref.invalidate(getJson(_path));
                ref.invalidate(getJson(_info));
              },
              icon: const Icon(Icons.refresh)),
          SafetyMenu(
            target: {'threadId': widget.id},
            what: 'this conversation',
            who: title,
            onBlocked: () {
              if (context.mounted) Navigator.of(context).pop();
            },
          ),
        ],
      ),
      body: Column(children: [
        if (t == null || !chat) banner('Private. Meet somewhere public on campus for hand-overs.'),
        if (accepted) banner('Private chat. Only the two of you can read it.'),
        if (chat && status == 'pending' && !incoming)
          banner(canSend ? 'Your first message is sent as a chat request. $title can reply once they accept.' : 'Request sent. You can write again once $title accepts.'),
        Expanded(
          child: AsyncView(msgs, onRetry: () => ref.invalidate(getJson(_path)), builder: (raw) {
            final list = asJsonList(raw);
            if (list.isEmpty) {
              return EmptyState(icon: Icons.waving_hand_outlined, title: 'Say hello', message: chat ? 'Introduce yourself and say why you want to chat.' : 'Start the conversation.');
            }
            return ListView.builder(
              reverse: true,
              padding: const EdgeInsets.all(Space.md),
              itemCount: list.length,
              itemBuilder: (_, i) {
                final idx = list.length - 1 - i;
                final m = list[idx];
                final mine = m.b('mine');
                // Their photo beside the last message of each run of their messages.
                final lastOfRun = idx == list.length - 1 || list[idx + 1].b('mine') != mine;
                return Readable(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: lastOfRun ? Space.sm : 3),
                    child: Row(
                      mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (!mine) ...[lastOfRun ? avatar(30) : const SizedBox(width: 30), const SizedBox(width: 6)],
                        Flexible(child: ChatBubble(m: m, mine: mine)),
                      ],
                    ),
                  ),
                );
              },
            );
          }),
        ),
        if (_sendingFile) const LinearProgressIndicator(minHeight: 2),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(Space.sm),
            child: Readable(
              child: incoming
                  ? Column(mainAxisSize: MainAxisSize.min, children: [
                      Padding(
                        padding: const EdgeInsets.only(bottom: Space.sm),
                        child: Text('$title wants to chat with you. Accept to reply.', textAlign: TextAlign.center, style: context.text.bodyMedium),
                      ),
                      Row(children: [
                        Expanded(child: OutlinedButton(onPressed: () => _answer(false), child: const Text('Decline'))),
                        const SizedBox(width: Space.sm),
                        Expanded(child: FilledButton(onPressed: () => _answer(true), child: const Text('Accept'))),
                      ]),
                    ])
                  : t != null && !canSend
                      ? const SizedBox.shrink()
                      : _recording
                          ? VoiceRecorderBar(onDone: _voiceDone)
                          : ComposerBar(
                              controller: _c,
                              maxLines: 4,
                              // Photos, files and voice messages once both have agreed to talk (and in lost & found chats).
                              leading: [
                                if (accepted || !chat)
                                  IconButton(tooltip: 'Attach a photo or file', onPressed: _sendingFile ? null : _attach, icon: const Icon(Icons.attach_file_rounded)),
                              ],
                              onMic: accepted || !chat ? _mic : null,
                              onTyping: accepted ? _typing : null,
                              onSend: (text) => _post({'body': text}),
                            ),
            ),
          ),
        ),
      ]),
    );
  }
}

/// One message: text, a photo (tap to see it big), a file (tap to read it) or a voice message.
class ChatBubble extends ConsumerWidget {
  const ChatBubble({super.key, required this.m, required this.mine, this.top, this.meta, this.color});
  final Json m;
  final bool mine;

  /// Above the content: a group member's name, a quoted message.
  final Widget? top;

  /// After the time: read ticks in groups.
  final Widget? meta;

  /// Bubble colour (defaults to primary for mine, a surface tone for theirs).
  final Color? color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fg = mine ? context.colors.onPrimary : context.colors.onSurface;
    final file = m.mo('file');
    final kind = m.so('kind');
    final body = m.so('body');
    final isImage = file != null && kind == 'image';

    Widget content() {
      if (file == null) return const SizedBox.shrink();
      final id = file.s('id'), name = file.s('name'), type = file.s('contentType'), size = file.i('size');
      if (kind == 'audio') {
        return AudioBubble(fileId: id, durationMs: m.i('durationMs'), waveform: [for (final v in (m['waveform'] as List? ?? const [])) (v as num).toInt()], mine: mine);
      }
      if (isImage) {
        return Semantics(
          label: 'Photo. Tap to see it full size.',
          child: GestureDetector(
            onTap: () => openFileViewer(context, id: id, name: name, type: type, size: size),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240, maxHeight: 300, minWidth: 120, minHeight: 90),
                child: FutureBuilder<Uint8List>(
                  future: fileBytes(ref.read(apiProvider), id),
                  builder: (_, snap) => snap.hasData && snap.data!.isNotEmpty
                      ? Image.memory(snap.data!, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox(width: 160, height: 120, child: Icon(Icons.broken_image_outlined)))
                      : Container(width: 200, height: 150, color: fg.withValues(alpha: 0.08), child: Center(child: CircularProgressIndicator(strokeWidth: 2, color: fg))),
                ),
              ),
            ),
          ),
        );
      }
      return InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => openFileViewer(context, id: id, name: name, type: type, size: size),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 260),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: fg.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(10)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(iconForFile(name, type), color: fg, size: 30),
            const SizedBox(width: 10),
            Flexible(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
                Text('${Fmt.bytes(size)} · Tap to open', style: TextStyle(color: fg.withValues(alpha: 0.75), fontSize: 12)),
              ]),
            ),
          ]),
        ),
      );
    }

    return Container(
      constraints: const BoxConstraints(maxWidth: 420),
      padding: isImage ? const EdgeInsets.all(4) : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: color ?? (mine ? context.colors.primary : context.colors.surfaceContainerHighest),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (top != null) Padding(padding: isImage ? const EdgeInsets.fromLTRB(8, 4, 8, 0) : EdgeInsets.zero, child: top),
        content(),
        if (body != null && body.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(isImage ? 8 : 0, file != null ? 6 : 0, isImage ? 8 : 0, 0),
            child: Text(body, style: TextStyle(color: fg)),
          ),
        const SizedBox(height: 2),
        Padding(
          padding: isImage ? const EdgeInsets.fromLTRB(8, 0, 8, 4) : EdgeInsets.zero,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(Fmt.time((m.t('createdAt') ?? DateTime.now()).toLocal()),
                style: context.text.labelSmall?.copyWith(fontSize: 10, color: fg.withValues(alpha: 0.7))),
            if (meta != null) ...[const SizedBox(width: 4), meta!],
          ]),
        ),
      ]),
    );
  }
}
