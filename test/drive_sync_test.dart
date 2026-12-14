import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pulsar_ns400z_companion/core/cloud/drive_api.dart';
import 'package:pulsar_ns400z_companion/core/cloud/drive_sync.dart';
import 'package:pulsar_ns400z_companion/core/ride/ride_history.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// In-memory Drive.
class FakeDrive implements DriveApi {
  final folders = <String, String>{}; // "parent/name" → id
  final files = <String, (String name, String parent, Uint8List bytes)>{};
  var puts = 0;
  var _n = 0;

  @override
  Future<String> folder(String name, String parentId) async =>
      folders.putIfAbsent('$parentId/$name', () => 'f${_n++}');

  @override
  Future<List<DriveFile>> list(String folderId) async => [
        for (final e in files.entries)
          if (e.value.$2 == folderId) DriveFile(e.key, e.value.$1)
      ];

  @override
  Future<String> put(String name, String parentId, Uint8List bytes,
      {String? existingId, String mime = 'application/json'}) async {
    puts++;
    final id = existingId ?? 'x${_n++}';
    files[id] = (name, parentId, bytes);
    return id;
  }

  @override
  Future<Uint8List> download(String fileId) async => files[fileId]!.$3;

  String? idOf(String name) => files.entries.where((e) => e.value.$1 == name).firstOrNull?.key;
}

RideRecord ride(String id, DateTime end, {bool flagged = false}) => RideRecord(
      id: id,
      start: end.subtract(const Duration(hours: 1)),
      end: end,
      distanceKm: 20,
      movingSeconds: 3000,
      maxKmh: 90,
      flagged: flagged,
      points: [[13.0, 77.6], [13.01, 77.61]],
    );

void main() {
  late Directory tmp;
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'flutter.odometer_km': 1290.5,
      'flutter.settings_v1_sos': true,
      'flutter.fuel_log_v1': '[]',
    });
    tmp = await Directory.systemTemp.createTemp('ns400z_drive');
    await Directory('${tmp.path}/logs').create();
    await File('${tmp.path}/logs/2026-01-01.log').writeAsString('line one\n');
  });
  tearDown(() => tmp.delete(recursive: true));

  test('uploads rides, logs and settings once, then only changes', () async {
    final h = RideHistory();
    await h.open(tmp.path);
    final now = DateTime.now();
    h.addRestored(ride('a', now.subtract(const Duration(days: 1))));
    h.addRestored(ride('b', now.subtract(const Duration(days: 10))));
    final fake = FakeDrive();
    final sync = DriveSync(api: fake, history: h, logsDir: '${tmp.path}/logs');
    await sync.connected('rider@example.com');

    await sync.sync();
    expect(fake.idOf('a.json'), isNotNull);
    expect(fake.idOf('b.json'), isNotNull);
    expect(fake.idOf('2026-01-01.log'), isNotNull);
    final backup = jsonDecode(utf8.decode(fake.files[fake.idOf('backup.json')]!.$3)) as Map;
    expect(backup['odometer_km'], {'t': 'd', 'v': 1290.5});
    expect(backup.keys.any((k) => k.toString().startsWith('drive_')), isFalse);

    final before = fake.puts;
    await sync.sync();
    expect(fake.puts, before + 1); // only backup.json again

    h.toggleFlag(h.rides.first); // starring re-uploads that ride
    await File('${tmp.path}/logs/2026-01-01.log').writeAsString('line two\n', mode: FileMode.append);
    await sync.sync();
    expect(fake.puts, before + 1 + 3);
  });

  test('old rides leave the phone only when backed up and not starred', () async {
    final h = RideHistory();
    await h.open(tmp.path);
    final now = DateTime.now();
    h.addRestored(ride('new', now.subtract(const Duration(days: 2))));
    h.addRestored(ride('old', now.subtract(const Duration(days: 9))));
    h.addRestored(ride('starred', now.subtract(const Duration(days: 30)), flagged: true));
    final sync = DriveSync(api: FakeDrive(), history: h);

    expect(h.prune(sync.isUploaded), 0); // nothing in Drive yet: keep all
    await sync.connected(null);
    await sync.sync();
    expect(h.prune(sync.isUploaded), 1);
    expect(h.rides.map((r) => r.id), ['new', 'starred']);
    expect(File('${tmp.path}/rides/old.json').existsSync(), isFalse);
  });

  test('restore brings back settings and recent or starred rides', () async {
    final fake = FakeDrive();
    final now = DateTime.now();
    {
      final h = RideHistory();
      await h.open(tmp.path);
      h.addRestored(ride('recent', now.subtract(const Duration(days: 1))));
      h.addRestored(ride('ancient', now.subtract(const Duration(days: 40))));
      h.addRestored(ride('kept', now.subtract(const Duration(days: 40)), flagged: true));
      final s = DriveSync(api: fake, history: h);
      await s.connected(null);
      await s.sync();
    }
    // A new phone.
    SharedPreferences.setMockInitialValues({});
    final fresh = await Directory.systemTemp.createTemp('ns400z_new');
    addTearDown(() => fresh.delete(recursive: true));
    final h2 = RideHistory();
    await h2.open(fresh.path);
    final s2 = DriveSync(api: fake, history: h2);
    await s2.connected(null);
    final n = await s2.restore();
    expect(n, 2);
    expect(h2.rides.map((r) => r.id).toSet(), {'recent', 'kept'});
    final p = await SharedPreferences.getInstance();
    expect(p.getDouble('odometer_km'), 1290.5);
    expect(p.getBool('settings_v1_sos'), isTrue);
    // Restored rides count as backed up, so they can be tidied later.
    expect(s2.isUploaded('ancient'), isTrue);
  });
}
