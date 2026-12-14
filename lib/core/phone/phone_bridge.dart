import 'dart:async';

import 'package:flutter/services.dart';

/// Dart side of `PhoneBridge.kt`.
class PhoneBridge {
  static const _methods = MethodChannel('ns400z/phone');
  static const _events = EventChannel('ns400z/phone_events');

  Stream<Map<String, dynamic>>? _stream;

  /// Events: `call`, `missedCall`, `alert`, `media` (see PhoneBridge.kt).
  Stream<Map<String, dynamic>> get events => _stream ??= _events
      .receiveBroadcastStream()
      .map((e) => Map<String, dynamic>.from(e as Map))
      .asBroadcastStream();

  Future<T?> _call<T>(String method, [Map<String, dynamic>? args]) async {
    try {
      return await _methods.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null; // tests / non-Android
    } on PlatformException {
      return null;
    }
  }

  Future<({int sdk, String model})> deviceInfo() async {
    final m = await _call<Map>('deviceInfo');
    return (sdk: (m?['sdk'] as int?) ?? 0, model: (m?['model'] as String?) ?? '');
  }

  Future<PhoneStatus?> status() async {
    final m = await _call<Map>('status');
    if (m == null) return null;
    return PhoneStatus(
      batteryPercent: (m['battery'] as int?) ?? 100,
      signalLevel: (m['signal'] as int?) ?? 0,
      headset: (m['headset'] as bool?) ?? false,
      dnd: (m['dnd'] as bool?) ?? false,
      volume: (m['volume'] as int?) ?? 5,
    );
  }

  Future<void> setVolume(int level) => _call('setVolume', {'level': level});
  Future<bool> acceptCall() async => (await _call<bool>('acceptCall')) ?? false;
  Future<bool> endCall() async => (await _call<bool>('endCall')) ?? false;
  Future<void> media(String cmd) => _call('media', {'cmd': cmd});
  Future<void> launchMusic() => _call('launchMusic');
  Future<void> refreshMedia() => _call('refreshMedia');
  Future<bool> hasNotificationAccess() async =>
      (await _call<bool>('hasNotificationAccess')) ?? false;
  Future<void> openNotificationAccess() => _call('openNotificationAccess');
  Future<bool> isIgnoringBatteryOptimizations() async =>
      (await _call<bool>('isIgnoringBatteryOptimizations')) ?? true;
  Future<void> requestIgnoreBatteryOptimizations() =>
      _call('requestIgnoreBatteryOptimizations');
  /// [awake] holds a wake lock so crash detection keeps running with the
  /// screen off. Only wanted while riding.
  Future<void> startService(String text, {bool awake = true}) =>
      _call('startService', {'text': text, 'awake': awake});
  Future<void> updateService(String text, {bool? awake}) =>
      _call('updateService', {'text': text, 'awake': awake});
  /// A button on the connection notification (null removes it). Tapping
  /// it sends a `navToggle` event.
  Future<void> setServiceAction(String? label) => _call('setServiceAction', {'label': label});
  /// Google Drive access token, or null if the rider has to sign in
  /// first ([interactive] shows Google's sign-in and consent screen).
  /// Throws [DriveSetupError] when the Google Cloud setup isn't finished.
  Future<({String token, String? email})?> driveToken({bool interactive = false}) async {
    try {
      final m = await _methods.invokeMapMethod<String, dynamic>(
          'driveAuthorize', {'interactive': interactive});
      final t = m?['token'] as String?;
      return t == null ? null : (token: t, email: m?['email'] as String?);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      throw DriveSetupError(e.details == 10
          ? 'Google sign-in isn\'t set up for this app yet (Cloud Console step).'
          : (e.message ?? 'Google sign-in failed'));
    }
  }

  Future<void> driveClearToken(String token) => _call('driveClearToken', {'token': token});

  Future<void> openUrl(String url) => _call('openUrl', {'url': url});
  /// The app's private files folder, for the saved connection log.
  Future<String?> logDir() => _call<String>('logDir');
  Future<void> stopService() => _call('stopService');
  /// [mode] is Google Maps' travel mode: `l` two-wheeler, `w` walking.
  Future<void> navigate(double lat, double lng, {String mode = 'l', String title = 'Navigate home'}) =>
      _call('navigate', {'lat': lat, 'lng': lng, 'mode': mode, 'title': title});
  Future<void> resendNav() => _call('resendNav');
  Future<void> sosShow(int seconds, {bool test = false}) =>
      _call('sosShow', {'seconds': seconds, 'test': test});
  Future<void> sosCancel() => _call('sosCancel');
  Future<int> sendSms(List<String> numbers, String text) async =>
      (await _call<int>('sendSms', {'numbers': numbers, 'text': text})) ?? 0;
  Future<void> showNotice(String title, String text) =>
      _call('showNotice', {'title': title, 'text': text});
}

class PhoneStatus {
  final int batteryPercent;
  final int signalLevel; // 0-4
  final bool headset;
  final bool dnd;
  final int volume; // 0-10

  const PhoneStatus({
    required this.batteryPercent,
    required this.signalLevel,
    required this.headset,
    required this.dnd,
    required this.volume,
  });
}

class MediaInfo {
  final String title;
  final String artist;
  final String album;
  final int positionSec;
  final int durationSec;
  final String state; // playing | paused | none
  final String app;

  const MediaInfo({
    this.title = '',
    this.artist = '',
    this.album = '',
    this.positionSec = 0,
    this.durationSec = 0,
    this.state = 'none',
    this.app = '',
  });

  factory MediaInfo.fromEvent(Map<String, dynamic> e) => MediaInfo(
        title: (e['title'] as String?) ?? '',
        artist: (e['artist'] as String?) ?? '',
        album: (e['album'] as String?) ?? '',
        positionSec: (e['positionSec'] as int?) ?? 0,
        durationSec: (e['durationSec'] as int?) ?? 0,
        state: (e['state'] as String?) ?? 'none',
        app: (e['app'] as String?) ?? '',
      );

  bool sameTrackAs(MediaInfo o) =>
      title == o.title && artist == o.artist && album == o.album && state == o.state;
}

class DriveSetupError implements Exception {
  final String message;
  DriveSetupError(this.message);
  @override
  String toString() => message;
}
