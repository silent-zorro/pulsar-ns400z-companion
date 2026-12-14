import 'dart:async';
import 'dart:collection';
import 'dart:io' show ProcessInfo;
import 'dart:math' show max;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ble/bike_link.dart';
import 'ble/bike_protocol.dart';
import 'cloud/drive_api.dart';
import 'cloud/drive_sync.dart';
import 'fuel/fuel_log.dart';
import 'log_file.dart';
import 'models/maintenance_item.dart';
import 'nav/maps_nav.dart';
import 'phone/phone_bridge.dart';
import 'ride/launch_timer.dart';
import 'ride/lean_meter.dart';
import 'ride/ride_history.dart';
import 'ride/ride_tracker.dart';
import 'safety/crash_detector.dart';
import 'storage/maintenance_store.dart';

class AppSettings {
  bool autoConnect = true;
  bool callerId = true;
  bool music = true;
  bool alerts = true;
  bool gpsWhileConnected = true;
  bool onboarded = false;
  bool directions = true;
  // Show the bike's turn screen only as a turn gets close, so the bike's
  // own screens and keys work on the straights.
  bool navNearTurns = true;
  CrashSensitivity crashSensitivity = CrashSensitivity.normal;
  // Short messages on the bike's screen: low fuel, service due, new best.
  bool bikeReminders = true;
  int speedAlertKmh = 0; // 0 = off
  bool sosEnabled = false;
  List<String> sosContacts = [];
  String riderName = '';
  GeneralProtocol protocol = GeneralProtocol.legacy;
  double? homeLat;
  double? homeLng;

  static const _k = 'settings_v1_';

  bool get sosReady => sosEnabled && sosContacts.isNotEmpty;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    autoConnect = p.getBool('${_k}autoConnect') ?? true;
    callerId = p.getBool('${_k}callerId') ?? true;
    music = p.getBool('${_k}music') ?? true;
    alerts = p.getBool('${_k}alerts') ?? true;
    gpsWhileConnected = p.getBool('${_k}gps') ?? true;
    onboarded = p.getBool('${_k}onboarded') ?? false;
    directions = p.getBool('${_k}directions') ?? true;
    navNearTurns = p.getBool('${_k}navNearTurns') ?? true;
    bikeReminders = p.getBool('${_k}bikeReminders') ?? true;
    speedAlertKmh = p.getInt('${_k}speedAlertKmh') ?? 0;
    crashSensitivity = CrashSensitivity.values.firstWhere(
        (v) => v.name == p.getString('${_k}crashSensitivity'),
        orElse: () => CrashSensitivity.normal);
    sosEnabled = p.getBool('${_k}sos') ?? false;
    sosContacts = p.getStringList('${_k}sosContacts') ?? [];
    riderName = p.getString('${_k}riderName') ?? '';
    protocol = (p.getString('${_k}protocol') ?? 'legacy') == 'v2'
        ? GeneralProtocol.v2
        : GeneralProtocol.legacy;
    homeLat = p.getDouble('${_k}homeLat');
    homeLng = p.getDouble('${_k}homeLng');
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('${_k}autoConnect', autoConnect);
    await p.setBool('${_k}callerId', callerId);
    await p.setBool('${_k}music', music);
    await p.setBool('${_k}alerts', alerts);
    await p.setBool('${_k}gps', gpsWhileConnected);
    await p.setBool('${_k}onboarded', onboarded);
    await p.setBool('${_k}directions', directions);
    await p.setBool('${_k}navNearTurns', navNearTurns);
    await p.setBool('${_k}bikeReminders', bikeReminders);
    await p.setInt('${_k}speedAlertKmh', speedAlertKmh);
    await p.setString('${_k}crashSensitivity', crashSensitivity.name);
    await p.setBool('${_k}sos', sosEnabled);
    await p.setStringList('${_k}sosContacts', sosContacts);
    await p.setString('${_k}riderName', riderName);
    await p.setString('${_k}protocol', protocol.name);
    if (homeLat != null && homeLng != null) {
      await p.setDouble('${_k}homeLat', homeLat!);
      await p.setDouble('${_k}homeLng', homeLng!);
    }
  }
}

class ParkedSpot {
  final double lat;
  final double lng;
  final DateTime time;
  const ParkedSpot(this.lat, this.lng, this.time);

  static const _key = 'parked_spot_v1';

  static Future<ParkedSpot?> load() async {
    final p = await SharedPreferences.getInstance();
    final v = p.getStringList(_key);
    if (v == null || v.length != 3) return null;
    return ParkedSpot(double.parse(v[0]), double.parse(v[1]),
        DateTime.fromMillisecondsSinceEpoch(int.parse(v[2])));
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_key, ['$lat', '$lng', '${time.millisecondsSinceEpoch}']);
  }

  static Future<void> clear() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_key);
  }
}

/// Connects the phone and the cluster: phone events become cluster frames,
/// cluster button presses become phone actions.
class BikeAppState extends ChangeNotifier {
  final BikeLink link = BikeLink();
  final PhoneBridge phone = PhoneBridge();
  final RideTracker ride = RideTracker();
  final MaintenanceStore maintenanceStore = MaintenanceStore();
  final LaunchTimer launch = LaunchTimer();
  final RideHistory history = RideHistory();
  final FuelLog fuel = FuelLog();
  late final LeanMeter lean = LeanMeter(speedKmh: () => rideStats.speedKmh);
  late DriveSync drive = DriveSync(api: HttpDriveApi(_driveToken), history: history);
  bool driveBusy = false;
  String? _lastDriveToken;
  Timer? _driveTimer;
  DateTime _signInNoticeAt = DateTime(2000);

  /// Google wants the rider to approve access again (the app is in
  /// Google's "testing" mode, so this can happen about once a week).
  bool get driveNeedsSignIn => drive.enabled && (drive.lastError?.contains('Sign in') ?? false);
  final AppSettings settings = AppSettings();

  final GeneralStatus status = GeneralStatus();
  final FrameBuilder _frames = FrameBuilder();
  final ControlDecoder _decoder = ControlDecoder();

  LinkState linkState = LinkState.idle;
  RideStats rideStats = const RideStats();
  MediaInfo media = const MediaInfo();
  List<MaintenanceItem> maintenanceItems = [];
  ClusterEvent? lastClusterEvent;
  DateTime? lastControlAt;
  final List<({ClusterEvent event, DateTime at})> recentClusterEvents = [];
  bool loaded = false;
  List<MaintenanceItem>? _beforeLastService;
  final Queue<({String name, String number})> _missedCalls = Queue();
  final Queue<({AlertType type, String text})> _alerts = Queue();
  final List<String> log = [];
  final LogFile _logFile = LogFile();

  bool notificationAccess = false;
  bool batteryUnrestricted = true;

  // Google Maps directions mirrored to the cluster.
  NavStep? navStep;
  int _takeMeHomeAck = 0;
  // What the bike was last sent, to skip repeats.
  Uint8List? _sentNavFrame;
  DateTime _navSentAt = DateTime(2000);
  bool navShownOnBike = false;
  String? _shownStepKey; // keeps a turn on screen once it appeared
  String? _overrideStepKey;
  bool? _override; // rider's show/hide choice, until the next turn
  String? _loggedStepKey;
  List<int>? _lastControlRaw;

  // Where the bike was when the link last dropped at a standstill.
  ParkedSpot? parkedSpot;
  DateTime? _readySince;
  double _tripAtReady = 0;
  DateTime? _lastFixAt;

  // Crash SOS.
  late final CrashDetector crash = CrashDetector(
    currentSpeedKmh: () => rideStats.speedKmh,
    onCrash: _onCrash,
  )..onDismissed = ((why) => _note('crash check dismissed: $why'));
  static const sosCountdownSeconds = 30;
  int? sosSecondsLeft;
  bool sosIsTest = false;
  String? lastSosResult;
  Timer? _sosTimer;

  // After the bike switches off, GPS and crash detection keep running for a
  // few minutes (a drop mid-ride usually comes straight back), then pause
  // so the phone isn't kept awake all night.
  static const parkGrace = Duration(minutes: 3);
  Timer? _parkTimer;
  // Looking for an absent bike in the background costs battery, so the
  // app stops after this long; opening the app starts it again.
  static const giveUpAfter = Duration(minutes: 10);
  Timer? _giveUpTimer;
  bool _riderStopped = false; // tapped Disconnect / Stop trying
  DateTime? _navPreviewUntil;
  bool _gpsAuto = false; // GPS was started by the link, not by the rider
  Timer? _memTimer;

  // Bike-screen reminders.
  DateTime? _overLimitSince;
  DateTime _speedAlertAt = DateTime(2000);
  int _fuelAlertedFills = -1;
  String? _serviceAlertDay;

  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _generalTimer;
  int _tick = 0;
  MediaInfo? _sentMedia;
  bool _initialised = false;

  BikeAppState({bool autoInit = true}) {
    if (autoInit) unawaited(init());
  }

  Future<void> init() async {
    if (_initialised) return;
    _initialised = true;
    await settings.load();
    crash.sensitivity = settings.crashSensitivity;
    final filesDir = await phone.logDir();
    await _logFile.open(filesDir);
    await history.open(filesDir);
    drive = DriveSync(
      api: HttpDriveApi(_driveToken),
      history: history,
      logsDir: filesDir == null ? null : '$filesDir/logs',
    );
    await drive.load();
    await launch.load();
    await fuel.load();
    launch.onResult = _onLaunch;
    log.addAll(await _logFile.tail(250));
    _note('──── app started ────');
    await link.init();
    await ride.init();
    ride.onNote = _note;
    rideStats = ride.current;
    maintenanceItems = await maintenanceStore.load();
    parkedSpot = await ParkedSpot.load();

    final info = await phone.deviceInfo();
    link.androidSdk = info.sdk;
    status.phoneModel = info.model;

    _subs.add(link.states.listen(_onLinkState));
    _subs.add(link.log.listen((l) => _addLog(l.toString())));
    _subs.add(link.controlFrames.listen(_onControlFrame));
    _subs.add(ride.stats.listen((s) {
      if (s.lat != null && (s.lat != rideStats.lat || s.lng != rideStats.lng)) {
        _lastFixAt = DateTime.now();
      }
      rideStats = s;
      _onRideUpdate(s);
      notifyListeners();
    }));
    _subs.add(phone.events.listen(_onPhoneEvent, onError: (_) {}));

    await refreshPermissionsState();
    loaded = true;
    notifyListeners();
    if (settings.autoConnect && link.savedRemoteId != null) {
      unawaited(link.connectSaved());
    }
    if (drive.enabled) {
      _pruneRides();
      final last = drive.lastSync;
      if (last == null || DateTime.now().difference(last).inHours >= 6) {
        unawaited(Future<void>.delayed(const Duration(seconds: 20), () => backupNow()));
      }
    }
    _driveTimer = Timer.periodic(const Duration(hours: 6), (_) {
      if (drive.enabled) unawaited(backupNow());
    });
  }

  // ---- Google Drive backup ----

  Future<String> _driveToken() async {
    final t = await phone.driveToken();
    if (t == null) throw StateError('Sign in to Google Drive again (More → Google Drive)');
    _lastDriveToken = t.token;
    return t.token;
  }

  /// Signs in (Google's own screen) and runs the first backup.
  Future<String> connectDrive() async {
    try {
      final t = await phone.driveToken(interactive: true);
      if (t == null) return 'Sign-in cancelled';
      await drive.connected(t.email);
      _note('Google Drive connected${t.email == null ? '' : ' (${t.email})'}');
      notifyListeners();
      return await backupNow();
    } on DriveSetupError catch (e) {
      drive.lastError = e.message;
      notifyListeners();
      return e.message;
    }
  }

  Future<void> disconnectDrive() async {
    await drive.disconnect();
    _note('Google Drive disconnected; rides now stay on the phone');
    notifyListeners();
  }

  /// Uploads new rides, logs and settings, then tidies old rides off the phone.
  Future<String> backupNow() async {
    if (!drive.enabled || driveBusy) return driveBusy ? 'Already backing up' : 'Drive not connected';
    driveBusy = true;
    notifyListeners();
    try {
      String summary;
      try {
        summary = await drive.sync();
      } on DriveAuthError {
        // Expired token: drop it and try once more with a fresh one.
        final old = _lastDriveToken;
        if (old != null) await phone.driveClearToken(old);
        summary = await drive.sync();
      }
      _note('Drive: $summary');
      _pruneRides();
      return 'Backed up to Google Drive';
    } catch (e) {
      final signIn = e is StateError;
      drive.lastError = signIn ? 'Sign in to Google again to keep backing up' : '$e';
      _note('Drive backup failed: $e');
      if (signIn && DateTime.now().difference(_signInNoticeAt).inHours >= 24) {
        _signInNoticeAt = DateTime.now();
        unawaited(phone.showNotice(
            'Google Drive backup paused', 'Open the app → More → Sign in again'));
      }
      return signIn ? 'Sign in to Google again (More → Google Drive)' : 'Backup failed: $e';
    } finally {
      driveBusy = false;
      notifyListeners();
    }
  }

  void _pruneRides() {
    final n = history.prune(drive.isUploaded);
    if (n > 0) _note('$n ride${n == 1 ? '' : 's'} older than ${RideHistory.keepDays} days now only in Drive');
  }

  /// Settings, fuel, service history and recent rides back from Drive.
  Future<String> restoreFromDrive() async {
    if (!drive.enabled) return 'Connect Google Drive first';
    driveBusy = true;
    notifyListeners();
    try {
      final n = await drive.restore();
      await _reloadSaved();
      _note('restored from Drive: settings and $n rides');
      return 'Restored settings and $n ride${n == 1 ? '' : 's'}';
    } catch (e) {
      return 'Restore failed: $e';
    } finally {
      driveBusy = false;
      notifyListeners();
    }
  }

  /// Re-reads everything kept in settings storage after a restore.
  Future<void> _reloadSaved() async {
    await settings.load();
    crash.sensitivity = settings.crashSensitivity;
    await ride.init();
    rideStats = ride.current;
    maintenanceItems = await maintenanceStore.load();
    parkedSpot = await ParkedSpot.load();
    await fuel.load();
    await launch.load();
  }

  void toggleRideFlag(RideRecord r) {
    history.toggleFlag(r);
    notifyListeners();
    if (drive.enabled) unawaited(backupNow()); // keep the star in Drive too
  }

  void _addLog(String line) {
    _logFile.add(line);
    log.add(line);
    if (log.length > 300) log.removeRange(0, log.length - 300);
    notifyListeners();
  }

  void _note(String s) => _addLog('${DateTime.now().toIso8601String().substring(11, 23)}  $s');

  // ---- ride features: lean, launch times, history, reminders ----

  void _onRideUpdate(RideStats s) {
    final now = DateTime.now();
    if (ride.tracking) {
      if (!lean.running) lean.start();
      launch.feed(s.speedKmh, now);
      final hadRide = history.current != null;
      history.feed(
        now: now,
        speedKmh: s.speedKmh,
        tripKm: s.tripKm,
        movingSeconds: s.movingSeconds,
        lat: s.lat,
        lng: s.lng,
        leanLeft: lean.maxLeft,
        leanRight: lean.maxRight,
      );
      if (!hadRide && history.current != null) {
        lean.resetMax();
        _note('ride started');
      } else if (hadRide && history.current == null) {
        _noteRideSaved();
      }
      _speedReminder(s.speedKmh, now);
      _fuelReminder();
    } else {
      if (lean.running) lean.stop();
      if (history.current != null) {
        history.finish();
        _noteRideSaved();
      }
    }
  }

  void _noteRideSaved() {
    final r = history.rides.isEmpty ? null : history.rides.first;
    if (r != null && DateTime.now().difference(r.end).inMinutes < 10) {
      _note('ride saved: ${r.distanceKm.toStringAsFixed(1)} km, max ${r.maxKmh.toStringAsFixed(0)} km/h');
      if (drive.enabled) unawaited(Future<void>.delayed(const Duration(seconds: 30), () => backupNow()));
    }
  }

  void _onLaunch(int target, double seconds, bool isBest) {
    history.noteLaunch(target, seconds);
    final t = seconds.toStringAsFixed(1);
    _note('0–$target km/h in $t s${isBest ? ' (new best)' : ''}');
    if (isBest && settings.bikeReminders) _bikeMessage('NEW BEST 0 TO $target IN $t S');
    notifyListeners();
  }

  /// A short message on the bike's screen, through its alert slot.
  void _bikeMessage(String text) {
    if (!link.isReady) return;
    link.write(BikeProtocol.alerts, FrameBuilder.alert(AlertType.sms, text), label: 'bike message "$text"');
    status.smsCount++;
    _pushGeneral();
  }

  void _speedReminder(double kmh, DateTime now) {
    final limit = settings.speedAlertKmh;
    if (limit <= 0 || kmh <= limit) {
      _overLimitSince = null;
      return;
    }
    _overLimitSince ??= now;
    if (now.difference(_overLimitSince!).inSeconds >= 3 &&
        now.difference(_speedAlertAt).inMinutes >= 2) {
      _speedAlertAt = now;
      _bikeMessage('SPEED ${kmh.round()} KMH');
    }
  }

  double? get fuelRangeKm => fuel.rangeKm(rideStats.odometerKm);

  void _fuelReminder() {
    if (!settings.bikeReminders || _fuelAlertedFills == fuel.fills.length) return;
    final r = fuelRangeKm;
    if (r == null || r > 50) return;
    _fuelAlertedFills = fuel.fills.length; // once per tank
    _bikeMessage('FUEL LOW ABOUT ${r.round()} KM LEFT');
  }

  Future<void> _serviceReminder() async {
    if (!settings.bikeReminders || !link.isReady || odometerLooksWrong) return;
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final prefs = await SharedPreferences.getInstance();
    _serviceAlertDay ??= prefs.getString('service_alert_day');
    if (_serviceAlertDay == today) return;
    final odo = rideStats.odometerKm;
    final due = maintenanceItems.where((i) => i.isOverdue(odo)).toList();
    if (due.isEmpty) return;
    _serviceAlertDay = today;
    await prefs.setString('service_alert_day', today);
    _bikeMessage('SERVICE DUE ${due.first.name.toUpperCase()}');
  }

  Future<void> addFill({required double litres, double? cost, bool full = true}) async {
    await fuel.add(FillUp(
      date: DateTime.now(),
      odometerKm: rideStats.odometerKm,
      litres: litres,
      cost: cost,
      full: full,
    ));
    _note('fuel: ${litres.toStringAsFixed(1)} L at ${rideStats.odometerKm.toStringAsFixed(0)} km');
    notifyListeners();
  }

  Future<void> removeFill(FillUp f) async {
    await fuel.remove(f);
    notifyListeners();
  }

  Future<void> setTank(double litres) async {
    await fuel.setTank(litres);
    notifyListeners();
  }

  Future<void> deleteRide(RideRecord r) async {
    await history.remove(r);
    notifyListeners();
  }

  /// Memory in the log helps explain if Android kills the app mid-ride.
  void _logMemory() {
    try {
      _note('memory ${ProcessInfo.currentRss ~/ (1024 * 1024)} MB');
    } catch (_) {}
  }

  Future<void> _startAutoGps() async {
    if (ride.tracking) return;
    if (await ride.start()) _gpsAuto = true;
  }

  /// Start/Stop GPS button. GPS started by hand is never auto-paused.
  Future<bool> toggleGps() async {
    _gpsAuto = false;
    if (ride.tracking) {
      await ride.stop();
      notifyListeners();
      return true;
    }
    final ok = await ride.start();
    notifyListeners();
    return ok;
  }

  void _onParked() {
    _parkTimer = null;
    if (linkState == LinkState.ready || sosSecondsLeft != null) return;
    if (rideStats.speedKmh > 10) {
      // Still moving: the link dropped mid-ride. Check again later.
      _parkTimer = Timer(parkGrace, _onParked);
      return;
    }
    crash.stop();
    if (_gpsAuto && ride.tracking) unawaited(ride.stop());
    _gpsAuto = false;
    _memTimer?.cancel();
    _memTimer = null;
    _note('bike off for ${parkGrace.inMinutes} min — GPS, crash detection and wake lock paused');
    unawaited(phone.updateService('Waiting for the bike…', awake: false));
    notifyListeners();
  }

  /// A service entry newer than the odometer means the odometer is wrong
  /// (it restarted from 0 when the app was rebuilt in October 2026).
  bool get odometerLooksWrong =>
      maintenanceItems.any((i) => i.lastServiceOdometerKm > rideStats.odometerKm + 1);

  Future<void> refreshPermissionsState() async {
    notificationAccess = await phone.hasNotificationAccess();
    batteryUnrestricted = await phone.isIgnoringBatteryOptimizations();
    notifyListeners();
  }

  // ---- link lifecycle ----

  void _onLinkState(LinkState s) {
    final was = linkState;
    linkState = s;
    if (s == LinkState.waiting) {
      _giveUpTimer ??= Timer(giveUpAfter, _giveUp);
    } else if (s == LinkState.ready || s == LinkState.idle || s == LinkState.bluetoothOff) {
      _giveUpTimer?.cancel();
      _giveUpTimer = null;
    }
    if (s == LinkState.ready) {
      _decoder.reset();
      status.resetCounters();
      _missedCalls.clear();
      _alerts.clear();
      _sentMedia = null;
      _generalTimer?.cancel();
      _generalTimer = Timer.periodic(BikeProtocol.generalInterval, (_) => _onGeneralTick());
      unawaited(_refreshPhoneStatus());
      _pushGeneral();
      if (settings.music) {
        unawaited(phone.refreshMedia());
        _pushMedia(force: true);
      }
      _parkTimer?.cancel();
      _parkTimer = null;
      unawaited(phone.startService('Connected to ${link.savedName ?? 'your NS400Z'}', awake: true));
      // Crash detection needs GPS speed, so SOS keeps GPS on too.
      if (settings.gpsWhileConnected || settings.sosReady) unawaited(_startAutoGps());
      _logMemory();
      unawaited(Future<void>.delayed(const Duration(seconds: 8), _serviceReminder));
      _memTimer ??= Timer.periodic(const Duration(minutes: 5), (_) => _logMemory());
      if (settings.sosReady) crash.start();
      _readySince = DateTime.now();
      _tripAtReady = rideStats.tripKm;
      _sentNavFrame = null;
      navShownOnBike = false;
      _lastControlRaw = null;
      if (settings.directions) unawaited(phone.resendNav());
    } else {
      if (was == LinkState.ready) {
        _generalTimer?.cancel();
        _generalTimer = null;
        // Crash detection deliberately keeps running: a fall can take the
        // Bluetooth link down with it.
        unawaited(_maybeSaveParking());
        _parkTimer?.cancel();
        _parkTimer = Timer(parkGrace, _onParked);
      }
      if (s == LinkState.waiting) {
        unawaited(phone.updateService(
            _parkTimer != null ? 'Bike disconnected — reconnecting…' : 'Waiting for the bike…'));
      } else if (s == LinkState.idle || s == LinkState.bluetoothOff) {
        if (sosSecondsLeft == null) {
          _parkTimer?.cancel();
          _parkTimer = null;
          _memTimer?.cancel();
          _memTimer = null;
          crash.stop();
          unawaited(phone.stopService());
          if (ride.tracking && _gpsAuto) unawaited(ride.stop());
          _gpsAuto = false;
        }
      }
    }
    notifyListeners();
  }

  Future<void> connect() {
    _riderStopped = false;
    return link.connectSaved();
  }

  Future<void> disconnect() async {
    _riderStopped = true;
    await link.disconnect();
    await phone.stopService();
  }

  void _giveUp() {
    _giveUpTimer = null;
    if (linkState != LinkState.waiting || sosSecondsLeft != null) return;
    _note('no bike for ${giveUpAfter.inMinutes} min — stopped looking to save battery; '
        'opening the app looks again');
    unawaited(link.disconnect());
  }

  /// The app came to the screen: look for the bike again if we'd given up.
  void onAppResumed() {
    if (!loaded) return;
    // GPS may have been refused while in the background; retry on screen.
    if (linkState == LinkState.ready &&
        (settings.gpsWhileConnected || settings.sosReady) &&
        !ride.tracking) {
      unawaited(_startAutoGps());
    }
    if (_riderStopped || !settings.autoConnect || link.savedRemoteId == null) return;
    if (linkState == LinkState.idle) unawaited(link.connectSaved());
  }

  Future<void> forgetBike() async {
    await link.forgetBike();
    await phone.stopService();
    notifyListeners();
  }

  // ---- phone → cluster ----

  void _onGeneralTick() {
    _tick++;
    if (status.callState == CallState.active || status.callState == CallState.outgoing) {
      status.callProgressSeconds++;
    }
    if (_tick % 5 == 0) unawaited(_refreshPhoneStatus());
    if (settings.music && media.state == 'playing' && _tick % 5 == 0) {
      // Keep the cluster's progress bar roughly in step.
      media = MediaInfo(
        title: media.title,
        artist: media.artist,
        album: media.album,
        positionSec: media.positionSec + 5,
        durationSec: media.durationSec,
        state: media.state,
        app: media.app,
      );
      _pushMedia(force: true);
    }
    _pushGeneral();
    _pushNav();
  }

  Future<void> _refreshPhoneStatus() async {
    final s = await phone.status();
    if (s == null) return;
    status.batteryBars = batteryBarsFor(s.batteryPercent);
    status.signalBars = s.signalLevel;
    status.headsetConnected = s.headset;
    status.dndEnabled = s.dnd;
    status.volume = s.volume;
  }

  void _pushGeneral() {
    if (!link.isReady) return;
    link.write(BikeProtocol.general, _frames.general(status, settings.protocol), coalesce: true);
  }

  void _pushMedia({bool force = false}) {
    if (!link.isReady || !settings.music) return;
    final sent = _sentMedia;
    if (!force && sent != null && sent.sameTrackAs(media)) return;
    _sentMedia = media;
    link.write(
      BikeProtocol.media,
      FrameBuilder.media(
        title: media.title,
        album: media.album,
        artist: media.artist,
        positionSec: media.positionSec,
        durationSec: media.durationSec,
        status: switch (media.state) {
          'playing' => PlayStatus.playing,
          'paused' => PlayStatus.paused,
          _ => PlayStatus.none,
        },
      ),
      coalesce: true,
      label: force ? null : 'media "${media.title}"',
    );
  }

  void _onPhoneEvent(Map<String, dynamic> e) {
    switch (e['type']) {
      case 'call':
        final state = switch (e['state']) {
          'incoming' => CallState.incoming,
          'outgoing' => CallState.outgoing,
          'active' => CallState.active,
          _ => CallState.none,
        };
        final name = (e['name'] as String?) ?? '';
        final number = (e['number'] as String?) ?? '';
        if (state != status.callState) status.callProgressSeconds = 0;
        status.callState = state;
        if (settings.callerId) {
          // Keep a known name if a later duplicate broadcast lacks it.
          final shown = name.isNotEmpty ? name : number;
          if (shown.isNotEmpty || state == CallState.none) status.callerName = shown;
        } else {
          status.callerName = '';
        }
        _note('call ${state.name}${status.callerName.isNotEmpty ? ' — ${status.callerName}' : ''}');
        _pushGeneral();
      case 'missedCall':
        if (!settings.callerId || !link.isReady) break;
        final name = (e['name'] as String?) ?? '';
        final number = (e['number'] as String?) ?? '';
        status.missedCallCount++;
        _missedCalls.add((name: name.isNotEmpty ? name : number, number: number));
        link.write(BikeProtocol.missedCall,
            FrameBuilder.missedCall(name.isNotEmpty ? name : number, number),
            label: 'missed call');
        _pushGeneral();
      case 'alert':
        if (!settings.alerts || !link.isReady) break;
        final type = e['kind'] == 'whatsapp' ? AlertType.whatsapp : AlertType.sms;
        final from = (e['from'] as String?) ?? '';
        status.smsCount++;
        _alerts.add((type: type, text: from));
        link.write(BikeProtocol.alerts, FrameBuilder.alert(type, from), label: '${type.name} alert');
        _pushGeneral();
      case 'media':
        media = MediaInfo.fromEvent(e);
        _pushMedia();
      case 'nav':
        _onNav(e);
      case 'sosCancel':
        cancelSos(reason: 'I\'m OK tapped');
      case 'navToggle':
        if (!settings.directions) {
          unawaited(turnOnDirections());
        } else {
          toggleNavOnBike();
        }
    }
    notifyListeners();
  }

  void _onNav(Map<String, dynamic> e) {
    if (e['active'] != true) {
      if (navStep != null) _note('Maps navigation ended');
      navStep = null;
      _override = null;
      _shownStepKey = null;
      _pushNav(force: true);
      _syncServiceAction();
      return;
    }
    final step = MapsNavParser.parse(
      title: (e['title'] as String?) ?? '',
      text: (e['text'] as String?) ?? '',
      sub: (e['sub'] as String?) ?? '',
      progress: (e['progress'] as int?) ?? 0,
      progressMax: (e['progressMax'] as int?) ?? 0,
    );
    if (step == null) return;
    if (navStep == null) {
      _note('Maps navigation started${settings.directions ? '' : ' (turns on bike are OFF in the Bike tab)'}');
      // Show the turn screen briefly so the rider sees it working, even if
      // the first turn is far away.
      _navPreviewUntil = DateTime.now().add(const Duration(seconds: 8));
    }
    navStep = step;
    final key = _stepKey(step);
    if (key != _loggedStepKey) {
      _loggedStepKey = key;
      _note('next turn: "${step.instruction}" → bike shows "${step.clusterText}"');
    }
    _pushNav();
    _syncServiceAction();
  }

  static String _stepKey(NavStep s) => '${s.arrow}|${s.street}|${s.roundaboutExit}';

  /// Whether the bike should show its turn screen right now.
  bool get _wantNavOnBike {
    final s = navStep;
    if (s == null || !settings.directions) return false;
    final key = _stepKey(s);
    if (_overrideStepKey != key) _override = null; // a new turn: back to automatic
    if (_override != null) return _override!;
    if (!settings.navNearTurns) return true;
    final preview = _navPreviewUntil;
    if (preview != null && DateTime.now().isBefore(preview)) return true;
    if (_shownStepKey == key) return true;
    // Far enough ahead to read it at speed: 25 s of riding, at least 400 m.
    final near = max(400.0, rideStats.speedKmh / 3.6 * 25);
    final show = s.stepMeters <= near ||
        (s.arrow == TurnArrow.destination && s.remainingMeters <= 500);
    if (show) _shownStepKey = key;
    return show;
  }

  void _pushNav({bool force = false}) {
    if (!link.isReady || !link.has(BikeProtocol.tbtInfo)) return;
    final show = _wantNavOnBike;
    final frame = show
        ? TbtFrame.fromStep(navStep!, takeMeHomeAck: _takeMeHomeAck)
        : TbtFrame.inactive(takeMeHomeAck: _takeMeHomeAck);
    final now = DateTime.now();
    final sent = _sentNavFrame;
    final same = sent != null && listEquals(sent, frame);
    final flip = show != navShownOnBike || sent == null;
    if (!force && !flip) {
      final since = now.difference(_navSentAt);
      if (!show && same) return; // hidden: one "off" frame is enough
      if (show && same && since < const Duration(seconds: 3)) return; // keep-alive
      if (show && !same && since < const Duration(milliseconds: 900)) return; // next tick
    }
    if (flip && sent != null) {
      _note(show ? 'turn screen shown on bike' : 'turn screen hidden on bike');
    }
    navShownOnBike = show;
    _sentNavFrame = frame;
    _navSentAt = now;
    link.write(BikeProtocol.tbtInfo, frame, coalesce: true);
    if (flip) {
      _syncServiceAction();
      notifyListeners();
    }
  }

  /// Turns Google Maps turns on for the bike and shows the current one.
  Future<void> turnOnDirections() async {
    await updateSettings((s) => s.directions = true);
    _navPreviewUntil = DateTime.now().add(const Duration(seconds: 8));
    _note('turns on bike switched on');
    _pushNav(force: true);
    _syncServiceAction();
  }

  /// Show/hide button (app and notification). Lasts until the next turn,
  /// so a hidden screen still comes back for the turn after.
  void toggleNavOnBike() {
    final s = navStep;
    if (s == null) return;
    _override = !navShownOnBike;
    _overrideStepKey = _stepKey(s);
    if (_override == false) _shownStepKey = null;
    _note(_override! ? 'rider asked to show the turn screen' : 'rider asked to hide the turn screen');
    _pushNav(force: true);
    _syncServiceAction();
    notifyListeners();
  }

  void _syncServiceAction() {
    final label = navStep == null || !link.isReady
        ? null
        : !settings.directions
            ? 'Turn on bike turns'
            : navShownOnBike
                ? 'Hide turns on bike'
                : 'Show turns on bike';
    unawaited(phone.setServiceAction(label));
  }

  // ---- cluster → phone ----

  void _onControlFrame(ControlFrame f) {
    lastControlAt = DateTime.now();
    // Raw changes go to the log so unknown handlebar keys can be found.
    final prev = _lastControlRaw;
    if (prev == null || !listEquals(prev, f.raw)) {
      _lastControlRaw = f.raw;
      _note('control ${f.raw.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ')}');
    }
    final events = _decoder.feed(f);
    // Any handlebar button cancels a running SOS countdown — the rider is
    // clearly able to respond.
    if (events.isNotEmpty && sosSecondsLeft != null) {
      cancelSos(reason: 'handlebar button pressed');
      return;
    }
    for (final ev in events) {
      lastClusterEvent = ev;
      recentClusterEvents.insert(0, (event: ev, at: DateTime.now()));
      if (recentClusterEvents.length > 6) recentClusterEvents.removeLast();
      _note('cluster: $ev');
      unawaited(_handle(ev));
    }
  }

  Future<void> _handle(ClusterEvent ev) async {
    switch (ev.action) {
      case ClusterAction.setVolume:
        status.volume = ev.value.clamp(0, 10);
        await phone.setVolume(status.volume);
      case ClusterAction.acceptCall:
        status.callAcceptAck = ev.value;
        await phone.acceptCall();
      case ClusterAction.rejectCall:
        status.callRejectAck = ev.value;
        await phone.endCall();
      case ClusterAction.rejectCallWithSms:
        status.callRejectSmsAck = ev.value;
        await phone.endCall();
      case ClusterAction.takeMeHome:
        // The cluster expects this acknowledged in the TBT frame.
        _takeMeHomeAck = ev.value;
        _pushNav(force: true);
        if (settings.homeLat != null && settings.homeLng != null) {
          await phone.navigate(settings.homeLat!, settings.homeLng!);
        } else {
          _note('take-me-home pressed, but no home location is set');
        }
      case ClusterAction.play:
        status.resumeAck++;
        await phone.media('play');
      case ClusterAction.pause:
        status.pauseAck++;
        await phone.media('pause');
      case ClusterAction.next:
        status.skipNextAck = ev.value;
        await phone.media('next');
      case ClusterAction.previous:
        status.skipPrevAck = ev.value;
        await phone.media('previous');
      case ClusterAction.stop:
        status.stopAck++;
        await phone.media('stop');
      case ClusterAction.launchMediaPlayer:
        status.launchMediaAck++;
        await phone.launchMusic();
      case ClusterAction.missedCallRequested:
        if (_missedCalls.isNotEmpty) {
          final m = _missedCalls.removeFirst();
          link.write(BikeProtocol.missedCall, FrameBuilder.missedCall(m.name, m.number),
              label: 'missed call (requested)');
        }
        status.missedCallGetAck = ev.value;
      case ClusterAction.alertRequested:
        if (_alerts.isNotEmpty) {
          final a = _alerts.removeFirst();
          link.write(BikeProtocol.alerts, FrameBuilder.alert(a.type, a.text),
              label: 'alert (requested)');
        }
        status.alertsGetAck = ev.value;
    }
    // Acknowledge right away instead of waiting for the next tick.
    _pushGeneral();
    notifyListeners();
  }

  // ---- parking spot ----

  /// The link drops when the ignition goes off, so a drop at a standstill
  /// after a real ride is almost always "parked here".
  Future<void> _maybeSaveParking() async {
    final since = _readySince;
    _readySince = null;
    if (since == null || DateTime.now().difference(since).inSeconds < 60) return;
    if (rideStats.speedKmh > 5) return; // dropped out mid-ride, not parked
    // A drop before riding anywhere (e.g. still at the start point) isn't
    // parking. Without GPS distance we can't tell, so keep the old rule.
    if (ride.tracking && rideStats.tripKm - _tripAtReady < 0.3) return;

    double? lat = rideStats.lat, lng = rideStats.lng;
    final fresh = _lastFixAt != null && DateTime.now().difference(_lastFixAt!).inMinutes < 2;
    if (lat == null || !fresh) {
      try {
        final p = await ride.currentPosition().timeout(const Duration(seconds: 20));
        lat = p?.latitude;
        lng = p?.longitude;
      } catch (_) {}
    }
    if (lat == null || lng == null) return;
    parkedSpot = ParkedSpot(lat, lng, DateTime.now());
    await parkedSpot!.save();
    _note('parking spot saved');
    await phone.showNotice('Parking spot saved', 'Open the app to walk back to your bike');
    notifyListeners();
  }

  Future<void> walkToBike() async {
    final p = parkedSpot;
    if (p == null) return;
    await phone.navigate(p.lat, p.lng, mode: 'w', title: 'Walk to your bike');
  }

  Future<void> clearParking() async {
    parkedSpot = null;
    await ParkedSpot.clear();
    notifyListeners();
  }

  // ---- crash SOS ----

  void _onCrash(CrashSuspect c) {
    if (sosSecondsLeft != null) return;
    sosIsTest = c.test;
    sosSecondsLeft = sosCountdownSeconds;
    _note(c.test
        ? 'SOS test started'
        : 'possible crash: ${c.peakG.toStringAsFixed(1)} g at ${c.speedBeforeKmh.toStringAsFixed(0)} km/h, '
            'phone tilted ${c.tiltDeg.toStringAsFixed(0)}°, then stopped');
    // Wake the rider through the cluster as well as the phone.
    link.write(BikeProtocol.alerts, FrameBuilder.alert(AlertType.sms, 'CRASH? SOS in 30s - press a key'),
        label: 'SOS warning');
    unawaited(phone.sosShow(sosCountdownSeconds, test: c.test));
    _sosTimer?.cancel();
    _sosTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      final left = (sosSecondsLeft ?? 0) - 1;
      if (left <= 0) {
        t.cancel();
        unawaited(_sendSos());
        return;
      }
      sosSecondsLeft = left;
      unawaited(phone.sosShow(left, test: sosIsTest));
      notifyListeners();
    });
    notifyListeners();
  }

  void cancelSos({String reason = 'cancelled'}) {
    if (sosSecondsLeft == null) return;
    _sosTimer?.cancel();
    sosSecondsLeft = null;
    lastSosResult = 'Cancelled ($reason)';
    _note('SOS cancelled: $reason');
    unawaited(phone.sosCancel());
    notifyListeners();
  }

  Future<void> _sendSos() async {
    sosSecondsLeft = null;
    await phone.sosCancel();
    double? lat = rideStats.lat, lng = rideStats.lng;
    try {
      final p = await ride.currentPosition().timeout(const Duration(seconds: 10));
      if (p != null) {
        lat = p.latitude;
        lng = p.longitude;
      }
    } catch (_) {}
    final who = settings.riderName.trim().isEmpty ? 'the rider' : settings.riderName.trim();
    final t = DateTime.now();
    final hhmm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final where = lat != null && lng != null
        ? 'Location: https://maps.google.com/?q=${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}'
        : 'Location unavailable (no GPS fix).';
    final msg = '${sosIsTest ? 'TEST ONLY, please ignore. ' : ''}'
        'Possible motorcycle crash: $who stopped suddenly after a hard impact at $hhmm '
        'and did not respond for 30 seconds. $where '
        '- sent automatically by NS400Z Companion';
    final sent = await phone.sendSms(settings.sosContacts, msg);
    lastSosResult = sent > 0
        ? 'SOS sent to $sent contact${sent == 1 ? '' : 's'} at $hhmm'
        : 'SOS could NOT be sent — check the SMS permission and contacts';
    _note(lastSosResult!);
    await phone.showNotice(sent > 0 ? 'SOS sent' : 'SOS failed', lastSosResult!);
    notifyListeners();
  }

  /// Runs the whole countdown; the message is clearly marked as a test.
  void testSos() => crash.simulate();

  // ---- settings & misc ----

  Future<void> updateSettings(void Function(AppSettings s) change) async {
    change(settings);
    await settings.save();
    crash.sensitivity = settings.crashSensitivity;
    if (linkState == LinkState.ready) {
      if ((settings.gpsWhileConnected || settings.sosReady) && !ride.tracking) {
        unawaited(_startAutoGps());
      }
      if (settings.sosReady) {
        crash.start();
      } else {
        crash.stop();
      }
      _pushNav(force: true);
      _syncServiceAction();
      _pushGeneral();
    }
    notifyListeners();
  }

  Future<bool> setHomeHere() async {
    final p = await ride.currentPosition();
    if (p == null) return false;
    await updateSettings((s) {
      s.homeLat = p.latitude;
      s.homeLng = p.longitude;
    });
    return true;
  }

  /// Sends a test alert so the rider can confirm the cluster is listening.
  void sendTestAlert() {
    if (!link.isReady) return;
    link.write(BikeProtocol.alerts, FrameBuilder.alert(AlertType.sms, 'NS400Z companion'),
        label: 'test alert');
    status.smsCount++;
    _pushGeneral();
  }

  Future<void> markServiced(String maintenanceId) async {
    _beforeLastService = List.of(maintenanceItems);
    await maintenanceStore.markServiced(maintenanceItems, maintenanceId, rideStats.odometerKm);
    maintenanceItems = await maintenanceStore.load();
    notifyListeners();
  }

  Future<void> undoLastService() async {
    final prev = _beforeLastService;
    if (prev == null) return;
    _beforeLastService = null;
    await maintenanceStore.save(prev);
    maintenanceItems = prev;
    notifyListeners();
  }

  Future<void> finishOnboarding() => updateSettings((s) => s.onboarded = true);

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _generalTimer?.cancel();
    _sosTimer?.cancel();
    _parkTimer?.cancel();
    _giveUpTimer?.cancel();
    _memTimer?.cancel();
    _driveTimer?.cancel();
    crash.stop();
    lean.stop();
    link.dispose();
    ride.dispose();
    super.dispose();
  }
}
