import 'dart:async';
import 'dart:math';

import 'package:sensors_plus/sensors_plus.dart';

/// Lean angle for a phone on a handlebar mount.
///
/// Tilting the phone can't measure lean: in a steady corner the cornering
/// force and gravity add up to a pull straight down through the bike, so
/// the accelerometer reads "upright". Instead we use the turn itself.
/// A bike leaned at angle φ turns at a rate where sin φ = v·r / g, with r
/// the rotation rate around the bike's own up-axis (which the gyroscope
/// measures) and v the speed.
class LeanMeter {
  final double Function() speedKmh;
  LeanMeter({required this.speedKmh});

  /// Below this speed lean is shown as 0: the formula needs real speed.
  static const double minKmh = 15;
  static const double maxDeg = 65;

  /// Degrees, negative = left, positive = right.
  double lean = 0;
  double maxLeft = 0; // positive numbers
  double maxRight = 0;

  List<double>? _up; // the bike's up-axis in phone coordinates
  StreamSubscription<AccelerometerEvent>? _acc;
  StreamSubscription<GyroscopeEvent>? _gyro;
  bool get running => _acc != null;

  void start() {
    if (running) return;
    _acc = accelerometerEventStream(samplingPeriod: SensorInterval.gameInterval)
        .listen((e) => feedAccel(e.x, e.y, e.z), onError: (_) {});
    _gyro = gyroscopeEventStream(samplingPeriod: SensorInterval.gameInterval)
        .listen((e) => feedGyro(e.x, e.y, e.z), onError: (_) {});
  }

  void stop() {
    _acc?.cancel();
    _gyro?.cancel();
    _acc = null;
    _gyro = null;
    lean = 0;
  }

  void resetMax() {
    maxLeft = 0;
    maxRight = 0;
  }

  /// m/s². A slow average gives the bike's up-axis, which holds even in
  /// corners for the reason above; vibration averages out.
  void feedAccel(double x, double y, double z) {
    final g = sqrt(x * x + y * y + z * z);
    if (g < 0.6 * 9.81 || g > 1.5 * 9.81) return; // bumps
    final n = [x / g, y / g, z / g];
    final u = _up;
    if (u == null) {
      _up = n;
      return;
    }
    const a = 0.01;
    final m = [u[0] + a * (n[0] - u[0]), u[1] + a * (n[1] - u[1]), u[2] + a * (n[2] - u[2])];
    final l = sqrt(m[0] * m[0] + m[1] * m[1] + m[2] * m[2]);
    _up = [m[0] / l, m[1] / l, m[2] / l];
  }

  /// rad/s.
  void feedGyro(double x, double y, double z) {
    final u = _up;
    final v = speedKmh() / 3.6;
    if (u == null || v * 3.6 < minKmh) {
      lean *= 0.9; // ease back to 0 when slowing down
      return;
    }
    // Turning left (anticlockwise seen from above) is a positive rate
    // around "up", and the bike leans left, which we show as negative.
    final r = x * u[0] + y * u[1] + z * u[2];
    final s = (v * r / 9.81).clamp(-1.0, 1.0);
    final raw = (-asin(s) * 180 / pi).clamp(-maxDeg, maxDeg);
    lean += 0.12 * (raw - lean); // ~0.3 s smoothing at 50 Hz
    if (v * 3.6 >= 20) {
      if (-lean > maxLeft) maxLeft = -lean;
      if (lean > maxRight) maxRight = lean;
    }
  }
}
