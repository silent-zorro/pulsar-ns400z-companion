import 'dart:convert';
import 'dart:typed_data';

/// The NS400Z cluster's BLE protocol, ported from the stock Bajaj app
/// (`com.bajajconnect.rideapp` v1.11.57 — see STOCK_APP_FINDINGS.md).
///
/// The bike does not stream vehicle telemetry. The phone pushes status,
/// caller ID, music and alerts to the cluster, and the cluster reports its
/// button presses in the CONTROL characteristic, which the phone polls.
class BikeProtocol {
  static const String deviceNamePrefix = 'PULSAR';

  static String _uuid(String prefix) =>
      '${prefix}10676e-6972-6565-6e69-676e4543544f';

  static final String service = _uuid('00');
  static final String tbtInfo = _uuid('01');
  static final String general = _uuid('02');
  static final String missedCall = _uuid('03');
  static final String alerts = _uuid('04');
  static final String playlist = _uuid('05');
  static final String media = _uuid('06');
  static final String favContacts = _uuid('09');
  static final String control = _uuid('0a');
  static final String recentCalls = _uuid('0b');

  /// The stock app requests this before writing anything; every frame is
  /// larger than the default 23-byte MTU allows.
  static const int desiredMtu = 256;

  /// The stock app re-sends the general status every second; the cluster
  /// uses the heartbeat byte in it to tell that the phone is still there.
  static const Duration generalInterval = Duration(seconds: 1);

  /// The stock app polls CONTROL at this rate (it only supports READ).
  static const Duration controlPollInterval = Duration(milliseconds: 700);
}

/// Which general-status layout the cluster expects. Bikes in the stock
/// app's "v2" cohorts all expose the FAV_CONTACTS characteristic; the
/// NS400Z tested here does not, so it is treated as legacy.
enum GeneralProtocol { legacy, v2 }

enum CallState {
  none(0),
  incoming(1),
  outgoing(2),
  active(3),
  ended(4);

  final int value;
  const CallState(this.value);
}

enum PlayStatus {
  none(0),
  paused(1),
  playing(2);

  final int value;
  const PlayStatus(this.value);
}

enum AlertType {
  sms(1),
  whatsapp(2);

  final int value;
  const AlertType(this.value);
}

/// Everything the general status frame reports, including the counters the
/// phone echoes back to acknowledge cluster button presses.
class GeneralStatus {
  int volume = 5; // 0-10
  bool headsetConnected = false;
  bool dndEnabled = false;
  int batteryBars = 4; // 0-4
  int signalBars = 0; // 0-4
  CallState callState = CallState.none;
  String callerName = '';
  int callProgressSeconds = 0;
  int missedCallCount = 0;
  int smsCount = 0;
  int birthdayDay = 0;
  int birthdayMonth = 0;
  String phoneModel = '';

  int callAcceptAck = 0;
  int callRejectAck = 0;
  int callRejectSmsAck = 0;
  int resumeAck = 0;
  int pauseAck = 0;
  int skipNextAck = 0;
  int skipPrevAck = 0;
  int stopAck = 0;
  int launchMediaAck = 0;
  int missedCallGetAck = 0;
  int alertsGetAck = 0;
  int playlistSelectAck = 0;

  bool get inCall =>
      callState == CallState.incoming ||
      callState == CallState.outgoing ||
      callState == CallState.active;

  void resetCounters() {
    missedCallCount = 0;
    smsCount = 0;
  }
}

/// Batteries map to the same 0-4 bars the stock app sends.
int batteryBarsFor(int percent) {
  if (percent < 20) return 0;
  if (percent < 40) return 1;
  if (percent < 60) return 2;
  if (percent < 80) return 3;
  return 4;
}

class FrameBuilder {
  int _heartbeat = 0;
  int _stickyCallerLen = 0;

  /// Strips emoji and unassigned code points, which the cluster's font
  /// cannot render.
  static String _clean(String s) =>
      s.replaceAll(RegExp(r'[\u{1F000}-\u{1FFFF}\u{2600}-\u{27BF}️]', unicode: true), '');

  static Uint8List _utf8Max(String s, int max) {
    final bytes = utf8.encode(_clean(s));
    if (bytes.length <= max) return Uint8List.fromList(bytes);
    // Never cut a multi-byte character in half.
    var end = max;
    while (end > 0 && (bytes[end] & 0xC0) == 0x80) {
      end--;
    }
    return Uint8List.fromList(bytes.sublist(0, end));
  }

  static void _putBE16(Uint8List b, int offset, int value) {
    b[offset] = (value >> 8) & 0xFF;
    b[offset + 1] = value & 0xFF;
  }

  Uint8List general(GeneralStatus s, GeneralProtocol protocol) =>
      protocol == GeneralProtocol.v2 ? generalV2(s) : generalLegacy(s);

  /// 55 bytes on GENERAL (02); `utils.CallFrame.phoneStatusNew`.
  Uint8List generalLegacy(GeneralStatus s) {
    _heartbeat = (_heartbeat + 1) & 0xFF;
    final b = Uint8List(55);
    b[0] = 0xC0 | ((s.headsetConnected ? 1 : 0) << 4) | (s.volume.clamp(0, 10));
    b[1] = (s.callState.value | (s.batteryBars.clamp(0, 4) << 3)) & 0xFF;
    b[2] = s.signalBars.clamp(0, 7);
    b[3] = s.callState == CallState.active ? 1 : 0;
    b[4] = s.callState == CallState.active ? 0 : 1;
    b[5] = s.callRejectAck & 0xFF;
    b[6] = s.callRejectSmsAck & 0xFF;
    b[7] = s.resumeAck & 0xFF;
    b[8] = s.pauseAck & 0xFF;
    b[9] = s.skipNextAck & 0xFF;
    b[10] = s.skipPrevAck & 0xFF;
    b[11] = s.stopAck & 0xFF;
    b[12] = s.launchMediaAck & 0xFF;
    b[13] = s.missedCallCount & 0xFF;
    b[14] = s.missedCallGetAck & 0xFF;
    b[15] = s.smsCount & 0xFF;
    b[16] = s.alertsGetAck & 0xFF;
    if (s.inCall) {
      final name = _utf8Max(s.callerName.trim(), 30);
      if (name.isEmpty) {
        b[18] = 0;
      } else {
        b[18] = 1;
        b.setRange(21, 21 + name.length, name);
        // The cluster only redraws `len` characters, so after a longer name
        // the stock app reports the old length once to blank the leftovers.
        final len = name.length > _stickyCallerLen ? name.length : _stickyCallerLen;
        b[20] = len > 30 ? 30 : len;
        _stickyCallerLen = name.length;
      }
    }
    b[53] = _heartbeat;
    return b;
  }

  /// 89 bytes on GENERAL (02); `NewGeneralPacketV2.build`.
  Uint8List generalV2(GeneralStatus s) {
    _heartbeat = (_heartbeat + 1) & 0xFF;
    final b = Uint8List(89);
    b[0] = 0xC0 | ((s.headsetConnected ? 1 : 0) << 4) | (s.volume & 0x0F);
    b[1] = ((s.dndEnabled ? 1 : 0) << 7) |
        ((s.batteryBars.clamp(0, 3) & 3) << 4) |
        (s.callState.value & 0x0F);
    b[2] = (s.signalBars.clamp(0, 7) & 7) | ((s.birthdayDay & 31) << 3);
    b[3] = s.birthdayMonth & 0x0F;
    b[4] = s.callAcceptAck & 0xFF;
    b[5] = s.callRejectAck & 0xFF;
    b[6] = s.callRejectSmsAck & 0xFF;
    b[7] = s.resumeAck & 0xFF;
    b[8] = s.pauseAck & 0xFF;
    b[9] = s.skipNextAck & 0xFF;
    b[10] = s.skipPrevAck & 0xFF;
    b[11] = s.stopAck & 0xFF;
    b[12] = s.launchMediaAck & 0xFF;
    b[13] = s.missedCallCount & 0xFF;
    b[14] = s.missedCallGetAck & 0xFF;
    b[15] = s.smsCount & 0xFF;
    b[16] = s.alertsGetAck & 0xFF;
    b[17] = s.playlistSelectAck & 0xFF;
    if (s.inCall) {
      final name = _utf8Max(s.callerName.trim(), 32);
      if (name.isNotEmpty) {
        b[18] = 1;
        b.setRange(20, 20 + name.length, name);
        final len = name.length > _stickyCallerLen ? name.length : _stickyCallerLen;
        b[19] = len > 32 ? 32 : len;
        _stickyCallerLen = name.length;
      }
    }
    b[52] = s.callProgressSeconds & 0xFF;
    b[53] = (s.callProgressSeconds >> 8) & 0xFF;
    b[54] = _heartbeat;
    final model = _utf8Max(s.phoneModel, 32);
    b[55] = model.length;
    b.setRange(56, 56 + model.length, model);
    var sum = 0;
    for (var i = 0; i < 88; i++) {
      sum = (sum + b[i]) & 0xFF;
    }
    b[88] = sum;
    return b;
  }

  /// 74 bytes on MISSED_CALL (03); `utils.CallFrame.missedCallFrame`.
  static Uint8List missedCall(String name, String number) {
    final b = Uint8List(74);
    b[0] = 1;
    final n = _utf8Max(name, 32);
    b[1] = n.length;
    b.setRange(2, 2 + n.length, n);
    final num = _utf8Max(number, 18);
    b[34] = num.length;
    b.setRange(35, 35 + num.length, num);
    return b;
  }

  /// 40 bytes on ALERTS (04); `utils.CallFrame.alertsFrame`.
  static Uint8List alert(AlertType type, String text) {
    final b = Uint8List(40);
    b[0] = type.value;
    final t = _utf8Max(text, 32);
    b[1] = t.length;
    b.setRange(2, 2 + t.length, t);
    return b;
  }

  /// 111 bytes on MEDIA (06); `CallFrame.musicInfoFrame`. Positions are in
  /// seconds, big-endian.
  static Uint8List media({
    required String title,
    required String album,
    required String artist,
    required int positionSec,
    required int durationSec,
    required PlayStatus status,
  }) {
    final b = Uint8List(111);
    b[0] = 1;
    void put(int lenAt, String s) {
      final v = _utf8Max(s, 32);
      b[lenAt] = v.length;
      b.setRange(lenAt + 1, lenAt + 1 + v.length, v);
    }

    put(1, title);
    put(34, album);
    put(67, artist);
    _putBE16(b, 100, positionSec.clamp(0, 0x7FFF));
    _putBE16(b, 102, durationSec.clamp(0, 0x7FFF));
    b[104] = status.value;
    return b;
  }
}

/// One CONTROL (0A) frame. The cluster keeps a counter or toggle per
/// button; a press shows up as a changed value, not as an event.
class ControlFrame {
  final List<int> raw;
  const ControlFrame(this.raw);

  static ControlFrame? tryParse(List<int> bytes) =>
      bytes.length >= 20 ? ControlFrame(List<int>.unmodifiable(bytes)) : null;

  int get dialSource => (raw[0] >> 6) & 3;
  int get volume => raw[0] & 0x0F;
  int get callAccept => raw[1];
  int get callReject => raw[2];
  int get callRejectSms => raw[3];
  int get takeMeHome => raw[5];
  int get resume => raw[6];
  int get pause => raw[7];
  int get skipNext => raw[8];
  int get skipPrev => raw[9];
  int get stop => raw[10];
  int get missedCallGet => raw[11];
  int get alertGet => raw[12];
  int get launchMedia => raw[13];
  int get dialIndex => raw.length > 16 ? raw[16].clamp(0, 4) : 0;
  int get dialTxn => raw.length > 17 ? raw[17] : 0;
}

enum ClusterAction {
  setVolume,
  acceptCall,
  rejectCall,
  rejectCallWithSms,
  takeMeHome,
  play,
  pause,
  next,
  previous,
  stop,
  missedCallRequested,
  alertRequested,
  launchMediaPlayer,
}

class ClusterEvent {
  final ClusterAction action;
  final int value;
  const ClusterEvent(this.action, [this.value = 0]);

  @override
  String toString() => value == 0 ? action.name : '${action.name}($value)';
}

/// Turns successive CONTROL frames into button events. The first frame
/// after connecting only records the baseline, as in the stock app, so
/// stale counters don't replay old presses.
class ControlDecoder {
  ControlFrame? _last;

  void reset() => _last = null;

  List<ClusterEvent> feed(ControlFrame f) {
    final prev = _last;
    _last = f;
    if (prev == null) return const [];
    if (_same(prev.raw, f.raw)) return const [];

    final events = <ClusterEvent>[];
    void check(int a, int b, ClusterAction action, [int? value]) {
      if (a != b) events.add(ClusterEvent(action, value ?? b));
    }

    check(prev.volume, f.volume, ClusterAction.setVolume);
    check(prev.callAccept, f.callAccept, ClusterAction.acceptCall);
    check(prev.callReject, f.callReject, ClusterAction.rejectCall);
    check(prev.callRejectSms, f.callRejectSms, ClusterAction.rejectCallWithSms);
    check(prev.takeMeHome, f.takeMeHome, ClusterAction.takeMeHome);
    check(prev.resume, f.resume, ClusterAction.play);
    check(prev.pause, f.pause, ClusterAction.pause);
    // The stock app only honours "next" if both skips change in one frame.
    if (prev.skipNext != f.skipNext) {
      events.add(ClusterEvent(ClusterAction.next, f.skipNext));
    } else if (prev.skipPrev != f.skipPrev) {
      events.add(ClusterEvent(ClusterAction.previous, f.skipPrev));
    }
    check(prev.stop, f.stop, ClusterAction.stop);
    check(prev.missedCallGet, f.missedCallGet, ClusterAction.missedCallRequested);
    check(prev.alertGet, f.alertGet, ClusterAction.alertRequested);
    check(prev.launchMedia, f.launchMedia, ClusterAction.launchMediaPlayer);
    return events;
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

String hex(List<int> bytes, {int max = 64}) {
  final shown = bytes.length > max ? bytes.sublist(0, max) : bytes;
  final s = shown.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ');
  return bytes.length > max ? '$s … (${bytes.length} bytes)' : s;
}
