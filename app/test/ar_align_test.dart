import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:solvio/map/ar_align.dart';

void main() {
  // A made-up "truth": AR's world is the map turned by 37° and shifted. Every solver must recover it.
  const trueYaw = 37 * math.pi / 180;
  const shift = Offset(120.5, -48.25);
  Offset mapOf(Offset ar) => Offset(math.cos(trueYaw) * ar.dx - math.sin(trueYaw) * ar.dy, math.sin(trueYaw) * ar.dx + math.cos(trueYaw) * ar.dy) + shift;

  void expectClose(Offset a, Offset b, [double tol = 1e-6]) {
    expect((a - b).distance, lessThan(tol), reason: '$a vs $b');
  }

  test('one sign with a known facing pins position and heading exactly', () {
    const signAr = Offset(2, -3);
    final signMap = mapOf(signAr);
    // The sign faces east on the map (bearing 90°). In AR that direction is the map's east turned back by the yaw.
    const east = Offset(1, 0);
    final normalAr = Offset(math.cos(-trueYaw) * east.dx - math.sin(-trueYaw) * east.dy, math.sin(-trueYaw) * east.dx + math.cos(-trueYaw) * east.dy);
    final a = ArAlignment.fromSign(signMap: signMap, facingBearingDeg: 90, signAr: signAr, normalAr: normalAr, floor: 1);
    expect(a.yaw, closeTo(trueYaw, 1e-9));
    for (final p in const [Offset(0, 0), Offset(10, 4), Offset(-7, 22)]) {
      expectClose(a.toMap(p.dx, p.dy), mapOf(p));
      expectClose(a.toAr(mapOf(p)), p);
    }
  });

  test('two or more signs fit the heading without any facing', () {
    final pairs = [for (final ar in const [Offset(0, 0), Offset(6, 1), Offset(3, 9)]) (mapOf(ar), ar)];
    final a = ArAlignment.fromPoints(pairs, 0)!;
    expect(a.yaw, closeTo(trueYaw, 1e-9));
    expectClose(a.toMap(20, -5), mapOf(const Offset(20, -5)));
  });

  test('signs that are too close together are not trusted for heading', () {
    expect(ArAlignment.fromPoints([(mapOf(Offset.zero), Offset.zero), (mapOf(const Offset(0.5, 0)), const Offset(0.5, 0))], 0), isNull);
  });

  test('a short walk along the corridor gives the heading', () {
    const start = Offset(1, 1), now = Offset(4, 5);
    final dirMap = mapOf(now) - mapOf(start);
    final a = ArAlignment.fromWalk(startMap: mapOf(start), startAr: start, nowAr: now, routeDirMap: dirMap / dirMap.distance, floor: 0);
    expect(a.yaw, closeTo(trueYaw, 1e-9));
    expectClose(a.toMap(9, -2), mapOf(const Offset(9, -2)));
  });

  test('a 2° error in the wall measurement moves a point 10 m away by about 35 cm', () {
    final good = ArAlignment.at(trueYaw, mapOf(Offset.zero), Offset.zero, 0);
    final off = ArAlignment.at(trueYaw + 2 * math.pi / 180, mapOf(Offset.zero), Offset.zero, 0);
    final d = (good.toMap(10, 0) - off.toMap(10, 0)).distance;
    expect(d, closeTo(0.349, 0.01));
  });

  test('bearings map to the plan (x east, y south)', () {
    expectClose(ArAlignment.bearingToMap(0), const Offset(0, -1));
    expectClose(ArAlignment.bearingToMap(90), const Offset(1, 0));
    expectClose(ArAlignment.bearingToMap(180), const Offset(0, 1));
  });

  test('projection: a point straight ahead lands in the centre; one behind is hidden', () {
    final identity = [1.0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1].map((e) => e.toDouble()).toList();
    // Simple perspective: near 0.1, far 100, 90° field of view.
    const n = 0.1, f = 100.0;
    final proj = [1.0, 0, 0, 0, 0, 1, 0, 0, 0, 0, -(f + n) / (f - n), -1, 0, 0, -2 * f * n / (f - n), 0].map((e) => e.toDouble()).toList();
    final c = projectAr(identity, proj, 0, 0, -5, 400, 800)!;
    expectClose(c, const Offset(200, 400), 1e-6);
    expect(projectAr(identity, proj, 0, 0, 5, 400, 800), isNull);
    final right = projectAr(identity, proj, 1, 0, -5, 400, 800)!;
    expect(right.dx, greaterThan(200));
    final below = projectAr(identity, proj, 0, -1, -5, 400, 800)!;
    expect(below.dy, greaterThan(400));
  });
}
