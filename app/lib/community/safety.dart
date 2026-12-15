import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart' show parseHex;
import '../core/theme.dart';
import '../ui/components.dart';

/// Blocking and reporting people. Every action names the piece of content it came from ({'postId': …},
/// {'commentId': …}, {'groupMessageId': …}, {'threadId': …}, {'lostFoundId': …}), so anonymous authors can
/// be blocked and reported without their name ever reaching the person doing it.

/// Everything that lists community content, refreshed after a block so the person disappears at once.
const _communityPaths = ['/community/posts', '/community/threads', '/community/lost-found', '/community/blocks'];

const reportReasons = <(String, String, IconData)>[
  ('harassment', 'Bullying or harassment', Icons.sentiment_very_dissatisfied_outlined),
  ('hate', 'Hate speech or symbols', Icons.do_not_disturb_on_outlined),
  ('sexual', 'Nudity or sexual content', Icons.no_adult_content_outlined),
  ('violence', 'Violence or threats', Icons.warning_amber_rounded),
  ('self_harm', 'Self-harm or suicide', Icons.health_and_safety_outlined),
  ('spam', 'Spam or scams', Icons.report_gmailerrorred_outlined),
  ('impersonation', 'Pretending to be someone else', Icons.person_off_outlined),
  ('other', 'Something else', Icons.more_horiz),
];

String reasonLabel(String code) => reportReasons.firstWhere((r) => r.$1 == code, orElse: () => (code, code, Icons.flag_outlined)).$2;

/// Ask, then block. [who] is how the person is described ("this person", a name).
Future<bool> blockPerson(BuildContext context, WidgetRef ref, Map<String, String> target, {String who = 'this person', List<String> refresh = const []}) async {
  final yes = await confirm(
    context,
    title: 'Block $who?',
    message: "You won't see each other's posts, comments, messages or listings, and they can't message you. "
        "They aren't told. You can unblock them any time in Settings › Blocked people.",
    action: 'Block',
    destructive: true,
  );
  if (!yes || !context.mounted) return false;
  return guard(
    context,
    () => withBusy(context, 'Blocking…', () async {
      await ref.act((api) => api.post('/community/blocks', target), refresh: [..._communityPaths, ...refresh]);
      await reloadAfterBlock(ref);
    }),
    success: 'Blocked. You won\'t see them any more.',
  );
}

/// Waits until the chats list has been fetched again, so a blocked person's chat is already gone
/// when the screen behind comes back (no flash of the old list).
Future<void> reloadAfterBlock(WidgetRef ref) async {
  try {
    await ref.read(getJson('/community/threads').future);
  } catch (_) {/* the list shows its own error and retry */}
}

/// Report a person through something they wrote, optionally blocking them in the same step.
Future<bool> showReportSheet(BuildContext context, WidgetRef ref, Map<String, String> target,
    {String what = 'this', bool canBlock = true, List<String> refresh = const [], void Function(bool sent, bool blocked)? onReported}) async {
  String? reason;
  var alsoBlock = canBlock;
  final details = TextEditingController();
  var sent = false;
  var blocked = false;
  await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Report $what', style: ctx.text.titleLarge),
          const SizedBox(height: Space.xs),
          Text("Your report goes to your institution's moderators. The person isn't told who reported them.", style: ctx.text.bodySmall),
          const SizedBox(height: Space.md),
          RadioGroup<String>(
            groupValue: reason,
            onChanged: (v) => setState(() => reason = v),
            child: Column(children: [
              for (final r in reportReasons)
                Bleed(child: RadioListTile<String>(contentPadding: tileInset, dense: true, value: r.$1, title: Text(r.$2), secondary: Icon(r.$3))),
            ]),
          ),
          if (reason == 'self_harm')
            Padding(
              padding: const EdgeInsets.only(bottom: Space.sm),
              child: AppCard(
                color: ctx.tones.warning.withValues(alpha: 0.12),
                child: Text('If someone is in danger right now, contact local emergency services or your campus safety team first.', style: ctx.text.bodySmall),
              ),
            ),
          const SizedBox(height: Space.sm),
          TextField(
            controller: details,
            decoration: const InputDecoration(labelText: 'Anything else? (optional)', helperText: 'What happened, in your own words'),
            maxLines: 3,
            minLines: 1,
            maxLength: 1000,
          ),
          if (canBlock)
            Bleed(child: SwitchListTile(
              contentPadding: tileInset,
              value: alsoBlock,
              onChanged: (v) => setState(() => alsoBlock = v),
              title: const Text('Also block them'),
              subtitle: const Text("You won't see each other's content or messages."),
            )),
          const SizedBox(height: Space.sm),
          PrimaryButton(
            label: 'Send report',
            icon: Icons.flag_outlined,
            onPressed: reason == null
                ? null
                : () async {
                    final ok = await guard(
                      ctx,
                      () => withBusy(ctx, alsoBlock ? 'Reporting and blocking…' : 'Sending report…', () async {
                        await ref.act(
                          (api) => api.post('/community/reports', {...target, 'reason': reason, 'details': details.text.trim(), 'block': alsoBlock}),
                          refresh: [if (alsoBlock) ..._communityPaths, ...refresh],
                        );
                        if (alsoBlock) await reloadAfterBlock(ref);
                      }),
                      success: alsoBlock ? 'Reported and blocked. Thanks for keeping the community safe.' : 'Reported. A moderator will take a look.',
                    );
                    if (ok && ctx.mounted) {
                      sent = true;
                      blocked = alsoBlock;
                      Navigator.pop(ctx);
                    }
                  },
          ),
        ]);
      }));
  onReported?.call(sent, blocked);
  return sent;
}

/// "⋯" menu with Report and Block, for content written by someone else.
class SafetyMenu extends ConsumerWidget {
  const SafetyMenu({super.key, required this.target, this.what = 'this', this.who = 'this person', this.canBlock = true, this.refresh = const [], this.onBlocked});

  final Map<String, String> target;
  final String what;
  final String who;
  final bool canBlock;
  final List<String> refresh;
  final VoidCallback? onBlocked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopupMenuButton<String>(
      tooltip: 'Report or block',
      icon: const Icon(Icons.more_vert),
      onSelected: (v) async {
        if (v == 'report') {
          await showReportSheet(context, ref, target, what: what, canBlock: canBlock, refresh: refresh,
              onReported: (_, blocked) => blocked ? onBlocked?.call() : null);
        } else if (v == 'block') {
          if (await blockPerson(context, ref, target, who: who, refresh: refresh)) onBlocked?.call();
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'report', child: ListTile(dense: true, leading: Icon(Icons.flag_outlined), title: Text('Report'))),
        if (canBlock) const PopupMenuItem(value: 'block', child: ListTile(dense: true, leading: Icon(Icons.block), title: Text('Block'))),
      ],
    );
  }
}

/// Bottom sheet with the same two actions, for long-press on chat bubbles and comments.
Future<void> showSafetyActions(BuildContext context, WidgetRef ref, Map<String, String> target,
    {String what = 'this', String who = 'this person', bool canBlock = true, List<String> refresh = const [], List<Widget> extra = const []}) {
  return showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ...extra,
        ListTile(
          leading: const Icon(Icons.flag_outlined),
          title: Text('Report $what'),
          onTap: () {
            Navigator.pop(ctx);
            showReportSheet(context, ref, target, what: what, canBlock: canBlock, refresh: refresh);
          },
        ),
        if (canBlock)
          ListTile(
            leading: Icon(Icons.block, color: ctx.tones.danger),
            title: Text('Block $who', style: TextStyle(color: ctx.tones.danger)),
            onTap: () {
              Navigator.pop(ctx);
              blockPerson(context, ref, target, who: who, refresh: refresh);
            },
          ),
      ]));
}

// =============================================================================================
// Blocked people (Settings)
// =============================================================================================

class BlockedPeopleScreen extends ConsumerWidget {
  const BlockedPeopleScreen({super.key});

  static const _path = '/community/blocks';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(getJson(_path));
    return Scaffold(
      appBar: AppBar(title: const Text('Blocked people')),
      body: AsyncView(list, onRetry: () => ref.invalidate(getJson(_path)), builder: (raw) {
        final rows = asJsonList(raw);
        if (rows.isEmpty) {
          return const EmptyState(
            icon: Icons.shield_outlined,
            title: 'No one is blocked',
            message: 'To block someone, open the ⋯ menu on their post, comment, message or listing.',
          );
        }
        return ListView(padding: Space.page, children: [
          Readable(
            child: AppCard(
              padding: const EdgeInsets.symmetric(vertical: Space.xs),
              child: Column(children: [
                for (final b in rows)
                  ListTile(
                    leading: b.b('hiddenIdentity')
                        ? const CircleAvatar(child: Icon(Icons.visibility_off_outlined))
                        : Avatar(name: b.s('name'), color: parseHex(b.so('avatarColor')), seed: b.so('seed')),
                    title: Text(b.s('name')),
                    subtitle: Text(['Blocked from ${b.s('source', 'the community')}', if (b.t('createdAt') != null) Fmt.day(b.t('createdAt')!)].join(' · ')),
                    trailing: TextButton(
                      onPressed: () async {
                        if (!await confirm(context, title: 'Unblock?', message: "You'll see each other's posts and messages again.", action: 'Unblock')) return;
                        if (!context.mounted) return;
                        await guard(context, () => ref.act((api) => api.delete('/community/blocks/${b.s('id')}'), refresh: [_path, ..._communityPaths]),
                            success: 'Unblocked.');
                      },
                      child: const Text('Unblock'),
                    ),
                  ),
              ]),
            ),
          ),
        ]);
      }),
    );
  }
}

// =============================================================================================
// Reports to review (teachers and admins)
// =============================================================================================

class ReportsReviewScreen extends ConsumerWidget {
  const ReportsReviewScreen({super.key});

  static const _path = '/community/reports';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(getJson(_path));
    return Scaffold(
      appBar: AppBar(title: const Text('Reports about people')),
      body: AsyncView(list, onRetry: () => ref.invalidate(getJson(_path)), builder: (raw) {
        final rows = asJsonList(raw);
        if (rows.isEmpty) {
          return const EmptyState(icon: Icons.verified_user_outlined, title: 'Nothing to review', message: 'Reports from students show up here.');
        }
        return ListView(padding: Space.page, children: [
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.sm),
              child: Readable(
                child: AppCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      StatusBadge(reasonLabel(r.s('reason')), tone: Tone.warning, dense: true),
                      const Spacer(),
                      if (r.t('createdAt') != null) Text(Fmt.day(r.t('createdAt')!), style: context.text.labelSmall),
                    ]),
                    const SizedBox(height: Space.sm),
                    Text('${r.m('reported').s('name')} · reported in ${_kind(r.s('contextKind'))}', style: context.text.titleSmall),
                    if (r.s('excerpt').isNotEmpty) ...[
                      const SizedBox(height: Space.xs),
                      Text('“${r.s('excerpt')}”', maxLines: 4, overflow: TextOverflow.ellipsis, style: context.text.bodyMedium),
                    ],
                    if (r.s('details').isNotEmpty) ...[
                      const SizedBox(height: Space.xs),
                      Text('Reporter says: ${r.s('details')}', style: context.text.bodySmall),
                    ],
                    const SizedBox(height: Space.xs),
                    Text('Reported by ${r.m('reporter').s('name')}', style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
                    const SizedBox(height: Space.md),
                    Row(children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => guard(context, () => ref.act((api) => api.post('/community/reports/${r.s('id')}/resolve', {'action': 'dismiss'}), refresh: [_path]),
                              success: 'Dismissed.'),
                          child: const Text('No rule broken'),
                        ),
                      ),
                      const SizedBox(width: Space.sm),
                      Expanded(
                        child: FilledButton(
                          onPressed: () => guard(context, () => ref.act((api) => api.post('/community/reports/${r.s('id')}/resolve', {'action': 'actioned'}), refresh: [_path]),
                              success: 'Marked as handled. The reporter is told.'),
                          child: const Text('Handled'),
                        ),
                      ),
                    ]),
                  ]),
                ),
              ),
            ),
        ]);
      }),
    );
  }

  static String _kind(String k) => switch (k) {
        'post' => 'a post',
        'comment' => 'a comment',
        'group_message' => 'a group chat',
        'thread' => 'a private conversation',
        'lost_found' => 'lost & found',
        _ => 'the community',
      };
}
