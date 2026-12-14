import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Speed, trip and an odometer estimate from the phone's GPS — the bike
/// doesn't share its own readings over BLE.
class RideTracker {
  static const _prefsOdo = 'odometer_km';
  static const _prefsTrip = 'trip_km';
  static const _prefsMax = 'trip_max_kmh';
  static const _prefsMoving = 'trip_moving_s';

  final _ctl = StreamController<RideStats>.broadcast();
  Stream<RideStats> get stats => _ctl.stream;

  RideStats _s = const RideStats();
  RideStats get current => _s;

  StreamSubscription<Position>? _sub;
  Position? _last;
  Timer? _persist;
  bool get tracking => _sub != null;

  Future<void> init() async {
    final p = await SharedPreferences.getInstance();
    _s = RideStats(
      odometerKm: p.getDouble(_prefsOdo) ?? 0,
      tripKm: p.getDouble(_prefsTrip) ?? 0,
      maxKmh: p.getDouble(_prefsMax) ?? 0,
      movingSeconds: p.getInt(_prefsMoving) ?? 0,
    );
    _ctl.add(_s);
  }

  Future<bool> ensurePermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) return false;
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    return perm == LocationPermission.always || perm == LocationPermission.whileInUse;
  }

  /// Notes for the connection log.
  void Function(String)? onNote;

  Future<bool> start() async {
    if (tracking) return true;
    if (!await ensurePermission()) {
      onNote?.call('GPS not started: location is off or not allowed');
      return false;
    }
    _last = null;
    onNote?.call('GPS started');
    _sub = Geolocator.getPositionStream(
      locationSettings: AndroidSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 0,
        intervalDuration: const Duration(seconds: 1),
      ),
    ).listen(_onPosition, onError: (Object e) {
      onNote?.call('GPS error: $e');
      unawaited(stop());
    });
    _persist = Timer.periodic(const Duration(seconds: 15), (_) => _save());
    return true;
  }

  Future<void> stop() async {
    if (_sub != null) onNote?.call('GPS stopped');
    await _sub?.cancel();
    _sub = null;
    _persist?.cancel();
    _s = _s.copyWith(speedKmh: 0);
    _ctl.add(_s);
    await _save();
  }

  void _onPosition(Position p) {
    // GPS speed is m/s; below ~3 km/h it's mostly noise.
    var kmh = p.speed.isFinite ? p.speed * 3.6 : 0.0;
    if (kmh < 3) kmh = 0;

    var addKm = 0.0;
    var addMoving = 0;
    final last = _last;
    if (last != null && p.accuracy <= 25) {
      final meters = Geolocator.distanceBetween(
          last.latitude, last.longitude, p.latitude, p.longitude);
      final dt = p.timestamp.difference(last.timestamp).inMilliseconds / 1000;
      // Ignore jitter while parked and impossible jumps (> 250 km/h).
      if (kmh >= 3 && dt > 0 && meters / dt < 70) {
        addKm = meters / 1000;
        addMoving = dt.round();
      }
    }
    if (p.accuracy <= 25) _last = p;

    _s = _s.copyWith(
      speedKmh: kmh,
      odometerKm: _s.odometerKm + addKm,
      tripKm: _s.tripKm + addKm,
      maxKmh: kmh > _s.maxKmh ? kmh : _s.maxKmh,
      movingSeconds: _s.movingSeconds + addMoving,
      gpsAccuracyM: p.accuracy,
      lat: p.latitude,
      lng: p.longitude,
    );
    _ctl.add(_s);
  }

  Future<void> resetTrip() async {
    _s = _s.copyWith(tripKm: 0, maxKmh: 0, movingSeconds: 0);
    _ctl.add(_s);
    await _save();
  }

  /// Sync the estimate to the real odometer on the cluster.
  Future<void> setOdometer(double km) async {
    _s = _s.copyWith(odometerKm: km);
    _ctl.add(_s);
    await _save();
  }

  Future<Position?> currentPosition() async {
    if (!await ensurePermission()) return null;
    return Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
    );
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setDouble(_prefsOdo, _s.odometerKm);
    await p.setDouble(_prefsTrip, _s.tripKm);
    await p.setDouble(_prefsMax, _s.maxKmh);
    await p.setInt(_prefsMoving, _s.movingSeconds);
  }

  void dispose() {
    _sub?.cancel();
    _persist?.cancel();
    _ctl.close();
  }
}

class RideStats {
  final double speedKmh;
  final double odometerKm;
  final double tripKm;
  final double maxKmh;
  final int movingSeconds;
  final double? gpsAccuracyM;
  final double? lat;
  final double? lng;

  const RideStats({
    this.speedKmh = 0,
    this.odometerKm = 0,
    this.tripKm = 0,
    this.maxKmh = 0,
    this.movingSeconds = 0,
    this.gpsAccuracyM,
    this.lat,
    this.lng,
  });

  double get avgKmh => movingSeconds > 0 ? tripKm / (movingSeconds / 3600) : 0;

  RideStats copyWith({
    double? speedKmh,
    double? odometerKm,
    double? tripKm,
    double? maxKmh,
    int? movingSeconds,
    double? gpsAccuracyM,
    double? lat,
    double? lng,
  }) =>
      RideStats(
        speedKmh: speedKmh ?? this.speedKmh,
        odometerKm: odometerKm ?? this.odometerKm,
        tripKm: tripKm ?? this.tripKm,
        maxKmh: maxKmh ?? this.maxKmh,
        movingSeconds: movingSeconds ?? this.movingSeconds,
        gpsAccuracyM: gpsAccuracyM ?? this.gpsAccuracyM,
        lat: lat ?? this.lat,
        lng: lng ?? this.lng,
      );
}
