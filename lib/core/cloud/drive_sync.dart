import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import '../ride/ride_history.dart';
import 'drive_api.dart';

/// Backs the app's data up to a "NS400Z Companion" folder in Google Drive:
///
///   NS400Z Companion/
///     backup.json      settings, odometer, fuel log, service history…
///     Rides/<id>.json  every ride, kept forever
///     Logs/<day>.log   connection logs
///
/// The phone keeps rides for [RideHistory.keepDays]; older ones are removed
/// from the phone only once they're safely in Drive, and starred rides stay.
class DriveSync {
  static const folderName = 'NS400Z Companion';
  static const _stateKey = 'drive_state_v1';
  static const _prefix = 'drive_'; // our own bookkeeping, never backed up

  final DriveApi api;
  final RideHistory history;
  final String? logsDir;
  DriveSync({required this.api, required this.history, this.logsDir});

  // Bookkeeping, persisted.
  bool enabled = false;
  String? email;
  DateTime? lastSync;
  String? lastError;
  String? rootId;
  String? _ridesId, _logsId, _backupId;
  final Map<String, bool> _rides = {}; // uploaded ride id → its star at upload
  final Map<String, (String, int)> _logs = {}; // log name → (file id, size)

  bool isUploaded(String rideId) => _rides.containsKey(rideId);
  String? get folderUrl => rootId == null ? null : 'https://drive.google.com/drive/folders/$rootId';

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_stateKey);
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      enabled = j['enabled'] as bool? ?? false;
      email = j['email'] as String?;
      lastSync = j['last'] == null ? null : DateTime.parse(j['last'] as String);
      rootId = j['root'] as String?;
      _ridesId = j['rides'] as String?;
      _logsId = j['logs'] as String?;
      _backupId = j['backup'] as String?;
      _rides
        ..clear()
        ..addAll((j['up'] as Map? ?? {}).map((k, v) => MapEntry(k as String, v as bool)));
      _logs
        ..clear()
        ..addAll((j['lg'] as Map? ?? {})
            .map((k, v) => MapEntry(k as String, ((v as List)[0] as String, v[1] as int))));
    } catch (_) {}
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(
        _stateKey,
        jsonEncode({
          'enabled': enabled,
          'email': email,
          'last': lastSync?.toIso8601String(),
          'root': rootId,
          'rides': _ridesId,
          'logs': _logsId,
          'backup': _backupId,
          'up': _rides,
          'lg': _logs.map((k, v) => MapEntry(k, [v.$1, v.$2])),
        }));
  }

  Future<void> connected(String? accountEmail) async {
    enabled = true;
    email = accountEmail ?? email;
    await _save();
  }

  /// Stops backing up. Files already in Drive stay there.
  Future<void> disconnect() async {
    enabled = false;
    email = null;
    rootId = _ridesId = _logsId = _backupId = null;
    _rides.clear();
    _logs.clear();
    lastSync = null;
    await _save();
  }

  Future<void> _folders() async {
    rootId ??= await api.folder(folderName, 'root');
    _ridesId ??= await api.folder('Rides', rootId!);
    _logsId ??= await api.folder('Logs', rootId!);
  }

  /// Uploads whatever is new. Returns a short summary.
  Future<String> sync() async {
    await _folders();
    var rides = 0, logs = 0;

    for (final r in [...history.rides]) {
      final up = _rides[r.id];
      if (up != null && up == r.flagged) continue;
      await api.put('${r.id}.json', _ridesId!, _bytes(jsonEncode(r.toJson())),
          existingId: up == null ? null : await _findRideFileId(r.id));
      _rides[r.id] = r.flagged;
      rides++;
      await _save(); // progress survives an interruption
    }

    final dir = logsDir == null ? null : Directory(logsDir!);
    if (dir != null && await dir.exists()) {
      await for (final f in dir.list()) {
        if (f is! File || !f.path.endsWith('.log')) continue;
        final name = f.uri.pathSegments.last;
        final size = await f.length();
        final known = _logs[name];
        if (known != null && known.$2 == size) continue;
        final id = await api.put(name, _logsId!, await f.readAsBytes(),
            existingId: known?.$1, mime: 'text/plain');
        _logs[name] = (id, size);
        logs++;
      }
    }

    _backupId = await api.put('backup.json', rootId!, _bytes(jsonEncode(await prefsSnapshot())),
        existingId: _backupId);
    lastSync = DateTime.now();
    lastError = null;
    await _save();
    return 'backed up${rides > 0 ? ' $rides ride${rides == 1 ? '' : 's'}' : ''}'
        '${logs > 0 ? ', $logs log${logs == 1 ? '' : 's'}' : ''}'
        '${rides == 0 && logs == 0 ? ' (settings only, rides up to date)' : ''}';
  }

  Map<String, String>? _rideIndex;
  Future<String?> _findRideFileId(String rideId) async {
    _rideIndex ??= {for (final f in await api.list(_ridesId!)) f.name: f.id};
    return _rideIndex!['$rideId.json'];
  }

  /// Brings settings and the last week's (plus starred) rides back from
  /// Drive, e.g. on a new phone. Returns how many rides came back.
  Future<int> restore() async {
    await _folders();
    final files = await api.list(rootId!);
    final backup = files.where((f) => f.name == 'backup.json').firstOrNull;
    if (backup != null) {
      _backupId = backup.id;
      await restorePrefs(jsonDecode(utf8.decode(await api.download(backup.id))) as Map<String, dynamic>);
    }
    var count = 0;
    final have = {for (final r in history.rides) r.id};
    final cutoff = DateTime.now().subtract(const Duration(days: RideHistory.keepDays));
    for (final f in await api.list(_ridesId!)) {
      final id = f.name.replaceAll('.json', '');
      if (have.contains(id)) continue;
      try {
        final r = RideRecord.fromJson(
            jsonDecode(utf8.decode(await api.download(f.id))) as Map<String, dynamic>);
        _rides[r.id] = r.flagged;
        if (r.flagged || r.end.isAfter(cutoff)) {
          history.addRestored(r);
          count++;
        }
      } catch (_) {}
    }
    await _save();
    return count;
  }

  static Uint8List _bytes(String s) => Uint8List.fromList(utf8.encode(s));

  /// Every app setting with its type, so it restores exactly.
  static Future<Map<String, dynamic>> prefsSnapshot() async {
    final p = await SharedPreferences.getInstance();
    final out = <String, dynamic>{'_format': 1, '_at': DateTime.now().toIso8601String()};
    for (final k in p.getKeys()) {
      if (k.startsWith(_prefix)) continue;
      final v = p.get(k);
      out[k] = switch (v) {
        bool b => {'t': 'b', 'v': b},
        int i => {'t': 'i', 'v': i},
        double d => {'t': 'd', 'v': d},
        String s => {'t': 's', 'v': s},
        List l => {'t': 'l', 'v': l.cast<String>()},
        _ => null,
      };
    }
    out.removeWhere((_, v) => v == null);
    return out;
  }

  static Future<void> restorePrefs(Map<String, dynamic> j) async {
    final p = await SharedPreferences.getInstance();
    for (final e in j.entries) {
      if (e.key.startsWith('_') || e.key.startsWith(_prefix) || e.value is! Map) continue;
      final m = e.value as Map;
      final v = m['v'];
      switch (m['t']) {
        case 'b':
          await p.setBool(e.key, v as bool);
        case 'i':
          await p.setInt(e.key, v as int);
        case 'd':
          await p.setDouble(e.key, (v as num).toDouble());
        case 's':
          await p.setString(e.key, v as String);
        case 'l':
          await p.setStringList(e.key, (v as List).cast<String>());
      }
    }
  }
}
