import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:solvio/core/api.dart';
import 'package:solvio/core/session.dart';
import 'package:solvio/map/ar_navigation.dart';
import 'package:solvio/map/graph.dart';

void main() {
  late CampusGraph g;
  late RoutePlanner planner;

  setUpAll(() {
    final j = jsonDecode(File('test/fixtures/demo_campus.json').readAsStringSync()) as Map<String, dynamic>;
    g = CampusGraph((j['graph'] as Map).cast<String, dynamic>(), asJsonList(j['pois']).map(Poi.fromJson).toList());
    planner = RoutePlanner(g);
  });

  String node(String poiId) => g.poiById[poiId]!.nodeId!;

  test('derives buildings and floors from the graph', () {
    expect(g.buildings.keys, containsAll(['Science Block', 'Library', 'Engineering Hall', 'Student Centre']));
    expect(g.buildings['Science Block']!.floors, [0, 1, 2, 3]);
  });

  test('fastest route from the gate to a 2nd-floor lecture hall ends there and changes floor', () {
    final r = planner.plan('OUT-GATE', node('sci-201'), RouteMode.fastest, const RoutePrefs())!;
    expect(r.nodeIds.last, node('sci-201'));
    expect(r.floorChanges, greaterThan(0));
    expect(r.steps.last.kind, StepKind.arrive);
    expect(r.minutes, greaterThan(0));
  });

  test('step-free mode never uses stairs or inaccessible edges', () {
    final r = planner.plan(node('lib-desk'), node('sci-301'), RouteMode.accessible, const RoutePrefs())!;
    expect(r.edges.any((e) => e.type == EdgeType.stairs || !e.accessible), isFalse);
    expect(r.stepFree, isTrue);
  });

  test('avoid-steep pushes routes off the steep ramp when a flat path exists', () {
    final steep = planner.plan('OUT-QUAD', node('eng-e101'), RouteMode.shortest, const RoutePrefs())!;
    final flat = planner.plan('OUT-QUAD', node('eng-e101'), RouteMode.shortest, const RoutePrefs(avoidSteep: true))!;
    expect(steep.edges.any((e) => e.steep), isTrue);
    expect(flat.edges.any((e) => e.steep), isFalse);
  });

  test('a broken elevator report forces the stairs, or no route in step-free mode', () {
    final elevatorEdges = g.edgesOf('SCI-1-E').where((e) => e.type == EdgeType.elevator).map((e) => e.key).toSet();
    final blocked = g.blockedKeys([LiveReport('r', 'elevatorBroken', 'SCI-1-E', null, 2, true, false, null)]);
    expect(blocked, containsAll(elevatorEdges));
    final r = planner.plan('SCI-0-ENT', node('sci-201'), RouteMode.fastest, RoutePrefs(blocked: blocked))!;
    expect(r.edges.where((e) => e.type == EdgeType.elevator && blocked.contains(e.key)), isEmpty);
  });

  test('indoor mode prefers the skybridge between Science Block and Library', () {
    final r = planner.plan(node('sci-101'), node('lib-reading'), RouteMode.indoor, const RoutePrefs())!;
    expect(r.outdoorMeters, 0);
  });

  test('alternatives are distinct', () {
    final alts = planner.alternatives('OUT-GATE', node('sci-301'), const RoutePrefs());
    expect(alts.map((a) => a.signature()).toSet().length, alts.length);
    expect(alts.length, greaterThanOrEqualTo(2));
  });

  test('instructions read naturally', () {
    final r = planner.plan('SCI-0-ENT', node('sci-201'), RouteMode.fastest, const RoutePrefs())!;
    final text = r.steps.map((s) => s.text).join(' | ');
    expect(text, contains('Floor 2'));
    expect(combinedInstruction(r.steps, 0), contains(', then '));
  });

  test('camera view arrows match each step', () {
    final r = planner.plan('OUT-GATE', node('sci-201'), RouteMode.fastest, const RoutePrefs())!;
    for (var i = 0; i < r.steps.length; i++) {
      final d = arDirection(g, r, i);
      expect(d.turn, inInclusiveRange(-180, 180));
      expect(d.spoken, isNotEmpty);
      if (r.steps[i].kind == StepKind.stairs || r.steps[i].kind == StepKind.elevator) {
        expect(d.floorDelta, isNot(0));
        expect(d.spoken, contains(d.floorDelta > 0 ? 'up' : 'down'));
      }
    }
    expect(arDirection(g, r, r.steps.length - 1).spoken, 'You have arrived');
  });
}
