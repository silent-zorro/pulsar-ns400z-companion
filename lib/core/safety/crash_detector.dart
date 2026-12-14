import 'dart:async';
import 'dart:math';

import 'package:sensors_plus/sensors_plus.dart';

enum CrashSensitivity { low, normal, high }

/// Flags a likely crash for a phone on a handlebar mount.
///
/// What a crash needs, all together:
/// 1. A hard jolt while riding (or within a few seconds of it).
/// 2. The phone ends up tilted well away from how it sat while riding.
///    A mounted phone turns with the bike, and while cornering the
///    cornering force keeps "down" through the bike, so leaning and hard
///    braking don't tilt it. Only a bike lying on its side does.
/// 3. The bike stays stopped, by GPS, for a while afterwards.
///
/// A hard stop, a pothole or a speed breaker gives (1) and maybe (3),
/// but never (2), so it no longer counts.
class CrashDetector {
  final double Function() currentSpeedKmh;
  final void Function(CrashSuspect s) onCrash;
  CrashSensitivity sensitivity;

  CrashDetector({
    required this.currentSpeedKmh,
    required this.onCrash,
    this.sensitivity = CrashSensitivity.normal,
  });

  /// Jolt that starts a check, in g (gravity included).
  double get impactG => switch (sensitivity) {
        CrashSensitivity.low => 6.0,
        CrashSensitivity.normal => 4.5,
        CrashSensitivity.high => 3.5,
      };

  /// How far the phone must end up tilted from its riding position.
  double get tiltDeg => switch (sensitivity) {
        CrashSensitivity.low => 60,
        CrashSensitivity.normal => 50,
        CrashSensitivity.high => 40,
      };

  static const double minSpeedBeforeKmh = 20;
  static const Duration speedLookback = Duration(seconds: 8);

  /// After the jolt, the bike gets this long to come to rest…
  static const Duration settleTime = Duration(seconds: 3);

  /// …then must stay tilted and stopped for this long.
  static const Duration holdTime = Duration(seconds: 10);
  static const double stoppedKmh = 5;

  StreamSubscription<AccelerometerEvent>? _sub;
  Timer? _ticker;
  bool get running => _sub != null || _manual;
  bool _manual = false;

  final List<(DateTime, double)> _speeds = [];
  // Slow average of the accelerometer while riding: "down" for the
  // mounted phone when the bike is upright.
  List<double>? _upright;
  _Check? _check;
  DateTime? _cooldownUntil;

  /// Last reason a check was dropped, for the connection log.
  String? lastDismissal;

  void start() {
    if (running) return;
    _sub = accelerometerEventStream(samplingPeriod: SensorInterval.gameInterval)
        .listen((e) => feed(e.x, e.y, e.z, DateTime.now()), onError: (_) {});
    _ticker = Timer.periodic(const Duration(milliseconds: 500), (_) => tick(DateTime.now()));
  }

  /// For tests: drive [feed] and [tick] by hand.
  void startManual() => _manual = true;

  void stop() {
    _sub?.cancel();
    _sub = null;
    _ticker?.cancel();
    _ticker = null;
    _manual = false;
    _speeds.clear();
    _check = null;
    _upright = null;
  }

  double _maxSpeedSince(DateTime t) =>
      _speeds.where((e) => !e.$1.isBefore(t)).fold(0.0, (m, e) => max(m, e.$2));

  /// One accelerometer sample (m/s²).
  void feed(double x, double y, double z, DateTime now) {
    final g = sqrt(x * x + y * y + z * z) / 9.81;
    final c = _check;
    if (c != null) {
      c.samples.add((now, x, y, z));
      return;
    }
    // Learn the upright position only while riding smoothly.
    final v = _lastSpeed;
    if (v >= 15 && g > 0.7 && g < 1.3) {
      final u = _upright;
      if (u == null) {
        _upright = [x, y, z];
      } else {
        const a = 0.02;
        _upright = [u[0] + a * (x - u[0]), u[1] + a * (y - u[1]), u[2] + a * (z - u[2])];
      }
    }
    if (g < impactG) return;
    if (_cooldownUntil != null && now.isBefore(_cooldownUntil!)) return;
    final before = _maxSpeedSince(now.subtract(speedLookback));
    if (before < minSpeedBeforeKmh || _upright == null) return;
    _check = _Check(start: now, peakG: g, speedBefore: before, upright: List.of(_upright!));
  }

  double _lastSpeed = 0;

  /// Called twice a second: samples speed and advances a running check.
  void tick(DateTime now) {
    _lastSpeed = currentSpeedKmh();
    _speeds.add((now, _lastSpeed));
    _speeds.removeWhere((e) => now.difference(e.$1) > const Duration(seconds: 20));

    final c = _check;
    if (c == null) return;
    final age = now.difference(c.start);
    if (age < settleTime) {
      c.peakG = max(c.peakG, _peakSince(c, c.start));
      return;
    }
    // Riding on after the jolt: it was a bump. (GPS lags a few seconds.)
    if (age > const Duration(seconds: 6) && _lastSpeed > 15) {
      _dismiss('still riding after a ${c.peakG.toStringAsFixed(1)} g jolt');
      return;
    }
    // Look at the last second of samples: where is "down" now?
    final recent = c.samples.where((s) => now.difference(s.$1) <= const Duration(seconds: 1));
    if (recent.isEmpty) return;
    final mean = [0.0, 0.0, 0.0];
    for (final s in recent) {
      mean[0] += s.$2;
      mean[1] += s.$3;
      mean[2] += s.$4;
    }
    final n = recent.length;
    for (var i = 0; i < 3; i++) {
      mean[i] /= n;
    }
    final tilt = _angle(mean, c.upright);
    c.maxTilt = max(c.maxTilt, tilt);
    final tilted = tilt >= tiltDeg;
    final stopped = _lastSpeed <= stoppedKmh;

    if (tilted && stopped) {
      c.heldSince ??= now;
      if (now.difference(c.heldSince!) >= holdTime) {
        _check = null;
        _cooldownUntil = now.add(const Duration(minutes: 2));
        onCrash(CrashSuspect(
          time: c.start,
          peakG: c.peakG,
          speedBeforeKmh: c.speedBefore,
          tiltDeg: tilt,
        ));
        return;
      }
    } else {
      c.heldSince = null;
    }
    // The bike never went over: a hard stop or a bump.
    if (age > settleTime + const Duration(seconds: 12) && c.heldSince == null) {
      _dismiss('${c.peakG.toStringAsFixed(1)} g jolt, but the bike stayed upright '
          '(max tilt ${c.maxTilt.toStringAsFixed(0)}°)');
      return;
    }
    if (age > const Duration(seconds: 60)) {
      _dismiss('no steady stop within a minute of the jolt');
      return;
    }
    // Keep memory bounded.
    if (c.samples.length > 4000) c.samples.removeRange(0, c.samples.length - 2000);
  }

  double _peakSince(_Check c, DateTime t) => c.samples
      .where((s) => !s.$1.isBefore(t))
      .fold(0.0, (m, s) => max(m, sqrt(s.$2 * s.$2 + s.$3 * s.$3 + s.$4 * s.$4) / 9.81));

  void _dismiss(String why) {
    lastDismissal = why;
    _check = null;
    onDismissed?.call(why);
  }

  void Function(String why)? onDismissed;

  static double _angle(List<double> a, List<double> b) {
    final dot = a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
    final la = sqrt(a[0] * a[0] + a[1] * a[1] + a[2] * a[2]);
    final lb = sqrt(b[0] * b[0] + b[1] * b[1] + b[2] * b[2]);
    if (la == 0 || lb == 0) return 0;
    return acos((dot / (la * lb)).clamp(-1.0, 1.0)) * 180 / pi;
  }

  /// For the settings screen's test button.
  void simulate() => onCrash(CrashSuspect(
      time: DateTime.now(), peakG: 0, speedBeforeKmh: 0, tiltDeg: 0, test: true));
}

class _Check {
  final DateTime start;
  double peakG;
  final double speedBefore;
  final List<double> upright;
  final List<(DateTime, double, double, double)> samples = [];
  DateTime? heldSince;
  double maxTilt = 0;
  _Check({required this.start, required this.peakG, required this.speedBefore, required this.upright});
}

class CrashSuspect {
  final DateTime time;
  final double peakG;
  final double speedBeforeKmh;
  final double tiltDeg;
  final bool test;
  const CrashSuspect({
    required this.time,
    required this.peakG,
    required this.speedBeforeKmh,
    this.tiltDeg = 0,
    this.test = false,
  });
}
