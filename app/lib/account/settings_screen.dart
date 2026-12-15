import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/session.dart';
import '../core/theme.dart';
import '../map/campus_state.dart';
import '../shell/reminders.dart';
import 'security_screens.dart';
import '../community/safety.dart';
import '../ui/components.dart';

/// Every preference in one place. Saved on the device and synced to the account.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final session = ref.watch(sessionProvider);
    void set(AppSettings Function(AppSettings) f) => ref.read(settingsProvider.notifier).update(f);
    void setReminders(AppSettings Function(AppSettings) f) {
      set(f);
      ref.read(remindersProvider).sync().catchError((Object e) => debugPrint('Reminders unavailable: $e'));
    }

    Widget group(String title, List<Widget> children) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionHeader(title),
          AppCard(padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.xs), child: Column(children: children)),
        ]);
    Widget toggle(String t, String? sub, bool v, ValueChanged<bool> on) =>
        Bleed(child: SwitchListTile(contentPadding: tileInset, title: Text(t), subtitle: sub == null ? null : Text(sub), value: v, onChanged: on));

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(padding: Space.page, children: [
        Readable(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            group('Appearance', [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.sm),
                child: SegmentedButton<ThemeMode>(
                  segments: const [
                    ButtonSegment(value: ThemeMode.system, label: Text('Auto'), icon: Icon(Icons.brightness_auto_outlined)),
                    ButtonSegment(value: ThemeMode.light, label: Text('Light'), icon: Icon(Icons.light_mode_outlined)),
                    ButtonSegment(value: ThemeMode.dark, label: Text('Dark'), icon: Icon(Icons.dark_mode_outlined)),
                  ],
                  selected: {s.themeMode},
                  onSelectionChanged: (v) => set((x) => x.copyWith(themeMode: v.first)),
                ),
              ),
              Bleed(child: ListTile(
                contentPadding: tileInset,
                title: const Text('Text size'),
                // Applied when the finger lifts: changing the text size rebuilds the whole app.
                subtitle: _LiveSlider(
                  value: s.textScale.clamp(0.9, 1.6),
                  min: 0.9,
                  max: 1.6,
                  divisions: 7,
                  label: (v) => '${(v * 100).round()}%',
                  onDone: (v) => set((x) => x.copyWith(textScale: v)),
                ),
              )),
              toggle('High contrast', 'Stronger colours and outlines', s.highContrast, (v) => set((x) => x.copyWith(highContrast: v))),
              toggle('Larger touch targets', 'Bigger buttons and rows, easier to tap', s.largeTargets, (v) => set((x) => x.copyWith(largeTargets: v))),
              toggle('Reduce motion', 'Fewer animations, instant map moves', s.reduceMotion, (v) => set((x) => x.copyWith(reduceMotion: v))),
              toggle('Haptic feedback', null, s.haptics, (v) => set((x) => x.copyWith(haptics: v))),
            ]),
            if (!(session?.isPersonal ?? false)) group('Getting around', [
              Bleed(child: ListTile(
                contentPadding: tileInset,
                title: const Text('Default route'),
                trailing: DropdownButton<RouteMode>(
                  value: s.defaultRoute,
                  underline: const SizedBox.shrink(),
                  items: [for (final m in RouteMode.values) DropdownMenuItem(value: m, child: Text(m.label, overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => set((x) => x.copyWith(defaultRoute: v)),
                ),
              )),
              toggle('Step-free routes only', 'Never use stairs', s.avoidStairs, (v) => set((x) => x.copyWith(avoidStairs: v))),
              toggle('Prefer lifts', null, s.preferElevators, (v) => set((x) => x.copyWith(preferElevators: v))),
              toggle('Avoid steep slopes', null, s.avoidSteep, (v) => set((x) => x.copyWith(avoidSteep: v))),
              toggle('Accessible restrooms only', null, s.needsAccessibleRestroom, (v) => set((x) => x.copyWith(needsAccessibleRestroom: v))),
              Bleed(child: ListTile(
                contentPadding: tileInset,
                title: Text('Walking pace · ${s.walkingMetersPerMinute} m/min'),
                subtitle: Slider(value: s.walkingMetersPerMinute.toDouble(), min: 40, max: 100, divisions: 6, onChanged: (v) => set((x) => x.copyWith(walkingMetersPerMinute: v.round()))),
              )),
              toggle('Keep the campus map offline', 'Routes keep working without a connection', s.keepOfflineMap, (v) => set((x) => x.copyWith(keepOfflineMap: v))),
              Bleed(child: ListTile(
                contentPadding: tileInset,
                title: const Text('Forget my location'),
                onTap: () {
                  ref.read(positionProvider.notifier).clear();
                  toast(context, 'Location cleared.');
                },
              )),
            ]),
            if (session != null) group('When Solvio is closed', [const ClosedAppNotificationsTile()]),
            if (session != null && !session.isPersonal)
              group('Safety', [
                Bleed(child: ListTile(
                  contentPadding: tileInset,
                  leading: const Icon(Icons.block),
                  title: const Text('Blocked people'),
                  subtitle: const Text("People you've blocked in the community"),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BlockedPeopleScreen())),
                )),
              ]),
            if (session != null && !session.isAdmin)
              group('Reminders', [
                toggle('Before each class', null, s.classReminders, (v) => setReminders((x) => x.copyWith(classReminders: v))),
                Bleed(child: ListTile(
                  contentPadding: tileInset,
                  title: const Text('How early'),
                  trailing: DropdownButton<int>(
                    // A dropdown must show one of its own options: older or synced values snap to the nearest.
                    value: nearestReminderOption(s.reminderBufferMinutes),
                    underline: const SizedBox.shrink(),
                    items: [for (final m in reminderOptions) DropdownMenuItem(value: m, child: Text('$m min', overflow: TextOverflow.ellipsis))],
                    onChanged: (v) => setReminders((x) => x.copyWith(reminderBufferMinutes: v)),
                  ),
                )),
                toggle('A day before deadlines', null, s.deadlineReminders, (v) => setReminders((x) => x.copyWith(deadlineReminders: v))),
                if (session.isStudent) toggle('Attendance warnings', 'When a course gets close to the minimum', s.attendanceAlerts, (v) => set((x) => x.copyWith(attendanceAlerts: v))),
                if (!session.isPersonal) toggle('Community activity', 'Replies to your posts and messages', s.communityAlerts, (v) => set((x) => x.copyWith(communityAlerts: v))),
              ]),
            group('Privacy & data', [
              if (!(session?.isPersonal ?? false)) toggle('Count me in "how busy"', 'Your check-ins add to the crowd map anonymously — your name is never stored with them.', s.sharePresence,
                  (v) => set((x) => x.copyWith(sharePresence: v))),
              toggle('Data saver', 'Refresh less often and skip photos on mobile data', s.dataSaver, (v) => set((x) => x.copyWith(dataSaver: v))),
            ]),
            group('About', [
              Bleed(child: ListTile(
                contentPadding: tileInset,
                title: const Text('Replay the welcome tour'),
                onTap: () {
                  set((x) => x.copyWith(onboarded: false));
                  Navigator.of(context).popUntil((r) => r.isFirst);
                },
              )),
              Bleed(child: ListTile(
                contentPadding: tileInset,
                title: const Text('Privacy policy'),
                trailing: const Icon(Icons.open_in_new, size: 18),
                onTap: () => openLink(context, '${ref.read(serverUrlProvider)}/privacy.html'),
              )),
              Bleed(child: const ListTile(contentPadding: tileInset, title: Text('Solvio 2.0'), subtitle: Text('Your data stays on your Solvio server, never with a third-party cloud service.'))),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// Minutes before a class that its reminder arrives.
const reminderOptions = [3, 5, 10, 15, 20, 30];

int nearestReminderOption(int minutes) =>
    reminderOptions.reduce((a, b) => (a - minutes).abs() <= (b - minutes).abs() ? a : b);

/// A slider that moves freely while dragged and reports only the final value.
class _LiveSlider extends StatefulWidget {
  const _LiveSlider({required this.value, required this.min, required this.max, required this.divisions, required this.label, required this.onDone});
  final double value, min, max;
  final int divisions;
  final String Function(double) label;
  final ValueChanged<double> onDone;

  @override
  State<_LiveSlider> createState() => _LiveSliderState();
}

class _LiveSliderState extends State<_LiveSlider> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final v = _drag ?? widget.value;
    return Slider(
      value: v,
      min: widget.min,
      max: widget.max,
      divisions: widget.divisions,
      label: widget.label(v),
      onChanged: (x) => setState(() => _drag = x),
      onChangeEnd: (x) {
        setState(() => _drag = null);
        widget.onDone(x);
      },
    );
  }
}
