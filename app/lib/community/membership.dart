import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../ui/components.dart';
import 'threads_screen.dart';

/// Shared by clubs and events (hackathons included): how people get in, the button that joins or
/// asks, and the organisers' list of people waiting to be let in.

/// "Anyone can join" or "They ask, you admit them", for the create and edit forms.
class JoinModePicker extends StatelessWidget {
  const JoinModePicker({super.key, required this.value, required this.onChanged, required this.what});
  final String value;
  final ValueChanged<String> onChanged;

  /// "club" or "event".
  final String what;

  @override
  Widget build(BuildContext context) {
    Widget option(String mode, IconData icon, String title, String subtitle) {
      final on = value == mode;
      return Padding(
        padding: const EdgeInsets.only(bottom: Space.sm),
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.md),
          onTap: () => onChanged(mode),
          child: Container(
            padding: const EdgeInsets.all(Space.md),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.md),
              border: Border.all(color: on ? context.colors.primary : context.colors.outlineVariant, width: on ? 2 : 1),
              color: on ? context.colors.primary.withValues(alpha: 0.08) : null,
            ),
            child: Row(children: [
              Icon(icon, color: on ? context.colors.primary : context.colors.onSurfaceVariant),
              const SizedBox(width: Space.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: context.text.titleSmall),
                  Text(subtitle, style: context.text.bodySmall),
                ]),
              ),
              Icon(on ? Icons.radio_button_checked : Icons.radio_button_off, color: on ? context.colors.primary : context.colors.outline),
            ]),
          ),
        ),
      );
    }

    return Semantics(
      label: 'Who can join',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Who can join', style: context.text.labelLarge),
        const SizedBox(height: Space.sm),
        option('open', Icons.lock_open_rounded, 'Anyone can join', 'People join straight away with one tap.'),
        option('approval', Icons.how_to_reg_outlined, 'Ask to join',
            "People send a request. You see who's asking and admit or decline each one."),
      ]),
    );
  }
}

/// One line of detail with an icon ("When", "Where", "Team size"…). Skipped when [value] is empty.
class InfoRow extends StatelessWidget {
  const InfoRow({super.key, required this.icon, required this.label, required this.value, this.trailing, this.onTap, this.selectable = false});
  final IconData icon;
  final String label;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    if (value == null || value!.trim().isEmpty) return const SizedBox.shrink();
    final body = Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.sm),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(color: context.colors.primary.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(Radii.sm)),
          child: Icon(icon, size: 20, color: context.colors.primary),
        ),
        const SizedBox(width: Space.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: context.text.labelMedium?.copyWith(color: context.colors.onSurfaceVariant)),
            const SizedBox(height: 2),
            selectable ? SelectableText(value!, style: context.text.bodyLarge) : Text(value!, style: context.text.bodyLarge),
          ]),
        ),
        ?trailing,
      ]),
    );
    return Semantics(
      label: '$label: $value',
      excludeSemantics: trailing == null,
      child: onTap == null ? body : InkWell(borderRadius: BorderRadius.circular(Radii.sm), onTap: onTap, child: body),
    );
  }
}

/// Asks for an optional short note to go with a join request.
Future<String?> askJoinNote(BuildContext context, String name) async {
  final c = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Ask to join $name'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('The organisers decide who gets in. You can add a short note (optional).'),
        const SizedBox(height: Space.md),
        TextField(
          controller: c,
          maxLength: 500,
          maxLines: 3,
          minLines: 2,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'e.g. I know Flutter and want to join a team'),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Send request')),
      ],
    ),
  );
  if (ok != true) return null;
  return c.text.trim();
}

/// The big join button: "Join" / "Ask to join" / "Request sent · tap to cancel" / "You're in · leave".
/// [status] is "none", "pending", "going" or "member".
class JoinButton extends ConsumerWidget {
  const JoinButton({
    super.key,
    required this.status,
    required this.joinMode,
    required this.name,
    required this.path,
    required this.refresh,
    this.isEvent = false,
    this.disabledReason,
    this.lockedIn = false,
  });

  final String status, joinMode, name;

  /// POST here toggles.
  final String path;
  final List<String> refresh;
  final bool isEvent;

  /// Shown instead of the button when you can't join (full, finished, sign-ups closed).
  final String? disabledReason;

  /// Leads and organisers can't leave their own club/event.
  final bool lockedIn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inside = status == 'going' || status == 'member';
    final pending = status == 'pending';
    if (inside && lockedIn) {
      return StatusBadge(isEvent ? "You're organising this" : 'You lead this club', tone: Tone.success, icon: Icons.verified_outlined);
    }
    if (!inside && !pending && disabledReason != null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(Space.md),
        decoration: BoxDecoration(color: context.colors.surfaceContainerHighest, borderRadius: BorderRadius.circular(Radii.md)),
        child: Text(disabledReason!, textAlign: TextAlign.center, style: context.text.bodyMedium),
      );
    }
    final ask = joinMode == 'approval';
    final label = inside
        ? (isEvent ? "You're going · Leave" : "You're a member · Leave")
        : pending
            ? 'Request sent · Cancel'
            : ask
                ? 'Ask to join'
                : (isEvent ? "I'm going" : 'Join club');
    final icon = inside ? Icons.check_circle_rounded : pending ? Icons.hourglass_top_rounded : ask ? Icons.how_to_reg_outlined : Icons.add_rounded;

    Future<void> press() async {
      String? note;
      if (inside || pending) {
        final yes = await confirm(
          context,
          title: inside ? (isEvent ? 'Leave $name?' : 'Leave $name?') : 'Cancel your request?',
          message: inside
              ? (ask ? 'To come back you will have to ask again.' : 'You can join again any time.')
              : 'The organisers will no longer see it.',
          action: inside ? 'Leave' : 'Cancel request',
          destructive: inside,
        );
        if (!yes || !context.mounted) return;
      } else if (ask) {
        note = await askJoinNote(context, name);
        if (note == null || !context.mounted) return;
      }
      haptic(ref);
      await guard(
        context,
        () => withBusy(
          context,
          inside ? 'Leaving…' : pending ? 'Cancelling…' : ask ? 'Sending request…' : 'Joining…',
          () => ref.act((api) => api.post(path, {'note': ?note}), refresh: refresh),
        ),
        success: inside || pending
            ? null
            : ask
                ? 'Request sent. You\'ll be told when they answer.'
                : isEvent
                    ? "You're going — it's on your planner."
                    : 'Welcome to $name!',
      );
    }

    final child = Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 20), const SizedBox(width: Space.sm), Flexible(child: Text(label))]);
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: inside || pending ? OutlinedButton(onPressed: press, child: child) : FilledButton(onPressed: press, child: child),
    );
  }
}

/// People waiting to be let in, with Admit / Decline, for organisers and club leads.
class JoinRequestsSection extends ConsumerWidget {
  const JoinRequestsSection({super.key, required this.requests, required this.basePath, required this.refresh});

  final List<Json> requests;

  /// e.g. /community/clubs/ID/requests
  final String basePath;
  final List<String> refresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (requests.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(bottom: Space.sm),
        child: EmptyState(icon: Icons.inbox_outlined, title: 'No one is waiting', message: 'New requests show up here and in your notifications.', compact: true),
      );
    }
    return AppCard(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: Column(children: [
        for (final r in requests)
          Builder(builder: (context) {
            final u = r.m('user');
            Future<void> answer(String decision) => guard(
                  context,
                  () => withBusy(context, decision == 'approve' ? 'Admitting…' : 'Declining…',
                      () => ref.act((api) => api.post('$basePath/${u.s('id')}/$decision'), refresh: refresh)),
                  success: decision == 'approve' ? '${u.s('name')} is in' : null,
                );
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  GestureDetector(
                    onTap: () => showPersonSheet(context, ref, u),
                    child: Avatar(name: u.s('name'), seed: u.so('id'), color: parseHex(u.so('avatarColor')), size: 40, photoVersion: u.i('photoVersion')),
                  ),
                  const SizedBox(width: Space.md),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(u.s('name'), style: context.text.titleSmall),
                      Text(
                        [if (u.so('department') != null) u.s('department'), if (r.t('at') != null) 'asked ${Fmt.relative(r.t('at')!)}'].join(' · '),
                        style: context.text.bodySmall,
                      ),
                    ]),
                  ),
                ]),
                if (r.so('note') != null) ...[
                  const SizedBox(height: Space.sm),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(Space.sm),
                    decoration: BoxDecoration(color: context.colors.surfaceContainerHighest, borderRadius: BorderRadius.circular(Radii.sm)),
                    child: Text('“${r.s('note')}”', style: context.text.bodyMedium?.copyWith(fontStyle: FontStyle.italic)),
                  ),
                ],
                const SizedBox(height: Space.sm),
                Row(children: [
                  Expanded(child: OutlinedButton(onPressed: () => answer('decline'), child: const Text('Decline'))),
                  const SizedBox(width: Space.sm),
                  Expanded(child: FilledButton(onPressed: () => answer('approve'), child: const Text('Admit'))),
                ]),
              ]),
            );
          }),
      ]),
    );
  }
}

/// A row of people (members, who's going). Tap opens a full list.
class PeopleStrip extends StatelessWidget {
  const PeopleStrip({super.key, required this.people, required this.title, this.onOpen});
  final List<Json> people;
  final String title;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    if (people.isEmpty) return const SizedBox.shrink();
    const shown = 6;
    return InkWell(
      borderRadius: BorderRadius.circular(Radii.md),
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.sm),
        child: Row(children: [
          SizedBox(
            width: 28.0 * (people.length.clamp(1, shown)) + 12,
            height: 40,
            child: Stack(children: [
              for (final (i, p) in people.take(shown).indexed)
                Positioned(
                  left: i * 28.0,
                  child: Container(
                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: context.colors.surface, width: 2)),
                    child: Avatar(name: p.s('name'), seed: p.so('id'), color: parseHex(p.so('avatarColor')), size: 36, photoVersion: p.i('photoVersion')),
                  ),
                ),
            ]),
          ),
          const SizedBox(width: Space.sm),
          Expanded(
            child: Text(
              people.length <= 2 ? people.map((p) => p.s('name')).join(' and ') : '${people.first.s('name')} and ${people.length - 1} others',
              style: context.text.bodyMedium,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (onOpen != null) const Icon(Icons.chevron_right),
        ]),
      ),
    );
  }
}

/// Full list of people with an optional per-person action (remove, hand over).
Future<void> showPeopleSheet(BuildContext context, WidgetRef ref, String title, List<Json> people,
    {String? Function(Json p)? badge, List<(String, IconData, bool Function(Json p), Future<void> Function(Json p))> actions = const []}) {
  return showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('$title · ${people.length}', style: ctx.text.titleLarge),
        const SizedBox(height: Space.sm),
        for (final p in people)
          Bleed(
            child: ListTile(
              contentPadding: tileInset,
              leading: Avatar(name: p.s('name'), seed: p.so('id'), color: parseHex(p.so('avatarColor')), size: 40, photoVersion: p.i('photoVersion')),
              title: Text(p.s('name')),
              subtitle: Text([
                p.s('role') == 'teacher' ? 'Staff' : 'Student',
                if (p.so('department') != null) p.s('department'),
                if (badge?.call(p) != null) badge!(p)!,
              ].join(' · ')),
              onTap: () => showPersonSheet(ctx, ref, p),
              trailing: actions.any((a) => a.$3(p))
                  ? PopupMenuButton<int>(
                      tooltip: 'Options for ${p.s('name')}',
                      onSelected: (i) {
                        Navigator.pop(ctx);
                        actions[i].$4(p);
                      },
                      itemBuilder: (_) => [
                        for (final (i, a) in actions.indexed)
                          if (a.$3(p)) PopupMenuItem(value: i, child: ListTile(dense: true, leading: Icon(a.$2), title: Text(a.$1))),
                      ],
                    )
                  : null,
            ),
          ),
      ]));
}
