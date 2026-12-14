import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pulsar_ns400z_companion/core/ble/bike_protocol.dart';

void main() {
  group('general status (legacy, 55 B)', () {
    test('layout matches utils.CallFrame.phoneStatusNew', () {
      final s = GeneralStatus()
        ..volume = 7
        ..headsetConnected = true
        ..batteryBars = 3
        ..signalBars = 4
        ..callState = CallState.incoming
        ..callerName = 'Ravi'
        ..missedCallCount = 2
        ..smsCount = 5
        ..skipNextAck = 9;
      final f = FrameBuilder();
      final b = f.generalLegacy(s);
      expect(b.length, 55);
      expect(b[0], 0xC0 | 0x10 | 7);
      expect(b[1], 1 | (3 << 3));
      expect(b[2], 4);
      expect(b[3], 0); // not an active call
      expect(b[4], 1);
      expect(b[9], 9);
      expect(b[13], 2);
      expect(b[15], 5);
      expect(b[18], 1);
      expect(b[20], 4);
      expect(utf8.decode(b.sublist(21, 25)), 'Ravi');
      expect(b[53], 1); // heartbeat
      expect(f.generalLegacy(s)[53], 2);
    });

    test('a shorter caller name keeps the old length once to blank leftovers', () {
      final f = FrameBuilder();
      final s = GeneralStatus()
        ..callState = CallState.incoming
        ..callerName = 'Alexander';
      f.generalLegacy(s);
      s.callerName = 'Al';
      expect(f.generalLegacy(s)[20], 9);
      expect(f.generalLegacy(s)[20], 2);
    });

    test('no caller fields outside a call', () {
      final b = FrameBuilder().generalLegacy(GeneralStatus()..callerName = 'X');
      expect(b[18], 0);
      expect(b[21], 0);
    });
  });

  test('general v2 (89 B) ends in a byte-sum checksum', () {
    final s = GeneralStatus()
      ..volume = 4
      ..phoneModel = 'CPH2585'
      ..callState = CallState.active
      ..callerName = 'Mom';
    final b = FrameBuilder().generalV2(s);
    expect(b.length, 89);
    expect(b[55], 7);
    expect(utf8.decode(b.sublist(56, 63)), 'CPH2585');
    var sum = 0;
    for (var i = 0; i < 88; i++) {
      sum = (sum + b[i]) & 0xFF;
    }
    expect(b[88], sum);
  });

  test('missed call (74 B)', () {
    final b = FrameBuilder.missedCall('Ravi', '+919876543210');
    expect(b.length, 74);
    expect(b[0], 1);
    expect(b[1], 4);
    expect(b[34], 13);
    expect(utf8.decode(b.sublist(35, 48)), '+919876543210');
  });

  test('alert (40 B)', () {
    final b = FrameBuilder.alert(AlertType.whatsapp, 'Group chat');
    expect(b.length, 40);
    expect(b[0], 2);
    expect(b[1], 10);
  });

  test('media (111 B) uses big-endian seconds', () {
    final b = FrameBuilder.media(
      title: 'Song',
      album: 'Album',
      artist: 'Artist',
      positionSec: 300,
      durationSec: 0x0102,
      status: PlayStatus.playing,
    );
    expect(b.length, 111);
    expect(b[1], 4);
    expect(b[34], 5);
    expect(b[67], 6);
    expect([b[100], b[101]], [0x01, 0x2C]);
    expect([b[102], b[103]], [0x01, 0x02]);
    expect(b[104], 2);
  });

  test('UTF-8 truncation never splits a character', () {
    final b = FrameBuilder.alert(AlertType.sms, 'é' * 20); // 40 bytes
    expect(b[1], 32);
    expect(() => utf8.decode(b.sublist(2, 2 + b[1])), returnsNormally);
  });

  group('CONTROL decoding', () {
    List<int> frame({int vol = 5, int accept = 0, int next = 0, int prev = 0, int missed = 0}) {
      final f = List<int>.filled(26, 0);
      f[0] = vol;
      f[1] = accept;
      f[8] = next;
      f[9] = prev;
      f[11] = missed;
      return f;
    }

    test('first frame is only a baseline', () {
      final d = ControlDecoder();
      expect(d.feed(ControlFrame.tryParse(frame(accept: 3))!), isEmpty);
    });

    test('changed counters become events', () {
      final d = ControlDecoder()..feed(ControlFrame.tryParse(frame())!);
      final ev = d.feed(ControlFrame.tryParse(frame(vol: 8, accept: 1, missed: 1))!);
      expect(ev.map((e) => e.action), [
        ClusterAction.setVolume,
        ClusterAction.acceptCall,
        ClusterAction.missedCallRequested,
      ]);
      expect(ev.first.value, 8);
    });

    test('next wins when both skips change in one frame', () {
      final d = ControlDecoder()..feed(ControlFrame.tryParse(frame())!);
      final ev = d.feed(ControlFrame.tryParse(frame(next: 1, prev: 1))!);
      expect(ev.map((e) => e.action), [ClusterAction.next]);
    });

    test('identical frames are ignored', () {
      final d = ControlDecoder()..feed(ControlFrame.tryParse(frame(accept: 1))!);
      expect(d.feed(ControlFrame.tryParse(frame(accept: 1))!), isEmpty);
    });

    test('the all-zero 26-byte read seen on the real bike parses', () {
      expect(ControlFrame.tryParse(List.filled(26, 0)), isNotNull);
      expect(ControlFrame.tryParse(List.filled(10, 0)), isNull);
    });
  });

  test('battery bars match the stock thresholds', () {
    expect([5, 25, 45, 65, 95].map(batteryBarsFor), [0, 1, 2, 3, 4]);
  });
}
