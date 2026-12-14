import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// One recorded ride.
class RideRecord {
  final String id;
  final DateTime start;
  DateTime end;
  double distanceKm;
  int movingSeconds;
  double maxKmh;
  double maxLeanLeft;
  double maxLeanRight;
  double? best0to60;
  double? best0to100;

  /// Starred by the rider: stays on the phone past the 7 days.
  bool flagged;

  /// Route, one point about every 25 m: [lat, lng].
  final List<List<double>> points;

  RideRecord({
    required this.id,
    required this.start,
    required this.end,
    this.distanceKm = 0,
    this.movingSeconds = 0,
    this.maxKmh = 0,
    this.maxLeanLeft = 0,
    this.maxLeanRight = 0,
    this.best0to60,
    this.best0to100,
    this.flagged = false,
    List<List<double>>? points,
  }) : points = points ?? [];

  double get avgKmh => movingSeconds > 0 ? distanceKm / (movingSeconds / 3600) : 0;
  Duration get duration => end.difference(start);

  Map<String, dynamic> toJson() => {
        'id': id,
        'start': start.toIso8601String(),
        'end': end.toIso8601String(),
        'km': distanceKm,
        'moving': movingSeconds,
        'max': maxKmh,
        'leanL': maxLeanLeft,
        'leanR': maxLeanRight,
        'b60': best0to60,
        'b100': best0to100,
        'flag': flagged,
        'pts': [for (final p in points) [_r(p[0]), _r(p[1])]],
      };

  static double _r(double v) => (v * 1e5).roundToDouble() / 1e5;

  static RideRecord fromJson(Map<String, dynamic> j) => RideRecord(
        id: j['id'] as String,
        start: DateTime.parse(j['start'] as String),
        end: DateTime.parse(j['end'] as String),
        distanceKm: (j['km'] as num).toDouble(),
        movingSeconds: j['moving'] as int,
        maxKmh: (j['max'] as num).toDouble(),
        maxLeanLeft: (j['leanL'] as num?)?.toDouble() ?? 0,
        maxLeanRight: (j['leanR'] as num?)?.toDouble() ?? 0,
        best0to60: (j['b60'] as num?)?.toDouble(),
        best0to100: (j['b100'] as num?)?.toDouble(),
        flagged: j['flag'] as bool? ?? false,
        points: [
          for (final p in (j['pts'] as List? ?? const []))
            [(p[0] as num).toDouble(), (p[1] as num).toDouble()]
        ],
      );

  /// Google Maps directions link that roughly follows the route
  /// (Maps takes up to 9 stops in between).
  String mapsUrl() {
    if (points.length < 2) return '';
    String f(List<double> p) => '${p[0]},${p[1]}';
    final mid = <String>[];
    const n = 8;
    for (var i = 1; i <= n; i++) {
      final k = (i * (points.length - 1) / (n + 1)).round();
      if (k > 0 && k < points.length - 1) mid.add(f(points[k]));
    }
    return 'https://www.google.com/maps/dir/?api=1'
        '&origin=${f(points.first)}&destination=${f(points.last)}'
        '${mid.isEmpty ? '' : '&waypoints=${Uri.encodeComponent(mid.join('|'))}'}'
        '&travelmode=driving';
  }
}

/// Splits riding into separate rides and keeps them on disk, one JSON file
/// per ride in `<app files>/rides/`.
///
/// A ride starts when the bike moves off (≥ 10 km/h) and ends after
/// [idleEnd] stopped, or when GPS stops. Rides under 0.5 km are dropped.
class RideHistory {
  static const idleEnd = Duration(minutes: 5);
  static const minKm = 0.5;
  static const keep = 200;

  /// Unstarred rides older than this leave the phone once backed up.
  static const keepDays = 7;

  Directory? _dir;
  final List<RideRecord> rides = []; // newest first
  RideRecord? current;

  double? _lastTrip;
  int? _lastMoving;
  DateTime? _stoppedSince;
  DateTime _savedAt = DateTime(2000);

  Future<void> open(String? filesDir) async {
    if (filesDir == null) return;
    try {
      final d = Directory('$filesDir/rides');
      await d.create(recursive: true);
      _dir = d;
      final list = <RideRecord>[];
      await for (final f in d.list()) {
        if (f is! File || !f.path.endsWith('.json')) continue;
        try {
          final r = RideRecord.fromJson(jsonDecode(await f.readAsString()) as Map<String, dynamic>);
          // A short ride cut off by the app closing: not worth keeping.
          if (r.distanceKm < minKm) {
            await f.delete();
          } else {
            list.add(r);
          }
        } catch (_) {}
      }
      list.sort((a, b) => b.start.compareTo(a.start));
      rides
        ..clear()
        ..addAll(list);
    } catch (_) {
      _dir = null;
    }
  }

  /// Feed every GPS update. Returns true when a ride starts or ends.
  bool feed({
    required DateTime now,
    required double speedKmh,
    required double tripKm,
    required int movingSeconds,
    double? lat,
    double? lng,
    double leanLeft = 0,
    double leanRight = 0,
  }) {
    final dKm = _lastTrip == null ? 0.0 : max(0.0, tripKm - _lastTrip!);
    final dMove = _lastMoving == null ? 0 : max(0, movingSeconds - _lastMoving!);
    _lastTrip = tripKm;
    _lastMoving = movingSeconds;

    var changed = false;
    var r = current;
    if (r == null) {
      if (speedKmh < 10) return false;
      r = current = RideRecord(id: _id(now), start: now, end: now);
      changed = true;
    }
    r.end = now;
    r.distanceKm += dKm;
    r.movingSeconds += dMove;
    if (speedKmh > r.maxKmh) r.maxKmh = speedKmh;
    r.maxLeanLeft = max(r.maxLeanLeft, leanLeft);
    r.maxLeanRight = max(r.maxLeanRight, leanRight);
    if (lat != null && lng != null) {
      final last = r.points.isEmpty ? null : r.points.last;
      if (last == null || _meters(last[0], last[1], lat, lng) >= 25) r.points.add([lat, lng]);
    }

    if (speedKmh < 3) {
      _stoppedSince ??= now;
      if (now.difference(_stoppedSince!) >= idleEnd) {
        // End the ride at the moment it stopped.
        r.end = _stoppedSince!;
        finish();
        return true;
      }
    } else {
      _stoppedSince = null;
    }
    if (now.difference(_savedAt) > const Duration(minutes: 1)) {
      _savedAt = now;
      _write(r);
    }
    return changed;
  }

  void noteLaunch(int target, double seconds) {
    final r = current;
    if (r == null) return;
    if (target == 60 && (r.best0to60 == null || seconds < r.best0to60!)) r.best0to60 = seconds;
    if (target == 100 && (r.best0to100 == null || seconds < r.best0to100!)) r.best0to100 = seconds;
  }

  /// Ends the current ride (GPS stopped, or parked long enough).
  void finish() {
    final r = current;
    current = null;
    _stoppedSince = null;
    _lastTrip = null;
    _lastMoving = null;
    if (r == null) return;
    if (r.distanceKm < minKm) {
      _delete(r.id);
      return;
    }
    rides.insert(0, r);
    _write(r);
    while (rides.length > keep) {
      _delete(rides.removeLast().id);
    }
  }

  void toggleFlag(RideRecord r) {
    r.flagged = !r.flagged;
    _write(r);
  }

  /// A ride brought back from Drive.
  void addRestored(RideRecord r) {
    if (rides.any((x) => x.id == r.id)) return;
    rides
      ..add(r)
      ..sort((a, b) => b.start.compareTo(a.start));
    _write(r);
  }

  /// Removes unstarred rides older than [keepDays] from the phone, but only
  /// those [isBackedUp] confirms are safely in Drive. Returns how many.
  int prune(bool Function(String id) isBackedUp, {DateTime? now}) {
    final cutoff = (now ?? DateTime.now()).subtract(const Duration(days: keepDays));
    final old = rides.where((r) => !r.flagged && r.end.isBefore(cutoff) && isBackedUp(r.id)).toList();
    for (final r in old) {
      rides.remove(r);
      _delete(r.id);
    }
    return old.length;
  }

  Future<void> remove(RideRecord r) async {
    rides.removeWhere((x) => x.id == r.id);
    _delete(r.id);
  }

  static String _id(DateTime t) =>
      '${t.year}${_pad2(t.month)}${_pad2(t.day)}-${_pad2(t.hour)}${_pad2(t.minute)}${_pad2(t.second)}';
  static String _pad2(int v) => v.toString().padLeft(2, '0');

  void _write(RideRecord r) {
    final d = _dir;
    if (d == null) return;
    try {
      File('${d.path}/${r.id}.json').writeAsStringSync(jsonEncode(r.toJson()), flush: true);
    } catch (_) {}
  }

  void _delete(String id) {
    final d = _dir;
    if (d == null) return;
    try {
      final f = File('${d.path}/$id.json');
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  static double _meters(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    final p1 = lat1 * pi / 180, p2 = lat2 * pi / 180;
    final dp = (lat2 - lat1) * pi / 180, dl = (lng2 - lng1) * pi / 180;
    final a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2);
    return 2 * r * atan2(sqrt(a), sqrt(1 - a));
  }
}
