import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bike_protocol.dart';

enum LinkState {
  idle, // no bike saved, or the user disconnected
  bluetoothOff,
  searching, // scanning for a bike to pair with
  waiting, // saved bike out of range or off; Android reconnects on its own
  connecting,
  settingUp, // connected; discovering services, MTU, bonding
  ready,
}

class LinkLogLine {
  final DateTime time = DateTime.now();
  final String text;
  LinkLogLine(this.text);

  @override
  String toString() => '${time.toIso8601String().substring(11, 23)}  $text';
}

/// Owns the BLE connection to the cluster.
///
/// Speed: a saved bike is connected to directly by MAC with no scan. Bonded
/// Pulsars are picked up even before the first save.
/// Reliability: after a direct attempt fails, Android's autoConnect keeps a
/// background connection request open, so the link comes back by itself
/// when the ignition turns on or the bike comes back in range. GATT 133
/// errors get quick retries, and a link whose writes keep failing is
/// recycled instead of left jammed.
class BikeLink {
  static const _prefsRemoteId = 'bike_remote_id';
  static const _prefsName = 'bike_name';

  final _stateCtl = StreamController<LinkState>.broadcast();
  final _logCtl = StreamController<LinkLogLine>.broadcast();
  final _controlCtl = StreamController<ControlFrame>.broadcast();

  Stream<LinkState> get states => _stateCtl.stream;
  Stream<LinkLogLine> get log => _logCtl.stream;
  Stream<ControlFrame> get controlFrames => _controlCtl.stream;

  LinkState _state = LinkState.idle;
  LinkState get state => _state;

  String? savedRemoteId;
  String? savedName;
  int mtu = 23;
  int? lastRssi;

  /// Set by the app before connecting; the stock app skips the HIGH
  /// connection-priority request on Android 15+ because it loops there.
  int androidSdk = 0;

  BluetoothDevice? _device;
  final Map<String, BluetoothCharacteristic> _chars = {};
  StreamSubscription<BluetoothConnectionState>? _connSub;
  StreamSubscription<BluetoothAdapterState>? _adapterSub;
  StreamSubscription<List<int>>? _controlNotifySub;
  Timer? _controlTimer;
  Timer? _retryTimer;
  bool _userWantsConnection = false;
  bool _settingUp = false;
  int _quickRetries = 0;
  int _consecutiveWriteFailures = 0;
  DateTime _lastWriteOk = DateTime.now();
  DateTime? _connectedAt;
  bool _controlReadInFlight = false;
  final List<_PendingWrite> _queue = [];
  bool _writing = false;
  bool _controlNotifying = false;
  // Android allows one GATT request at a time. Reads and writes share this
  // chain so they never overlap (overlaps caused "GATT busy" bursts right
  // before link drops).
  Future<void> _gattTail = Future.value();

  Future<T> _gattOp<T>(Future<T> Function() op) {
    final done = Completer<T>();
    _gattTail = _gattTail.then((_) async {
      try {
        done.complete(await op());
      } catch (e, st) {
        done.completeError(e, st);
      }
    });
    return done.future;
  }

  static bool _isBusy(Object e) {
    final s = e.toString();
    return s.contains('BUSY') || s.contains('returned 201');
  }

  bool get isReady => _state == LinkState.ready;
  bool has(String uuid) => _chars.containsKey(uuid);

  void _log(String s) => _logCtl.add(LinkLogLine(s));

  void _set(LinkState s) {
    if (_state == s) return;
    _state = s;
    _stateCtl.add(s);
    _log('state → ${s.name}');
  }

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    savedRemoteId = prefs.getString(_prefsRemoteId);
    savedName = prefs.getString(_prefsName);
    FlutterBluePlus.setLogLevel(LogLevel.warning, color: false);
    _adapterSub = FlutterBluePlus.adapterState.listen((s) {
      if (s == BluetoothAdapterState.on) {
        if (_state == LinkState.bluetoothOff) {
          _set(LinkState.idle);
          if (_userWantsConnection) unawaited(connectSaved());
        }
      } else if (s == BluetoothAdapterState.off) {
        _teardownSession();
        _set(LinkState.bluetoothOff);
      }
    });
  }

  Future<bool> ensurePermissions() async {
    try {
      if (await Permission.bluetoothScan.isGranted &&
          await Permission.bluetoothConnect.isGranted) {
        return true;
      }
    } catch (_) {}
    final Map<Permission, PermissionStatus> statuses;
    try {
      statuses = await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
      ].request();
    } catch (e) {
      // No screen to ask from (the app restarted in the background).
      _log('cannot ask for Bluetooth permission now: $e');
      return false;
    }
    return (statuses[Permission.bluetoothScan]?.isGranted ?? false) &&
        (statuses[Permission.bluetoothConnect]?.isGranted ?? false);
  }

  Future<void> _save(BluetoothDevice d) async {
    savedRemoteId = d.remoteId.str;
    savedName = d.platformName.isNotEmpty ? d.platformName : savedName;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsRemoteId, savedRemoteId!);
    if (savedName != null) await prefs.setString(_prefsName, savedName!);
  }

  Future<void> forgetBike() async {
    await disconnect();
    savedRemoteId = null;
    savedName = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefsRemoteId);
    await prefs.remove(_prefsName);
    _log('saved bike forgotten');
  }

  /// One-tap connect: saved bike → bonded Pulsar → scan.
  Future<void> connectSaved() async {
    _userWantsConnection = true;
    if (!await ensurePermissions()) {
      _log('Bluetooth permissions denied');
      _set(LinkState.idle);
      return;
    }
    if (FlutterBluePlus.adapterStateNow != BluetoothAdapterState.on) {
      try {
        await FlutterBluePlus.turnOn();
      } catch (_) {
        _set(LinkState.bluetoothOff);
        return;
      }
    }
    if (savedRemoteId != null) {
      await _connect(BluetoothDevice.fromId(savedRemoteId!));
      return;
    }
    // Already paired in Android settings (or by the stock app)? Use it.
    try {
      final bonded = await FlutterBluePlus.bondedDevices;
      for (final d in bonded) {
        if (d.platformName.toUpperCase().startsWith(BikeProtocol.deviceNamePrefix)) {
          _log('found bonded ${d.platformName}');
          await _save(d);
          await _connect(d);
          return;
        }
      }
    } catch (e) {
      _log('bonded lookup failed: $e');
    }
    final found = await scanForBike();
    if (found != null) {
      await _save(found);
      await _connect(found);
    } else {
      _set(LinkState.idle);
    }
  }

  /// Scans for the cluster and returns the strongest PULSAR* device, or the
  /// first device advertising the custom service.
  Future<BluetoothDevice?> scanForBike({Duration timeout = const Duration(seconds: 10)}) async {
    _set(LinkState.searching);
    ScanResult? best;
    final completer = Completer<void>();
    final sub = FlutterBluePlus.onScanResults.listen((results) {
      for (final r in results) {
        final name = r.advertisementData.advName.isNotEmpty
            ? r.advertisementData.advName
            : r.device.platformName;
        final byName = name.toUpperCase().startsWith(BikeProtocol.deviceNamePrefix);
        final byService = r.advertisementData.serviceUuids
            .any((g) => g.str128.toLowerCase() == BikeProtocol.service);
        if (!byName && !byService) continue;
        if (best == null || r.rssi > best!.rssi) best = r;
        // Strong signal means it's right next to us: stop early.
        if (r.rssi > -75 && !completer.isCompleted) completer.complete();
      }
    });
    try {
      await FlutterBluePlus.startScan(timeout: timeout);
      await Future.any([
        completer.future,
        FlutterBluePlus.isScanning.where((s) => !s).first,
      ]);
    } finally {
      await FlutterBluePlus.stopScan();
      await sub.cancel();
    }
    if (best != null) {
      lastRssi = best!.rssi;
      _log('found ${best!.device.platformName} ${best!.device.remoteId} (${best!.rssi} dBm)');
    } else {
      _log('no bike found — is the ignition on?');
    }
    return best?.device;
  }

  /// Lists nearby candidates for the manual pairing screen.
  Future<List<ScanResult>> scanAll({Duration timeout = const Duration(seconds: 8)}) async {
    final found = <String, ScanResult>{};
    final sub = FlutterBluePlus.onScanResults.listen((rs) {
      for (final r in rs) {
        found[r.device.remoteId.str] = r;
      }
    });
    try {
      await FlutterBluePlus.startScan(timeout: timeout);
      await FlutterBluePlus.isScanning.where((s) => !s).first;
    } finally {
      await sub.cancel();
    }
    final list = found.values.toList()
      ..sort((a, b) {
        int score(ScanResult r) =>
            r.device.platformName.toUpperCase().startsWith(BikeProtocol.deviceNamePrefix) ? 1 : 0;
        final s = score(b) - score(a);
        return s != 0 ? s : b.rssi - a.rssi;
      });
    return list;
  }

  Future<void> pairWith(BluetoothDevice d) async {
    _userWantsConnection = true;
    await _save(d);
    await _connect(d);
  }

  Future<void> _connect(BluetoothDevice d) async {
    _retryTimer?.cancel();
    _device = d;
    await _connSub?.cancel();
    _connSub = d.connectionState.listen(_onConnectionState);

    if (d.isConnected) {
      unawaited(_setupSession());
      return;
    }
    _set(LinkState.connecting);
    try {
      // Direct connection: ~1 s when the bike is on and in range.
      await d.connect(timeout: const Duration(seconds: 8), mtu: null);
      _quickRetries = 0;
    } catch (e) {
      final s = e.toString();
      _log('direct connect failed: $s');
      if (!_userWantsConnection) return;
      // 133 is Android's generic GATT error; a couple of fast retries
      // usually clear it.
      if ((s.contains('133') || s.contains('GATT_ERROR')) && _quickRetries < 2) {
        _quickRetries++;
        _retryTimer = Timer(const Duration(milliseconds: 600), () => _connect(d));
        return;
      }
      _quickRetries = 0;
      await _armAutoConnect(d);
    }
  }

  /// Hands the reconnect over to Android, which keeps trying in the
  /// background at low power and connects the moment the bike appears.
  Future<void> _armAutoConnect(BluetoothDevice d) async {
    if (!_userWantsConnection) return;
    _set(LinkState.waiting);
    try {
      await d.connect(autoConnect: true, mtu: null);
      _log('waiting for the bike (auto-connect armed)');
    } catch (e) {
      _log('auto-connect failed: $e — retrying in 15 s');
      _retryTimer = Timer(const Duration(seconds: 15), () => _connect(d));
    }
  }

  void _onConnectionState(BluetoothConnectionState s) {
    if (s == BluetoothConnectionState.connected) {
      unawaited(_setupSession());
    } else if (s == BluetoothConnectionState.disconnected) {
      final reason = _device?.disconnectReason;
      final wasUp = _state == LinkState.ready || _state == LinkState.settingUp;
      _teardownSession();
      if (!_userWantsConnection) {
        _set(LinkState.idle);
        return;
      }
      if (wasUp) {
        final up = _connectedAt == null
            ? ''
            : ' after ${DateTime.now().difference(_connectedAt!).inSeconds} s';
        _log('link lost$up (code ${reason?.code ?? '?'}: '
            '${reason?.description ?? 'unknown'}) — reconnecting');
        final d = _device;
        if (d != null) {
          // autoConnect stays armed if it was used; otherwise re-arm.
          if (d.isAutoConnectEnabled) {
            _set(LinkState.waiting);
          } else {
            _retryTimer = Timer(const Duration(milliseconds: 500), () => _connect(d));
          }
        }
      }
    }
  }

  Future<void> _setupSession() async {
    final d = _device;
    if (d == null || _settingUp || _state == LinkState.ready) return;
    _settingUp = true;
    _set(LinkState.settingUp);
    try {
      await _save(d);
      final services = await d.discoverServices(timeout: 15);
      _chars.clear();
      for (final svc in services) {
        if (svc.uuid.str128.toLowerCase() != BikeProtocol.service) continue;
        for (final c in svc.characteristics) {
          _chars[c.uuid.str128.toLowerCase()] = c;
        }
      }
      if (_chars.isEmpty) {
        throw StateError('custom service missing — is this the Pulsar cluster?');
      }
      _log('characteristics: ${_chars.keys.map((u) => u.substring(0, 2)).join(' ')}');

      if (androidSdk > 0 && androidSdk < 35) {
        try {
          await d.requestConnectionPriority(
              connectionPriorityRequest: ConnectionPriority.high);
        } catch (_) {}
      }
      try {
        mtu = await d.requestMtu(BikeProtocol.desiredMtu, timeout: 5);
      } catch (e) {
        // The stock app carries on after 2.5 s without the callback.
        mtu = d.mtuNow;
        _log('MTU request failed ($e); using $mtu');
      }
      _log('MTU $mtu');

      try {
        final bond = await d.bondState.first;
        if (bond != BluetoothBondState.bonded) {
          _log('bonding…');
          await d.createBond(timeout: 30);
        }
      } catch (e) {
        _log('bonding skipped: $e');
      }

      final control = _chars[BikeProtocol.control];
      _controlNotifying = false;
      if (control != null && control.properties.notify) {
        try {
          await control.setNotifyValue(true);
          _controlNotifySub = control.onValueReceived.listen(_onControlBytes);
          _controlNotifying = true;
        } catch (_) {}
      }
      _consecutiveWriteFailures = 0;
      _lastWriteOk = DateTime.now();
      _connectedAt = DateTime.now();
      _set(LinkState.ready);
      // With notifications on, polling is only a slow safety net.
      _controlTimer = Timer.periodic(
          _controlNotifying ? const Duration(seconds: 3) : BikeProtocol.controlPollInterval,
          (_) => _pollControl());
    } catch (e) {
      _log('setup failed: $e — disconnecting to retry');
      try {
        await d.disconnect();
      } catch (_) {}
    } finally {
      _settingUp = false;
    }
  }

  Future<void> _pollControl() async {
    final c = _chars[BikeProtocol.control];
    if (c == null || !isReady || _controlReadInFlight || _writing) return;
    _controlReadInFlight = true;
    try {
      final v = await _gattOp(() => c.read(timeout: 3));
      _onControlBytes(v);
    } catch (_) {
      // Reads fail transiently during writes; the next poll retries.
    } finally {
      _controlReadInFlight = false;
    }
  }

  void _onControlBytes(List<int> v) {
    final f = ControlFrame.tryParse(v);
    if (f != null) _controlCtl.add(f);
  }

  /// Queues a frame. Frames for the same characteristic marked
  /// [coalesce] replace any older queued one, so a slow link never builds
  /// a backlog of stale status packets.
  void write(String uuid, Uint8List data, {bool coalesce = false, String? label}) {
    if (!isReady || !_chars.containsKey(uuid)) return;
    if (data.length + 3 > mtu) {
      _log('skip ${label ?? uuid.substring(0, 2)}: ${data.length} B exceeds MTU $mtu');
      return;
    }
    if (coalesce) _queue.removeWhere((w) => w.uuid == uuid);
    _queue.add(_PendingWrite(uuid, data, label));
    unawaited(_drain());
  }

  Future<void> _drain() async {
    if (_writing) return;
    _writing = true;
    try {
      while (_queue.isNotEmpty && isReady) {
        final w = _queue.removeAt(0);
        final c = _chars[w.uuid];
        if (c == null) continue;
        try {
          // The cluster's characteristics only accept acknowledged writes.
          // "Busy" means the previous request is still finishing: wait a
          // moment and retry instead of counting it as a failure.
          for (var attempt = 0;; attempt++) {
            try {
              await _gattOp(() => c.write(w.data, withoutResponse: false, timeout: 4));
              break;
            } catch (e) {
              if (!_isBusy(e) || attempt >= 4) rethrow;
              await Future<void>.delayed(Duration(milliseconds: 120 * (attempt + 1)));
              if (!isReady) return;
            }
          }
          _consecutiveWriteFailures = 0;
          _lastWriteOk = DateTime.now();
          if (w.label != null) _log('→ ${w.label} (${w.data.length} B)');
        } catch (e) {
          _consecutiveWriteFailures++;
          _log('write ${w.label ?? w.uuid.substring(0, 2)} failed: $e');
          final stuckFor = DateTime.now().difference(_lastWriteOk);
          if (_consecutiveWriteFailures >= 5 && stuckFor.inSeconds >= 15) {
            _log('writes failing for ${stuckFor.inSeconds} s '
                '($_consecutiveWriteFailures in a row) — recycling the link');
            _queue.clear();
            await _recycle();
            return;
          }
        }
      }
    } finally {
      _writing = false;
    }
  }

  Future<void> _recycle() async {
    _log('disconnecting to recover');
    final d = _device;
    if (d == null) return;
    try {
      await d.disconnect();
    } catch (_) {}
    // _onConnectionState schedules the reconnect.
  }

  Future<void> disconnect() async {
    _log('disconnect requested in the app');
    _userWantsConnection = false;
    _retryTimer?.cancel();
    final d = _device;
    _teardownSession();
    try {
      await d?.disconnect();
    } catch (_) {}
    _set(LinkState.idle);
  }

  void _teardownSession() {
    _controlTimer?.cancel();
    _controlTimer = null;
    _controlNotifySub?.cancel();
    _controlNotifySub = null;
    _queue.clear();
    _chars.clear();
    _controlReadInFlight = false;
    _controlNotifying = false;
    _gattTail = Future.value();
    if (_state == LinkState.ready || _state == LinkState.settingUp) {
      _set(_userWantsConnection ? LinkState.waiting : LinkState.idle);
    }
  }

  Future<int?> readRssi() async {
    try {
      lastRssi = await _device?.readRssi();
    } catch (_) {}
    return lastRssi;
  }

  void dispose() {
    _teardownSession();
    _retryTimer?.cancel();
    _connSub?.cancel();
    _adapterSub?.cancel();
    _stateCtl.close();
    _logCtl.close();
    _controlCtl.close();
  }
}

class _PendingWrite {
  final String uuid;
  final Uint8List data;
  final String? label;
  _PendingWrite(this.uuid, this.data, this.label);
}
