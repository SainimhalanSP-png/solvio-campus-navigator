import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:solvio/core/session.dart';
import 'package:solvio/map/graph.dart';
import 'package:solvio/map/gps_filter.dart';

/// A random campus-like network: points scattered on a plane, each joined to its nearest neighbours,
/// with path lengths equal to (or a bit longer than) the straight line, as real paths are.
CampusGraph randomCampus(int seed, {int n = 160}) {
  final r = math.Random(seed);
  final pts = [for (var i = 0; i < n; i++) Offset(r.nextDouble() * 600, r.nextDouble() * 400)];
  final nodes = [
    for (var i = 0; i < n; i++) {'id': 'n$i', 'label': 'P$i', 'building': 'Outdoor', 'floor': 0, 'x': pts[i].dx, 'y': pts[i].dy, 'kind': 'place'},
  ];
  final edges = <Map<String, Object>>[];
  final seen = <String>{};
  for (var i = 0; i < n; i++) {
    final order = List.generate(n, (j) => j)..sort((a, b) => (pts[a] - pts[i]).distance.compareTo((pts[b] - pts[i]).distance));
    for (final j in order.skip(1).take(3)) {
      final key = i < j ? '$i-$j' : '$j-$i';
      if (!seen.add(key)) continue;
      edges.add({
        'fromId': 'n$i',
        'toId': 'n$j',
        'distanceMeters': (pts[i] - pts[j]).distance * (1 + r.nextDouble() * 0.3),
        'type': r.nextDouble() < 0.08 ? 'stairs' : 'outdoor',
        'wheelchairAccessible': true,
      });
    }
  }
  return CampusGraph({'nodes': nodes, 'edges': edges}, const []);
}

/// Plain Dijkstra with no heuristic, as the reference answer.
double reference(CampusGraph g, RoutePlanner p, String from, String to, RoutePrefs prefs) {
  final dist = <String, double>{from: 0};
  final done = <String>{};
  while (true) {
    String? u;
    for (final e in dist.entries) {
      if (!done.contains(e.key) && (u == null || e.value < dist[u]!)) u = e.key;
    }
    if (u == null) return double.infinity;
    if (u == to) return dist[u]!;
    done.add(u);
    for (final e in g.edgesOf(u)) {
      final nd = dist[u]! + p.edgeSeconds(e, prefs);
      if (nd < (dist[e.toId] ?? double.infinity)) dist[e.toId] = nd;
    }
  }
}

void main() {
  test('A* finds exactly the fastest route (checked against plain Dijkstra on 30 random campuses)', () {
    const prefs = RoutePrefs();
    for (var seed = 0; seed < 30; seed++) {
      final g = randomCampus(seed);
      final planner = RoutePlanner(g);
      final r = math.Random(seed + 1000);
      for (var k = 0; k < 5; k++) {
        final a = 'n${r.nextInt(160)}', b = 'n${r.nextInt(160)}';
        final want = reference(g, planner, a, b, prefs);
        final got = planner.plan(a, b, RouteMode.fastest, prefs);
        if (want.isInfinite) {
          expect(got, isNull);
        } else {
          final secs = got!.edges.fold<double>(0, (s, e) => s + planner.edgeSeconds(e, prefs));
          expect(secs, closeTo(want, 1e-6), reason: 'seed $seed, $a → $b');
        }
      }
    }
  });

  test('with several doors, the route goes to the one that is quickest to reach', () {
    final g = randomCampus(7);
    final planner = RoutePlanner(g);
    const prefs = RoutePrefs();
    final best = ['n10', 'n80', 'n150']
        .map((d) => planner.plan('n0', d, RouteMode.fastest, prefs))
        .whereType<PlannedRoute>()
        .reduce((a, b) => a.seconds <= b.seconds ? a : b);
    final multi = planner.planMulti({'n0': 0}, {'n10', 'n80', 'n150'}, RouteMode.fastest, prefs)!;
    expect(multi.nodeIds.last, best.nodeIds.last);
    expect(multi.seconds, best.seconds);
  });

  test('a route from a point part-way along a path starts from the better end of it', () {
    final g = randomCampus(3);
    final e = g.edges.firstWhere((e) => e.type == EdgeType.outdoor);
    final a = g.nodes[e.fromId]!.pos, b = g.nodes[e.toId]!.pos;
    final point = a + (b - a) * 0.9; // nearly at the "to" end
    final starts = RoutePlanner(g).startsAt(point);
    expect(starts[e.toId]!, lessThan(starts[e.fromId]!));
  });

  test('GPS smoothing: steadies a jittery fix stream and rejects an impossible jump', () {
    final f = GpsFilter();
    final r = math.Random(1);
    Offset? out;
    // Walking east at 1.4 m/s for 60 s, with ±8 m noise on every fix.
    var rawErr = 0.0, smoothErr = 0.0;
    for (var t = 0; t < 60; t++) {
      final truth = Offset(1.4 * t, 0);
      final noisy = truth + Offset((r.nextDouble() - 0.5) * 16, (r.nextDouble() - 0.5) * 16);
      out = f.update(noisy, accuracy: 8, at: DateTime(2026).add(Duration(seconds: t)));
      if (t > 10) {
        rawErr += (noisy - truth).distance;
        smoothErr += (out - truth).distance;
      }
    }
    expect(smoothErr, lessThan(rawErr * 0.75));
    // A fix 300 m away one second later (a bad satellite fix) is not believed.
    final jump = f.update(out! + const Offset(300, 0), accuracy: 8, at: DateTime(2026).add(const Duration(seconds: 61)));
    expect((jump - out).distance, lessThan(20));
  });
}
