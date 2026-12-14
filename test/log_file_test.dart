import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pulsar_ns400z_companion/core/log_file.dart';

void main() {
  test('log lines are saved and read back after a restart', () async {
    final dir = await Directory.systemTemp.createTemp('ns400z_log');
    addTearDown(() => dir.delete(recursive: true));
    final a = LogFile();
    await a.open(dir.path);
    a.add('one');
    a.add('two');
    await Future<void>.delayed(const Duration(milliseconds: 1300));
    final b = LogFile(); // a fresh app start
    await b.open(dir.path);
    expect(await b.tail(10), ['one', 'two']);
    expect(await b.tail(1), ['two']);
  });

  test('no folder means no saving and no errors', () async {
    final f = LogFile();
    await f.open(null);
    f.add('x');
    expect(await f.tail(5), isEmpty);
  });
}
