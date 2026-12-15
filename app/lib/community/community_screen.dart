import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../shell/app_shell.dart';
import '../ui/components.dart';
import '../ui/composer.dart';
import 'clubs_screen.dart';
import 'events_screen.dart';
import 'groups_screen.dart';
import 'interactive.dart';
import 'lost_found_screen.dart';
import 'safety.dart';
import 'threads_screen.dart';
import '../shell/shell_chrome.dart';

const postCategories = {
  'announcement': ('Announcements', Icons.campaign_outlined),
  'notice': ('Notices', Icons.push_pin_outlined),
  'discussion': ('Discussion', Icons.chat_bubble_outline),
  'question': ('Questions', Icons.help_outline),
  'poll': ('Polls', Icons.poll_outlined),
  'event': ('Events', Icons.event_outlined),
};

class CommunityScreen extends ConsumerWidget {
  const CommunityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          leading: shellLeading(context),
          title: const Text('Community'),
          actions: const [ShellActions()],
          bottom: const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.center, // centred when the tabs fit; scrolls on narrow phones
            tabs: [
              Tab(icon: Icon(Icons.dynamic_feed_outlined, size: 20), iconMargin: EdgeInsets.only(bottom: 2), text: 'Feed'),
              Tab(icon: Icon(Icons.forum_outlined, size: 20), iconMargin: EdgeInsets.only(bottom: 2), text: 'Groups'),
              Tab(icon: Icon(Icons.event_outlined, size: 20), iconMargin: EdgeInsets.only(bottom: 2), text: 'Events'),
              Tab(icon: Icon(Icons.diversity_3_outlined, size: 20), iconMargin: EdgeInsets.only(bottom: 2), text: 'Clubs'),
              Tab(icon: Icon(Icons.travel_explore_outlined, size: 20), iconMargin: EdgeInsets.only(bottom: 2), text: 'Lost & found'),
            ],
          ),
        ),
        body: const TabBarView(children: [FeedView(), GroupsView(), EventsView(), ClubsView(), LostFoundView()]),
      ),
    );
  }
}

// ---- Feed ------------------------------------------------------------------------------------

class FeedView extends ConsumerStatefulWidget {
  const FeedView({super.key});

  @override
  ConsumerState<FeedView> createState() => _FeedViewState();
}

class _FeedViewState extends ConsumerState<FeedView> {
  String? _cat;
  bool _fabWide = true;

  String get _path => _cat == null ? '/community/posts' : '/community/posts?category=$_cat';

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    // Signing out: this screen is still fading away for a moment with no account.
    if (s == null) return const SizedBox.shrink();
    final posts = ref.watch(getJson(_path));
    final raw = posts.valueOrNull;
    final feed = raw == null ? null : asJsonList(raw);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: null,
        onPressed: () {
          haptic(ref, Buzz.light);
          _compose(context, s);
        },
        isExtended: _fabWide,
        icon: const Icon(Icons.edit_outlined),
        label: const Text('Post'),
      ),
      body: NotificationListener<UserScrollNotification>(
        onNotification: (n) {
          final wide = n.direction != ScrollDirection.reverse;
          if (n.direction != ScrollDirection.idle && wide != _fabWide) setState(() => _fabWide = wide);
          return false;
        },
        child: RefreshIndicator(
          onRefresh: () async => ref.invalidate(getJson(_path)),
          // Built lazily: only the posts on screen exist, however long the feed is.
          child: ListView.builder(
            padding: Space.page.copyWith(bottom: 96),
            itemCount: 1 + (feed?.length ?? 0),
            itemBuilder: (context, i) => i > 0
                ? Readable(
                    child: StaggeredIn(
                      key: ValueKey('${_cat}_${feed![i - 1].s('id')}'),
                      index: i - 1,
                      child: PostCard(post: feed[i - 1], path: _path),
                    ),
                  )
                : Readable(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          height: 40,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(right: Space.sm),
                                child: ChoiceChip(
                                  label: const Text('All'),
                                  selected: _cat == null,
                                  onSelected: (_) {
                                    haptic(ref);
                                    setState(() => _cat = null);
                                  },
                                ),
                              ),
                              for (final e in postCategories.entries)
                                Padding(
                                  padding: const EdgeInsets.only(right: Space.sm),
                                  child: ChoiceChip(
                                    avatar: Icon(e.value.$2, size: 16),
                                    label: Text(e.value.$1),
                                    selected: _cat == e.key,
                                    onSelected: (_) {
                                      haptic(ref);
                                      setState(() => _cat = e.key);
                                    },
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (s.isTeacher || s.isAdmin)
                          Padding(
                            padding: const EdgeInsets.only(top: Space.sm),
                            child: Wrap(
                              spacing: Space.xs,
                              children: [
                                TextButton.icon(
                                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ModerationScreen())),
                                  icon: const Icon(Icons.shield_outlined),
                                  label: const Text('Moderation queue'),
                                ),
                                TextButton.icon(
                                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ReportsReviewScreen())),
                                  icon: const Icon(Icons.report_outlined),
                                  label: const Text('Reports about people'),
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(height: Space.md),
                        if (feed == null || feed.isEmpty)
                          AsyncView(
                            posts,
                            onRetry: () => ref.invalidate(getJson(_path)),
                            builder: (_) {
                              return const EmptyState(icon: Icons.forum_outlined, title: 'Nothing here yet', message: 'Start the conversation.');
                            },
                          ),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Future<void> _compose(BuildContext context, Session s) async {
    var cat = 'discussion';
    var anon = false;
    final title = TextEditingController();
    final body = TextEditingController();
    final options = [TextEditingController(), TextEditingController()];
    final allowed = postCategories.keys.where((k) => (k != 'announcement' && k != 'notice') || !s.isStudent).toList();
    await showAppSheet(
      context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('New post', style: ctx.text.titleLarge),
              const SizedBox(height: Space.md),
              Wrap(
                spacing: Space.sm,
                runSpacing: Space.sm,
                children: [
                  for (final k in allowed)
                    ChoiceChip(
                      avatar: Icon(postCategories[k]!.$2, size: 16),
                      label: Text(postCategories[k]!.$1),
                      selected: cat == k,
                      onSelected: (_) => set(() => cat = k),
                    ),
                ],
              ),
              const SizedBox(height: Space.md),
              TextField(
                controller: title,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: cat == 'poll' ? 'Question' : 'Title',
                  suffixIcon: EmojiButton(controller: title),
                ),
              ),
              const SizedBox(height: Space.md),
              TextField(
                controller: body,
                maxLines: 5,
                minLines: 2,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: 'Details (optional)',
                  suffixIcon: EmojiButton(controller: body),
                ),
              ),
              if (cat == 'poll') ...[
                const SizedBox(height: Space.md),
                for (var i = 0; i < options.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.sm),
                    child: TextField(
                      controller: options[i],
                      decoration: InputDecoration(labelText: 'Option ${i + 1}'),
                    ),
                  ),
                if (options.length < 6)
                  TextButton.icon(
                    onPressed: () => set(() => options.add(TextEditingController())),
                    icon: const Icon(Icons.add),
                    label: const Text('Add option'),
                  ),
              ],
              if (s.isStudent && cat != 'event')
                Bleed(
                  child: SwitchListTile(
                    contentPadding: tileInset,
                    title: const Text('Post anonymously'),
                    subtitle: const Text('Others see "Anonymous student". Moderators can still see who posted if it\'s reported.'),
                    value: anon,
                    onChanged: (v) => set(() => anon = v),
                  ),
                ),
              const SizedBox(height: Space.md),
              Text('Be kind. Posts reported by three people are hidden until a moderator reviews them.', style: ctx.text.bodySmall),
              const SizedBox(height: Space.md),
              PrimaryButton(
                label: 'Post',
                icon: Icons.send,
                onPressed: () async {
                  final ok = await guard(
                    ctx,
                    () => ref.act(
                      (api) => api.post('/community/posts', {
                        'category': cat,
                        'title': title.text.trim(),
                        'body': body.text.trim(),
                        'anonymous': anon,
                        if (cat == 'poll') 'pollOptions': options.map((o) => o.text.trim()).where((o) => o.isNotEmpty).toList(),
                      }),
                      refresh: [_path, '/community/posts'],
                    ),
                  );
                  if (ok && ctx.mounted) Navigator.pop(ctx);
                },
              ),
            ],
          );
        },
      ),
    );
  }
}

class AuthorLine extends ConsumerWidget {
  const AuthorLine({super.key, required this.author, required this.at, this.trailing});
  final Json author;
  final DateTime? at;
  final Widget? trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = author.s('role');
    // Tapping a name or photo opens the person's card (Chat lives in its ⋮ menu). Anonymous posts stay closed.
    final tappable = !author.b('anonymous') && author.so('id') != null;
    return Row(
      children: [
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(Radii.sm),
            onTap: tappable ? () => showPersonSheet(context, ref, author) : null,
            child: Row(children: [
        Avatar(
          name: author.s('name'),
          seed: author.so('id'),
          color: parseHex(author.so('avatarColor')),
          size: 32,
          anonymous: author.b('anonymous'),
          photoVersion: author.i('photoVersion'),
        ),
        const SizedBox(width: Space.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(author.s('name'), style: context.text.labelLarge, overflow: TextOverflow.ellipsis),
                  ),
                  if (role == 'teacher' || role == 'admin')
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: StatusBadge(role == 'teacher' ? 'Staff' : 'Admin', tone: Tone.primary, dense: true),
                    ),
                ],
              ),
              if (at != null) Text(Fmt.relative(at!), style: context.text.labelSmall?.copyWith(color: context.colors.onSurfaceVariant)),
            ],
          ),
        ),
            ]),
          ),
        ),
        ?trailing,
      ],
    );
  }
}

class PostCard extends ConsumerStatefulWidget {
  const PostCard({super.key, required this.post, required this.path, this.full = false});
  final Json post;
  final String path;
  final bool full;

  @override
  ConsumerState<PostCard> createState() => _PostCardState();
}

class _PostCardState extends ConsumerState<PostCard> {
  final _like = LikeController();
  int _hearts = 0;

  void _open() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PostScreen(id: widget.post.s('id'))));

  @override
  Widget build(BuildContext context) {
    final p = widget.post;
    final full = widget.full;
    final cat = postCategories[p.s('category')];
    final poll = p.mo('poll');
    final refresh = [widget.path, '/community/posts', '/community/posts/${p.s('id')}'];
    // Staff post class and safety notices, so they can be reported but not blocked.
    final blockable = !const {'teacher', 'admin'}.contains(p.m('author').s('role'));
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.md),
      child: Pressable(
        onTap: full ? null : _open,
        // Double-tap anywhere on a post to like it.
        onDoubleTap: () {
          _like.likeIfNot();
          setState(() => _hearts++);
        },
        child: Stack(
          children: [
            AppCard(
              color: p.s('category') == 'announcement' ? context.colors.primary.withValues(alpha: context.isDark ? 0.18 : 0.05) : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AuthorLine(
                    author: p.m('author'),
                    at: p.t('createdAt'),
                    trailing: PopupMenuButton<String>(
                      tooltip: 'More',
                      icon: const Icon(Icons.more_horiz),
                      onSelected: (v) async {
                        if (v == 'report') {
                          await showReportSheet(context, ref, {'postId': p.s('id')}, what: 'this post', canBlock: blockable, refresh: refresh);
                        } else if (v == 'block') {
                          final ok = await blockPerson(
                            context,
                            ref,
                            {'postId': p.s('id')},
                            who: p.m('author').b('anonymous') ? 'this author' : p.m('author').s('name'),
                            refresh: refresh,
                          );
                          if (ok && full && context.mounted) Navigator.pop(context);
                        } else if (v == 'delete' && await confirm(context, title: 'Delete this post?', action: 'Delete', destructive: true)) {
                          if (!context.mounted) return;
                          final ok = await guard(context, () => ref.act((api) => api.delete('/community/posts/${p.s('id')}'), refresh: refresh));
                          if (ok && full && context.mounted) Navigator.pop(context);
                        }
                      },
                      itemBuilder: (_) => [
                        if (!p.b('mine') && !p.b('flagged'))
                          const PopupMenuItem(
                            value: 'report',
                            child: ListTile(dense: true, leading: Icon(Icons.flag_outlined), title: Text('Report')),
                          ),
                        if (p.b('flagged')) const PopupMenuItem(enabled: false, value: '', child: Text('You reported this')),
                        if (!p.b('mine') && blockable)
                          const PopupMenuItem(
                            value: 'block',
                            child: ListTile(dense: true, leading: Icon(Icons.block), title: Text('Block')),
                          ),
                        if (p.b('canDelete'))
                          const PopupMenuItem(
                            value: 'delete',
                            child: ListTile(dense: true, leading: Icon(Icons.delete_outline), title: Text('Delete')),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: Space.md),
                  if (cat != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.xs),
                      child: StatusBadge(cat.$1, icon: cat.$2, dense: true),
                    ),
                  Text(p.s('title'), style: context.text.titleMedium),
                  if (p.s('body').isNotEmpty) ...[
                    const SizedBox(height: Space.xs),
                    Text(p.s('body'), maxLines: full ? null : 4, overflow: full ? null : TextOverflow.ellipsis),
                  ],
                  if (poll != null) ...[
                    const SizedBox(height: Space.md),
                    PollView(
                      poll: poll,
                      onVote: (i) {
                        haptic(ref, Buzz.light);
                        guard(context, () => ref.act((api) => api.post('/community/posts/${p.s('id')}/vote', {'option': i}), refresh: refresh));
                      },
                    ),
                  ],
                  const SizedBox(height: Space.sm),
                  Row(
                    children: [
                      LikeButton(
                        controller: _like,
                        liked: p.b('liked'),
                        count: p.i('likes'),
                        onToggle: () => guard(context, () => ref.act((api) => api.post('/community/posts/${p.s('id')}/like'), refresh: refresh)),
                      ),
                      const SizedBox(width: Space.xs),
                      InkWell(
                        borderRadius: BorderRadius.circular(Radii.pill),
                        onTap: full
                            ? null
                            : () {
                                haptic(ref);
                                _open();
                              },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.chat_bubble_outline, size: 19, color: context.colors.onSurfaceVariant),
                              const SizedBox(width: 6),
                              RollingCount(p.i('commentCount'), style: context.text.labelLarge?.copyWith(color: context.colors.onSurfaceVariant)),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: Space.xs),
                      Expanded(
                        child: !full && p.i('commentCount') == 0 && p.i('likes') == 0
                            ? Text(
                                'Double-tap to like',
                                textAlign: TextAlign.end,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.text.labelSmall?.copyWith(color: context.colors.onSurfaceVariant.withValues(alpha: 0.7)),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Positioned.fill(child: HeartPop(trigger: _hearts)),
          ],
        ),
      ),
    );
  }
}

class PollView extends StatelessWidget {
  const PollView({super.key, required this.poll, required this.onVote});
  final Json poll;
  final ValueChanged<int> onVote;

  @override
  Widget build(BuildContext context) {
    final total = poll.i('total');
    final mine = poll['myVote'] as int?;
    final opts = poll.l('options');
    return Column(
      children: [
        for (var i = 0; i < opts.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.sm),
            child: InkWell(
              borderRadius: BorderRadius.circular(Radii.sm),
              onTap: () => onVote(i),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(Radii.sm),
                  border: Border.all(color: mine == i ? context.colors.primary : context.colors.outlineVariant),
                ),
                child: Stack(
                  children: [
                    if (mine != null)
                      Positioned.fill(
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: total == 0 ? 0 : opts[i].i('votes') / total),
                          duration: const Duration(milliseconds: 600),
                          curve: Curves.easeOutCubic,
                          builder: (context, w, _) => FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: w,
                            child: Container(
                              decoration: BoxDecoration(
                                color: context.colors.primary.withValues(alpha: mine == i ? 0.2 : 0.1),
                                borderRadius: BorderRadius.circular(Radii.sm),
                              ),
                            ),
                          ),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      child: Row(
                        children: [
                          if (mine == i)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: Icon(Icons.check_circle, size: 16, color: context.colors.primary),
                            ),
                          Expanded(child: Text(opts[i].s('text'))),
                          if (mine != null) Text(total == 0 ? '0%' : '${(opts[i].i('votes') * 100 / total).round()}%', style: context.text.labelMedium),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            mine == null ? 'Vote to see results · $total vote${total == 1 ? '' : 's'}' : '$total vote${total == 1 ? '' : 's'} · tap to change',
            style: context.text.labelSmall,
          ),
        ),
      ],
    );
  }
}

class PostScreen extends ConsumerStatefulWidget {
  const PostScreen({super.key, required this.id});
  final String id;

  @override
  ConsumerState<PostScreen> createState() => _PostScreenState();
}

class _PostScreenState extends ConsumerState<PostScreen> {
  final _c = TextEditingController();
  final _focus = FocusNode();
  bool _anon = false;

  String get _path => '/community/posts/${widget.id}';

  /// Starts a reply to someone in the thread: "@Name " in the box, keyboard open.
  void _replyTo(Json author) {
    if (!author.b('anonymous')) {
      final first = author.s('name').trim().split(RegExp(r'\s+')).first;
      final tag = '@$first ';
      if (first.isNotEmpty && !_c.text.startsWith(tag)) _c.text = tag + _c.text;
    }
    _c.selection = TextSelection.collapsed(offset: _c.text.length);
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _c.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    // Signing out: this screen is still fading away for a moment with no account.
    if (s == null) return const SizedBox.shrink();
    final post = ref.watch(getJson(_path));
    return Scaffold(
      appBar: AppBar(title: const Text('Post')),
      body: AsyncView(
        post,
        onRetry: () => ref.invalidate(getJson(_path)),
        builder: (raw) {
          final p = (raw as Map).cast<String, dynamic>();
          return Column(
            children: [
              Expanded(
                child: ListView(
                  padding: Space.page,
                  children: [
                    Readable(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          PostCard(post: p, path: _path, full: true),
                          SectionHeader('${p.l('comments').length} repl${p.l('comments').length == 1 ? 'y' : 'ies'}'),
                          for (final c in p.l('comments'))
                            Padding(
                              padding: const EdgeInsets.only(bottom: Space.sm),
                              // Each reply hangs off the post with an arrow, so it reads as an answer to it.
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(top: 6, right: Space.xs),
                                    child: Icon(Icons.subdirectory_arrow_right_rounded, size: 22, color: context.colors.outline),
                                  ),
                                  Expanded(
                                    child: Container(
                                      padding: const EdgeInsets.fromLTRB(Space.sm, Space.sm, Space.xs, Space.xs),
                                      decoration: BoxDecoration(
                                        color: context.colors.surfaceContainerLow,
                                        borderRadius: BorderRadius.circular(Radii.md),
                                        border: Border.all(color: context.colors.outlineVariant),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          AuthorLine(
                                            author: c.m('author'),
                                            at: c.t('createdAt'),
                                            trailing: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (c.b('canDelete'))
                                                  IconButton(
                                                    tooltip: 'Delete reply',
                                                    icon: const Icon(Icons.delete_outline, size: 18),
                                                    onPressed: () async {
                                                      if (!await confirm(context, title: 'Delete this reply?', action: 'Delete', destructive: true)) return;
                                                      if (!context.mounted) return;
                                                      await withBusy(
                                                        context,
                                                        'Deleting…',
                                                        () => guard(
                                                          context,
                                                          () => ref.act(
                                                            (api) => api.delete('/community/comments/${c.s('id')}'),
                                                            refresh: [_path, '/community/posts'],
                                                          ),
                                                        ),
                                                      );
                                                    },
                                                  ),
                                                if (!c.b('mine'))
                                                  SafetyMenu(
                                                    target: {'commentId': c.s('id')},
                                                    what: 'this reply',
                                                    who: c.m('author').b('anonymous') ? 'this author' : c.m('author').s('name'),
                                                    canBlock: !const {'teacher', 'admin'}.contains(c.m('author').s('role')),
                                                    refresh: [_path],
                                                  ),
                                              ],
                                            ),
                                          ),
                                          Padding(
                                            padding: EdgeInsets.only(left: 40, top: 4, right: Space.sm, bottom: c.b('mine') ? Space.sm : 0),
                                            child: Text(c.s('body')),
                                          ),
                                          if (!c.b('mine'))
                                            Align(
                                              alignment: Alignment.centerRight,
                                              child: TextButton.icon(
                                                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                                                onPressed: () => _replyTo(c.m('author')),
                                                icon: const Icon(Icons.reply_rounded, size: 18),
                                                label: const Text('Reply'),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              SafeArea(
                top: false,
                child: Container(
                  padding: const EdgeInsets.all(Space.sm),
                  decoration: BoxDecoration(
                    color: context.colors.surface,
                    border: Border(top: BorderSide(color: context.colors.outlineVariant)),
                  ),
                  child: Readable(
                    child: ComposerBar(
                      controller: _c,
                      focusNode: _focus,
                      maxLines: 4,
                      hint: _anon ? 'Reply anonymously' : 'Write a reply',
                      leading: [
                        if (s.isStudent)
                          IconButton(
                            tooltip: _anon ? 'Replying anonymously' : 'Reply anonymously',
                            isSelected: _anon,
                            icon: const Icon(Icons.person_outline),
                            selectedIcon: const Icon(Icons.visibility_off_outlined),
                            onPressed: () => setState(() => _anon = !_anon),
                          ),
                      ],
                      onSend: (text) => guard(
                        context,
                        () => ref.act((api) => api.post('$_path/comments', {'body': text, 'anonymous': _anon}), refresh: [_path, '/community/posts']),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Staff-only queue of posts hidden by reports. Shows the real author of anonymous posts, so
/// moderators can act on abuse — this is the only place that link is ever revealed.
class ModerationScreen extends ConsumerWidget {
  const ModerationScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = ref.watch(getJson('/community/moderation'));
    return Scaffold(
      appBar: AppBar(title: const Text('Moderation')),
      body: AsyncView(
        q,
        onRetry: () => ref.invalidate(getJson('/community/moderation')),
        builder: (raw) {
          final list = asJsonList(raw);
          if (list.isEmpty) {
            return const EmptyState(
              icon: Icons.verified_user_outlined,
              title: 'Nothing to moderate',
              message: 'Posts that people report show up here. A post reported by three people is hidden until you restore or remove it.',
            );
          }
          return ListView(
            padding: Space.page,
            children: [
              for (final p in list)
                Readable(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: Space.md),
                    child: AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              StatusBadge('${p.i('flags')} reports', tone: Tone.warning, dense: true),
                              const SizedBox(width: Space.sm),
                              StatusBadge(p.s('status'), dense: true),
                            ],
                          ),
                          const SizedBox(height: Space.sm),
                          Text(p.s('title'), style: context.text.titleMedium),
                          if (p.s('body').isNotEmpty) Text(p.s('body')),
                          const SizedBox(height: Space.sm),
                          Text(
                            'Posted by ${p.m('realAuthor').s('name')}${p.m('author').b('anonymous') ? ' (shown as anonymous)' : ''}',
                            style: context.text.bodySmall,
                          ),
                          const SizedBox(height: Space.md),
                          Row(
                            children: [
                              OutlinedButton(
                                onPressed: () => guard(
                                  context,
                                  () => ref.act(
                                    (api) => api.post('/community/posts/${p.s('id')}/moderate', {'action': 'restore'}),
                                    refresh: ['/community/moderation', '/community/posts'],
                                  ),
                                ),
                                child: const Text('Restore'),
                              ),
                              const SizedBox(width: Space.sm),
                              FilledButton(
                                style: FilledButton.styleFrom(backgroundColor: context.tones.danger),
                                onPressed: () => guard(
                                  context,
                                  () => ref.act(
                                    (api) => api.post('/community/posts/${p.s('id')}/moderate', {'action': 'remove'}),
                                    refresh: ['/community/moderation', '/community/posts'],
                                  ),
                                ),
                                child: const Text('Remove'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
