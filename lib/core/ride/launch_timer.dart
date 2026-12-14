import 'package:shared_preferences/shared_preferences.dart';

/// Times 0–60 and 0–100 km/h runs from GPS speed, automatically.
///
/// GPS updates once a second, so each crossing is interpolated between
/// fixes. Expect about ±0.3 s: good for comparing your own runs.
class LaunchTimer {
  static const _kBest60 = 'launch_best_60';
  static const _kBest100 = 'launch_best_100';

  double? last60;
  double? last100;
  double? best60;
  double? best100;

  // The current run.
  DateTime? _start;
  (DateTime, double)? _prev;
  double _peak = 0;
  bool _did60 = false;

  /// Called with each result, e.g. to log it or tell the rider.
  void Function(int target, double seconds, bool isBest)? onResult;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    best60 = p.getDouble(_kBest60);
    best100 = p.getDouble(_kBest100);
  }

  Future<void> _saveBest() async {
    final p = await SharedPreferences.getInstance();
    if (best60 != null) await p.setDouble(_kBest60, best60!);
    if (best100 != null) await p.setDouble(_kBest100, best100!);
  }

  Future<void> resetBest() async {
    best60 = best100 = last60 = last100 = null;
    final p = await SharedPreferences.getInstance();
    await p.remove(_kBest60);
    await p.remove(_kBest100);
  }

  void feed(double kmh, DateTime t) {
    final prev = _prev;
    _prev = (t, kmh);
    if (kmh <= 2) {
      // Standing: arm a run starting from here.
      _start = t;
      _peak = 0;
      _did60 = false;
      return;
    }
    if (_start != null && prev != null && prev.$2 <= 2) {
      // First moving fix: the launch began part-way through the last second.
      final f = ((1 - prev.$2) / (kmh - prev.$2)).clamp(0.0, 1.0);
      _start = prev.$1.add(Duration(
          milliseconds: (f * t.difference(prev.$1).inMilliseconds).round()));
    }
    final start = _start;
    if (start == null || prev == null) return;
    // Lifting off or taking too long ends the attempt.
    if (kmh < _peak - 5 || t.difference(start).inSeconds > 30) {
      _start = null;
      return;
    }
    if (kmh > _peak) _peak = kmh;
    if (!_did60 && kmh >= 60 && prev.$2 < 60) {
      _did60 = true;
      _result(60, _cross(prev, (t, kmh), 60, start));
    }
    if (kmh >= 100 && prev.$2 < 100) {
      _result(100, _cross(prev, (t, kmh), 100, start));
      _start = null;
    }
  }

  static double _cross((DateTime, double) a, (DateTime, double) b, double target, DateTime start) {
    final f = (target - a.$2) / (b.$2 - a.$2);
    final ms = a.$1.millisecondsSinceEpoch +
        f * (b.$1.millisecondsSinceEpoch - a.$1.millisecondsSinceEpoch);
    return (ms - start.millisecondsSinceEpoch) / 1000;
  }

  void _result(int target, double s) {
    if (s <= 0.5) return; // nonsense from a GPS glitch
    var isBest = false;
    if (target == 60) {
      last60 = s;
      if (best60 == null || s < best60!) {
        best60 = s;
        isBest = true;
      }
    } else {
      last100 = s;
      if (best100 == null || s < best100!) {
        best100 = s;
        isBest = true;
      }
    }
    if (isBest) _saveBest();
    onResult?.call(target, s, isBest);
  }
}
