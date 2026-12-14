import 'package:flutter_test/flutter_test.dart';
import 'package:pulsar_ns400z_companion/core/safety/crash_detector.dart';

/// Drives the detector with a fake clock: 50 Hz accelerometer, 2 Hz ticks.
class Rig {
  double speed = 0;
  final crashes = <CrashSuspect>[];
  final dismissed = <String>[];
  late final CrashDetector d;
  var t = DateTime(2026, 10, 20, 9);
  // Gravity as the phone sees it, in m/s².
  List<double> down = [0, 0, 9.81];

  Rig({CrashSensitivity s = CrashSensitivity.normal}) {
    d = CrashDetector(currentSpeedKmh: () => speed, onCrash: crashes.add, sensitivity: s)
      ..onDismissed = dismissed.add
      ..startManual();
  }

  /// Runs [seconds] of time; [vibe] adds handlebar buzz.
  void run(double seconds, {double vibe = 0.15}) {
    final steps = (seconds * 50).round();
    for (var i = 0; i < steps; i++) {
      t = t.add(const Duration(milliseconds: 20));
      final w = (i % 2 == 0 ? 1 : -1) * vibe * 9.81;
      d.feed(down[0] + w, down[1], down[2] - w, t);
      if (i % 25 == 0) d.tick(t);
    }
  }

  void jolt(double g) {
    t = t.add(const Duration(milliseconds: 20));
    d.feed(0, g * 9.81, 0, t);
  }
}

void main() {
  test('hard stop with a big jolt but the bike upright is not a crash', () {
    final r = Rig()..speed = 70;
    r.run(20);
    r.jolt(5.5);
    r.speed = 30;
    r.run(2);
    r.speed = 0;
    r.run(40);
    expect(r.crashes, isEmpty);
    expect(r.dismissed.single, contains('stayed upright'));
  });

  test('pothole then riding on is not a crash', () {
    final r = Rig()..speed = 60;
    r.run(20);
    r.jolt(7);
    r.run(15);
    expect(r.crashes, isEmpty);
  });

  test('jolt, bike on its side and stopped is a crash', () {
    final r = Rig()..speed = 50;
    r.run(20);
    r.jolt(6);
    r.down = [9.81, 0, 0.8]; // lying on its side, ~85° over
    r.speed = 12;
    r.run(2, vibe: 0.05);
    r.speed = 0;
    r.run(20, vibe: 0.01);
    expect(r.crashes, hasLength(1));
    expect(r.crashes.single.tiltDeg, greaterThan(60));
  });

  test('side stand lean after a jolt is not a crash', () {
    final r = Rig()..speed = 40;
    r.run(20);
    r.jolt(5);
    r.speed = 0;
    r.down = [2.2, 0, 9.56]; // ~13° on the side stand
    r.run(40, vibe: 0.01);
    expect(r.crashes, isEmpty);
  });

  test('low sensitivity ignores a 5 g jolt', () {
    final r = Rig(s: CrashSensitivity.low)..speed = 50;
    r.run(20);
    r.jolt(5);
    r.down = [9.81, 0, 0.8];
    r.speed = 0;
    r.run(30, vibe: 0.01);
    expect(r.crashes, isEmpty);
  });

  test('a jolt while parked never starts a check', () {
    final r = Rig()..speed = 0;
    r.run(20);
    r.jolt(8);
    r.down = [9.81, 0, 0.8];
    r.run(30, vibe: 0.01);
    expect(r.crashes, isEmpty);
  });
}
