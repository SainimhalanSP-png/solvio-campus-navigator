import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../map/campus_state.dart';

/// Tab indices are the same for every role so "open on map" works from anywhere.
class Tabs {
  static const home = 0;
  static const map = 1;
  static const third = 2; // Academics (students) / Classes (teachers) / Campus admin
  static const planner = 3;
  static const community = 4;
}

class ShellTab extends Notifier<int> {
  @override
  int build() => Tabs.home;
  void go(int tab) => state = tab;
}

final shellTabProvider = NotifierProvider<ShellTab, int>(ShellTab.new);

/// Switch to the map and focus a place (optionally starting the route right away).
void showOnMap(WidgetRef ref, {String? poiId, String? nodeId, bool navigate = false}) {
  ref.read(mapIntentProvider.notifier).show(poiId: poiId, nodeId: nodeId, navigate: navigate);
  ref.read(shellTabProvider.notifier).go(Tabs.map);
}
