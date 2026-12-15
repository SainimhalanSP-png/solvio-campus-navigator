import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/connectivity.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../map/campus_state.dart';
import 'components.dart';

/// A slim strip above the bottom navigation that appears only when the server can't be reached,
/// saying plainly what still works and where the data on screen came from.
class DataSourceBar extends ConsumerWidget {
  const DataSourceBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(serverStatusProvider);
    if (status.reachable) return const SizedBox.shrink();
    final session = ref.watch(sessionProvider);
    final campus = ref.watch(campusSourceProvider);
    final parts = <String>[
      "You're offline.",
      if (session != null && !session.isPersonal)
        campus.source == DataSource.device
            ? 'Map: saved copy${campus.savedAt == null ? '' : ' from ${Fmt.relative(campus.savedAt!)}'}.'
            : 'No saved map on this phone yet.',
      "Changes won't save until you're back.",
    ];
    return Semantics(
      liveRegion: true,
      container: true,
      label: parts.join(' '),
      child: Material(
        color: context.tones.warning.withValues(alpha: 0.16),
        child: InkWell(
          onTap: () => showDataSourceSheet(context),
          child: ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.md, 6, Space.xs, 6),
              child: Row(children: [
                const Icon(Icons.cloud_off_outlined, size: 20),
                const SizedBox(width: Space.sm),
                Expanded(child: Text(parts.join(' '), style: context.text.bodySmall, maxLines: 2, overflow: TextOverflow.ellipsis)),
                TextButton(
                  onPressed: () async {
                    try {
                      await ref.read(apiProvider).get('/health');
                      ref.invalidate(campusProvider);
                    } catch (_) {
                      if (context.mounted) toast(context, 'Still offline.');
                    }
                  },
                  child: const Text('Retry'),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Explains, in plain words, the three places data can come from.
Future<void> showDataSourceSheet(BuildContext context) => showAppSheet(context, builder: (ctx) => Consumer(builder: (ctx, ref, _) {
      final status = ref.watch(serverStatusProvider);
      final campus = ref.watch(campusSourceProvider);
      final session = ref.watch(sessionProvider);
      Widget row(IconData icon, String title, String body, bool active) => Bleed(child: ListTile(
            contentPadding: tileInset,
            leading: Icon(icon, color: active ? ctx.colors.primary : ctx.colors.onSurfaceVariant),
            title: Text(title, style: ctx.text.titleSmall),
            subtitle: Text(body),
            trailing: active ? const StatusBadge('Now', icon: Icons.check, tone: Tone.success, dense: true) : null,
          ));
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text('Where your data comes from', style: ctx.text.titleLarge),
        const SizedBox(height: Space.sm),
        row(Icons.cloud_done_outlined, 'Live', 'Straight from your server: the newest map, timetable, reports and messages.',
            status.reachable),
        if (session != null && !session.isPersonal)
          row(
              Icons.smartphone_outlined,
              'Saved on this phone',
              'When you\'re offline the campus map and places come from the last copy saved here'
                  '${campus.savedAt == null ? '' : ' (${Fmt.relative(campus.savedAt!)})'}, so directions still work. '
                  'Live reports, attendance and messages need a connection.',
              !status.reachable && campus.source == DataSource.device),
        row(
            Icons.cloud_off_outlined,
            'Nothing saved yet',
            session?.isPersonal == true
                ? 'Your personal space lives on your server. Without a connection you can read what is already open, but changes wait until you\'re back.'
                : 'If the phone has never been online with "Keep campus map offline" turned on (Settings), there is no copy to fall back on.',
            !status.reachable && campus.source != DataSource.device),
        if (status.lastContact != null) ...[
          const SizedBox(height: Space.sm),
          Text('Last reached the server ${Fmt.relative(status.lastContact!)}.', style: ctx.text.bodySmall),
        ],
      ]);
    }));
