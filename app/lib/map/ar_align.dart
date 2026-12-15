import 'dart:math' as math;
import 'dart:ui' show Offset;

/// Maps between ARCore's world (metres; x and z horizontal, y up, arbitrary start and heading) and the
/// campus map (metres; x east, y south). Both are horizontal planes of the same handedness, so a rotation
/// [yaw] plus a shift [t] lines them up exactly:  map = R(yaw) · (ax, az) + t.
class ArAlignment {
  final double yaw; // radians
  final Offset t;
  final int floor;
  const ArAlignment(this.yaw, this.t, this.floor);

  Offset toMap(double ax, double az) {
    final c = math.cos(yaw), s = math.sin(yaw);
    return Offset(c * ax - s * az + t.dx, s * ax + c * az + t.dy);
  }

  /// Map point → AR (x, z).
  Offset toAr(Offset m) {
    final c = math.cos(yaw), s = math.sin(yaw);
    final dx = m.dx - t.dx, dy = m.dy - t.dy;
    return Offset(c * dx + s * dy, -s * dx + c * dy);
  }

  /// Direction on the map (radians, atan2 of map vector) for an AR horizontal direction.
  double mapAngleOf(double ax, double az) => math.atan2(az, ax) + yaw;

  /// From one sign whose facing is known: where it is in AR, which way its face points in AR, and the
  /// same two things on the map. Exact up to the accuracy of the wall measurement (~1–3°).
  factory ArAlignment.fromSign({
    required Offset signMap,
    required double facingBearingDeg,
    required Offset signAr,
    required Offset normalAr,
    required int floor,
  }) {
    final yaw = _wrap(math.atan2(bearingToMap(facingBearingDeg).dy, bearingToMap(facingBearingDeg).dx) - math.atan2(normalAr.dy, normalAr.dx));
    return ArAlignment.at(yaw, signMap, signAr, floor);
  }

  /// From two or more signs (no facing needed): the rotation and shift that best fit all of them
  /// (least squares). Two signs 5 m apart already pin the heading to within a degree or so.
  static ArAlignment? fromPoints(List<(Offset map, Offset ar)> pairs, int floor) {
    if (pairs.length < 2) return null;
    var mm = Offset.zero, ma = Offset.zero;
    for (final (m, a) in pairs) {
      mm += m;
      ma += a;
    }
    mm = mm / pairs.length.toDouble();
    ma = ma / pairs.length.toDouble();
    var sxx = 0.0, sxy = 0.0;
    var spread = 0.0;
    for (final (m, a) in pairs) {
      final p = a - ma, q = m - mm;
      sxx += p.dx * q.dx + p.dy * q.dy; // cos part
      sxy += p.dx * q.dy - p.dy * q.dx; // sin part
      spread = math.max(spread, p.distance);
    }
    if (spread < 1.5) return null; // signs too close together to trust the heading
    final yaw = math.atan2(sxy, sxx);
    return ArAlignment.at(yaw, mm, ma, floor);
  }

  /// From walking: the user stood at [startMap] (known from a sign) and walked along the route towards
  /// [routeDirMap]; the AR displacement during that walk gives the heading.
  factory ArAlignment.fromWalk({required Offset startMap, required Offset startAr, required Offset nowAr, required Offset routeDirMap, required int floor}) {
    final d = nowAr - startAr;
    final yaw = _wrap(math.atan2(routeDirMap.dy, routeDirMap.dx) - math.atan2(d.dy, d.dx));
    return ArAlignment.at(yaw, startMap, startAr, floor);
  }

  factory ArAlignment.at(double yaw, Offset mapPoint, Offset arPoint, int floor) {
    final c = math.cos(yaw), s = math.sin(yaw);
    final rotated = Offset(c * arPoint.dx - s * arPoint.dy, s * arPoint.dx + c * arPoint.dy);
    return ArAlignment(yaw, mapPoint - rotated, floor);
  }

  /// Compass bearing (0 = north, 90 = east) → unit vector on the map (x east, y south).
  static Offset bearingToMap(double deg) {
    final r = deg * math.pi / 180;
    return Offset(math.sin(r), -math.cos(r));
  }

  static double _wrap(double a) {
    while (a > math.pi) {
      a -= 2 * math.pi;
    }
    while (a < -math.pi) {
      a += 2 * math.pi;
    }
    return a;
  }
}

/// Projects a 3D AR point to screen pixels with ARCore's column-major view and projection matrices.
/// Returns null for points behind the camera.
Offset? projectAr(List<double> view, List<double> proj, double x, double y, double z, double width, double height) {
  List<double> mul(List<double> m, List<double> v) => [
        m[0] * v[0] + m[4] * v[1] + m[8] * v[2] + m[12] * v[3],
        m[1] * v[0] + m[5] * v[1] + m[9] * v[2] + m[13] * v[3],
        m[2] * v[0] + m[6] * v[1] + m[10] * v[2] + m[14] * v[3],
        m[3] * v[0] + m[7] * v[1] + m[11] * v[2] + m[15] * v[3],
      ];
  final eye = mul(view, [x, y, z, 1]);
  if (eye[2] > -0.1) return null; // camera looks down -Z: anything with z > -0.1 is behind or too close
  final clip = mul(proj, eye);
  if (clip[3].abs() < 1e-6) return null;
  final nx = clip[0] / clip[3], ny = clip[1] / clip[3];
  return Offset((nx + 1) / 2 * width, (1 - ny) / 2 * height);
}
