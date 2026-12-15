import 'dart:math' as math;
import 'dart:ui' show Offset;

/// Steadies raw GPS fixes into a believable walking track.
///
/// A constant-velocity Kalman filter per axis (position + speed), in plan metres. Each fix is weighted by
/// its own reported accuracy, so a sharp ±4 m fix pulls hard and a vague ±40 m one barely moves the dot.
/// Fixes that would need an impossible running speed are ignored (one bad satellite fix shouldn't teleport
/// you), unless they keep coming, in which case the filter accepts that you really are somewhere else.
class GpsFilter {
  GpsFilter({this.accelNoise = 1.2, this.maxSpeed = 9});

  /// How sharply a walker can change speed (m/s²): higher follows turns faster, lower is smoother.
  final double accelNoise;

  /// Faster than this (m/s) between fixes is treated as a bad fix.
  final double maxSpeed;

  final _x = _Axis(), _y = _Axis();
  DateTime? _last;
  int _rejected = 0;

  Offset? get position => _last == null ? null : Offset(_x.p, _y.p);

  /// Estimated speed in m/s.
  double get speed => _last == null ? 0 : math.sqrt(_x.v * _x.v + _y.v * _y.v);

  /// Direction of travel in degrees clockwise from north (y grows southward), or null when standing still.
  double? get heading {
    if (speed < 0.5) return null;
    final deg = math.atan2(_x.v, -_y.v) * 180 / math.pi;
    return (deg + 360) % 360;
  }

  void reset() {
    _last = null;
    _rejected = 0;
  }

  Offset update(Offset fix, {required double accuracy, required DateTime at}) {
    final acc = accuracy.clamp(2.0, 200.0);
    final last = _last;
    if (last == null || at.difference(last).inSeconds > 30) {
      _x.reset(fix.dx, acc);
      _y.reset(fix.dy, acc);
      _last = at;
      return fix;
    }
    final dt = math.max(0.05, at.difference(last).inMilliseconds / 1000);
    _x.predict(dt, accelNoise);
    _y.predict(dt, accelNoise);

    // Gate: how far is the fix from where we expect to be, allowing for both uncertainties?
    final predicted = Offset(_x.p, _y.p);
    final gap = (fix - predicted).distance;
    final allowed = maxSpeed * dt + 3 * math.sqrt(acc * acc + _x.pp + _y.pp);
    if (gap > allowed && _rejected < 3) {
      _rejected++;
      _last = at;
      return predicted;
    }
    if (_rejected >= 3) {
      // Several fixes in a row agree we're elsewhere (e.g. after a tunnel): believe them.
      _x.reset(fix.dx, acc);
      _y.reset(fix.dy, acc);
      _rejected = 0;
      _last = at;
      return fix;
    }
    _rejected = 0;
    _x.correct(fix.dx, acc * acc);
    _y.correct(fix.dy, acc * acc);
    _last = at;
    return Offset(_x.p, _y.p);
  }
}

/// One axis of the filter: state [position, velocity] and its 2×2 covariance.
class _Axis {
  double p = 0, v = 0;
  double pp = 1, pv = 0, vv = 1;

  void reset(double pos, double acc) {
    p = pos;
    v = 0;
    pp = acc * acc;
    pv = 0;
    vv = 4;
  }

  void predict(double dt, double q) {
    p += v * dt;
    // P = F P Fᵀ + Q, with F = [[1, dt], [0, 1]] and white-acceleration process noise.
    final npp = pp + 2 * dt * pv + dt * dt * vv;
    final npv = pv + dt * vv;
    final q2 = q * q;
    pp = npp + q2 * math.pow(dt, 4) / 4;
    pv = npv + q2 * math.pow(dt, 3) / 2;
    vv = vv + q2 * dt * dt;
  }

  void correct(double z, double r) {
    final s = pp + r;
    final kp = pp / s, kv = pv / s;
    final y = z - p;
    p += kp * y;
    v += kv * y;
    final npp = (1 - kp) * pp;
    final npv = (1 - kp) * pv;
    final nvv = vv - kv * pv;
    pp = npp;
    pv = npv;
    vv = nvv;
  }
}
