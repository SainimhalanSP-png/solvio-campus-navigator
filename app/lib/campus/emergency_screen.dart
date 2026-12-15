import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../map/campus_state.dart';
import '../map/graph.dart';
import '../shell/shell_state.dart';
import '../ui/components.dart';

/// Safety centre: active alerts, one-tap calls, nearest first aid and the nearest exit from where
/// you are. Works from the cached campus map when offline (calls go through the phone, not us).
class EmergencyScreen extends ConsumerWidget {
  const EmergencyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = ref.watch(getJson('/campus/emergency'));
    final graph = ref.watch(campusProvider).valueOrNull;
    return Scaffold(
      appBar: AppBar(title: const Text('Emergency & safety')),
      body: AsyncView(e, onRetry: () => ref.invalidate(getJson('/campus/emergency')), builder: (raw) {
        final d = (raw as Map).cast<String, dynamic>();
        final contacts = d.l('contacts');
        final firstAid = (d['firstAidPoiIds'] as List? ?? const []).cast<String>();
        return ListView(padding: Space.page, children: [
          Readable(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final a in d.l('alerts'))
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.md),
                  child: AppCard(
                    color: (a.s('severity') == 'critical' ? context.tones.danger : context.tones.warning).withValues(alpha: 0.12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Icon(Icons.warning_amber_rounded, color: a.s('severity') == 'critical' ? context.tones.danger : context.tones.warning),
                        const SizedBox(width: Space.sm),
                        Expanded(child: Text(a.s('title'), style: context.text.titleMedium)),
                      ]),
                      const SizedBox(height: Space.xs),
                      Text(a.s('body')),
                      const SizedBox(height: Space.xs),
                      Text('Posted ${Fmt.relative((a.t('createdAt') ?? DateTime.now()))}', style: context.text.labelSmall),
                    ]),
                  ),
                ),
              if (contacts.isNotEmpty) ...[
                _CallButton(contact: contacts.first, big: true),
                const SizedBox(height: Space.md),
              ],
              for (final c in contacts.skip(1))
                Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: _CallButton(contact: c)),
              const SectionHeader('Get help nearby'),
              if (graph != null) ...[
                _NearestTile(graph: graph, title: 'Nearest first aid', icon: Icons.medical_services_outlined, ids: firstAid.toSet()),
                _NearestTile(
                  graph: graph,
                  title: 'Nearest way out',
                  icon: Icons.exit_to_app,
                  ids: graph.pois.where((p) => p.nodeId != null && (graph.nodes[p.nodeId]?.outdoor ?? false)).map((p) => p.id).toSet(),
                ),
              ],
              const SectionHeader('Good to know'),
              const AppCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _Tip(Icons.local_fire_department_outlined, 'Fire', 'Use the stairs, not the lift. Close doors behind you. Meet at the assembly point outside.'),
                  _Tip(Icons.accessible, 'If you can\'t use stairs', 'Go to the stair landing — it\'s the refuge point — and call security so they know where you are.'),
                  _Tip(Icons.healing_outlined, 'Medical', 'Call first, then send someone to meet the responders at the nearest entrance.'),
                  _Tip(Icons.shield_outlined, 'Feeling unsafe', 'Campus security can walk with you after dark. Call them from here.'),
                ]),
              ),
            ]),
          ),
        ]);
      }),
    );
  }
}

class _CallButton extends StatelessWidget {
  const _CallButton({required this.contact, this.big = false});
  final Json contact;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final phone = contact.s('phone');
    Future<void> call() async {
      var ok = false;
      try {
        ok = await launchUrl(Uri(scheme: 'tel', path: phone.replaceAll(' ', '')));
      } catch (_) {}
      // No dialer on this device (tablets, some web browsers): at least show the number to call.
      if (!ok && context.mounted) toast(context, 'Call ${contact.s('name')} on $phone');
    }
    if (big) {
      return Material(
        color: context.tones.danger,
        borderRadius: BorderRadius.circular(Radii.lg),
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.lg),
          onTap: call,
          child: Padding(
            padding: const EdgeInsets.all(Space.lg),
            child: Row(children: [
              const Icon(Icons.call, color: Colors.white, size: 32),
              const SizedBox(width: Space.lg),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(contact.s('name'), style: context.text.titleLarge?.copyWith(color: Colors.white)),
                  Text(phone, style: context.text.titleMedium?.copyWith(color: Colors.white)),
                  if (contact.so('description') != null)
                    Text(contact.s('description'), style: context.text.bodySmall?.copyWith(color: Colors.white70)),
                ]),
              ),
            ]),
          ),
        ),
      );
    }
    return AppCard(
      padding: const EdgeInsets.all(Space.md),
      onTap: call,
      child: Row(children: [
        IconTile(Icons.call_outlined, color: context.tones.danger),
        const SizedBox(width: Space.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(contact.s('name'), style: context.text.titleSmall),
            if (contact.so('description') != null) Text(contact.s('description'), style: context.text.bodySmall),
          ]),
        ),
        Text(phone, style: context.text.labelLarge),
      ]),
    );
  }
}

class _NearestTile extends ConsumerWidget {
  const _NearestTile({required this.graph, required this.title, required this.icon, required this.ids});
  final CampusGraph graph;
  final String title;
  final IconData icon;
  final Set<String> ids;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pos = ref.watch(positionProvider);
    final from = pos?.nodeId ?? graph.defaultStart;
    final planner = RoutePlanner(graph);
    final prefs = RoutePrefs.from(ref.watch(settingsProvider));
    (Poi, PlannedRoute)? best;
    for (final id in ids) {
      final p = graph.poiById[id];
      if (p?.nodeId == null) continue;
      final r = planner.plan(from, p!.nodeId!, prefs.avoidStairs ? RouteMode.accessible : RouteMode.fastest, prefs);
      if (r != null && (best == null || r.seconds < best.$2.seconds)) best = (p, r);
    }
    if (best == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.sm),
      child: AppCard(
        padding: const EdgeInsets.all(Space.md),
        onTap: () {
          Navigator.of(context).popUntil((r) => r.isFirst);
          showOnMap(ref, poiId: best!.$1.id, navigate: true);
        },
        child: Row(children: [
          IconTile(icon, color: context.tones.success),
          const SizedBox(width: Space.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: context.text.labelMedium),
              Text(best.$1.name, style: context.text.titleSmall),
              Text('${best.$2.minutes} min · ${best.$1.locationLine}', style: context.text.bodySmall),
            ]),
          ),
          const Icon(Icons.directions_walk),
        ]),
      ),
    );
  }
}

class _Tip extends StatelessWidget {
  const _Tip(this.icon, this.title, this.body);
  final IconData icon;
  final String title, body;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: Space.md),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20, color: context.colors.primary),
          const SizedBox(width: Space.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: context.text.titleSmall),
              Text(body, style: context.text.bodySmall),
            ]),
          ),
        ]),
      );
}
