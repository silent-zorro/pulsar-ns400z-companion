import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:pulsar_ns400z_companion/core/fuel/fuel_log.dart';
import 'package:pulsar_ns400z_companion/core/ride/launch_timer.dart';
import 'package:pulsar_ns400z_companion/core/ride/lean_meter.dart';
import 'package:pulsar_ns400z_companion/core/ride/ride_history.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('lean meter', () {
    // A steady corner at [kmh] with lean [deg] (+ right, - left).
    LeanMeter corner(double kmh, double deg, {List<double> up = const [0, 0, 1]}) {
      final m = LeanMeter(speedKmh: () => kmh);
      final v = kmh / 3.6;
      // Positive rate around "up" is a left turn.
      final r = -9.81 * sin(deg * pi / 180) / v;
      for (var i = 0; i < 300; i++) {
        m.feedAccel(up[0] * 9.81, up[1] * 9.81, up[2] * 9.81);
        m.feedGyro(up[0] * r, up[1] * r, up[2] * r);
      }
      return m;
    }

    test('reads a 30° left corner', () {
      final m = corner(60, -30);
      expect(m.lean, closeTo(-30, 1));
      expect(m.maxLeft, closeTo(30, 1));
      expect(m.maxRight, 0);
    });

    test('reads a 40° right corner with the phone mounted at an angle', () {
      final up = [0.0, sin(0.6), cos(0.6)]; // phone tilted back on its mount
      final m = corner(80, 40, up: up);
      expect(m.lean, closeTo(40, 1));
    });

    test('shows nothing at walking pace', () {
      expect(corner(8, 30).lean.abs(), lessThan(1));
    });
  });

  group('launch timer', () {
    test('times 0–60 and 0–100 from 1 Hz GPS', () {
      final lt = LaunchTimer();
      final results = <int, double>{};
      lt.onResult = (t, s, _) => results[t] = s;
      final t0 = DateTime(2026, 10, 20, 10);
      // Constant 25 km/h per second: 60 at 2.4 s, 100 at 4.0 s.
      for (var i = 0; i <= 6; i++) {
        lt.feed(i == 0 ? 0 : 25.0 * i, t0.add(Duration(seconds: i)));
      }
      // The launch starts when speed passes ~1 km/h (0.04 s in).
      expect(results[60], closeTo(2.36, 0.05));
      expect(results[100], closeTo(3.96, 0.05));
      expect(lt.best100, results[100]);
    });

    test('lifting off cancels the run', () {
      final lt = LaunchTimer();
      final results = <int, double>{};
      lt.onResult = (t, s, _) => results[t] = s;
      final t0 = DateTime(2026, 10, 20, 10);
      final speeds = <double>[0, 20, 40, 30, 50, 70, 90, 110];
      for (var i = 0; i < speeds.length; i++) {
        lt.feed(speeds[i], t0.add(Duration(seconds: i)));
      }
      expect(results, isEmpty);
    });
  });

  group('ride history', () {
    test('records a ride with its route and ends it after a long stop', () async {
      final dir = await Directory.systemTemp.createTemp('ns400z_rides');
      addTearDown(() => dir.delete(recursive: true));
      final h = RideHistory();
      await h.open(dir.path);
      var t = DateTime(2026, 10, 20, 8);
      var trip = 0.0;
      var moving = 0;
      for (var i = 0; i < 120; i++) {
        t = t.add(const Duration(seconds: 1));
        trip += 0.0139; // ~50 km/h
        moving++;
        h.feed(now: t, speedKmh: 50, tripKm: trip, movingSeconds: moving,
            lat: 10.00 + i * 0.000125, lng: 20.00, leanLeft: 12, leanRight: 20);
      }
      expect(h.current, isNotNull);
      for (var i = 0; i < 6 * 60; i++) {
        t = t.add(const Duration(seconds: 1));
        h.feed(now: t, speedKmh: 0, tripKm: trip, movingSeconds: moving);
      }
      expect(h.current, isNull);
      expect(h.rides, hasLength(1));
      final r = h.rides.single;
      expect(r.distanceKm, closeTo(1.65, 0.05));
      expect(r.maxLeanRight, 20);
      expect(r.points.length, greaterThan(30));
      expect(r.mapsUrl(), contains('origin=10.0'));

      final again = RideHistory();
      await again.open(dir.path);
      expect(again.rides.single.distanceKm, closeTo(r.distanceKm, 0.001));
    });

    test('a short hop is not kept', () async {
      final h = RideHistory();
      var t = DateTime(2026, 10, 20, 8);
      for (var i = 0; i < 20; i++) {
        t = t.add(const Duration(seconds: 1));
        h.feed(now: t, speedKmh: 20, tripKm: i * 0.005, movingSeconds: i);
      }
      h.finish();
      expect(h.rides, isEmpty);
    });
  });

  group('fuel log', () {
    test('km/l between full tanks and range', () async {
      final f = FuelLog();
      await f.load();
      await f.add(FillUp(date: DateTime(2026, 10, 1), odometerKm: 1000, litres: 10));
      expect(f.kmpl, isNull);
      expect(f.rangeKm(1000), closeTo(12 * FuelLog.typicalKmpl, 0.1));
      await f.add(FillUp(date: DateTime(2026, 10, 5), odometerKm: 1150, litres: 3, full: false));
      await f.add(FillUp(date: DateTime(2026, 10, 9), odometerKm: 1300, litres: 7));
      expect(f.kmpl, closeTo(30, 0.01)); // 300 km on 10 L
      expect(f.rangeKm(1300), closeTo(360, 0.1));
      expect(f.rangeKm(1450), closeTo(210, 0.1));
      expect(f.rangeKm(9999), 0);
    });
  });
}
