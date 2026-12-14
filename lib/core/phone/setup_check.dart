import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../app_state.dart';

/// One thing the rider has to allow, explained in plain words.
class SetupItem {
  final String id;
  final IconData icon;
  final String title;
  final String why;
  final bool required;
  final bool granted;
  final Future<void> Function() fix;

  const SetupItem({
    required this.id,
    required this.icon,
    required this.title,
    required this.why,
    required this.granted,
    required this.fix,
    this.required = false,
  });
}

class SetupCheck {
  static Future<bool> _all(List<Permission> ps) async {
    try {
      for (final p in ps) {
        if (!(await p.status).isGranted) return false;
      }
      return true;
    } catch (_) {
      return false; // no permission plugin (tests, unsupported platform)
    }
  }

  static Future<void> _ask(List<Permission> ps) async {
    final r = await ps.request();
    if (r.values.any((s) => s.isPermanentlyDenied)) await openAppSettings();
  }

  static Future<List<SetupItem>> items(BikeAppState app) async {
    try {
      await app.refreshPermissionsState();
    } catch (_) {}
    final bt = [Permission.bluetoothScan, Permission.bluetoothConnect];
    final loc = [Permission.location];
    final always = [Permission.locationAlways];
    final calls = [Permission.phone, Permission.contacts];
    final notif = [Permission.notification];
    return [
      SetupItem(
        id: 'bluetooth',
        icon: Icons.bluetooth,
        title: 'Nearby devices',
        why: 'To find and talk to your bike.',
        required: true,
        granted: await _all(bt),
        fix: () => _ask(bt),
      ),
      SetupItem(
        id: 'location',
        icon: Icons.my_location,
        title: 'Location',
        why: 'Speed, trip, odometer, parking spot and crash SOS use GPS.',
        granted: await _all(loc),
        fix: () => _ask(loc),
      ),
      SetupItem(
        id: 'locationAlways',
        icon: Icons.share_location,
        title: 'Location: allow all the time',
        why: 'Keeps GPS, ride history and crash SOS working when the bike reconnects '
            'with the phone locked.',
        granted: await _all(always),
        fix: () async {
          // Android only offers "all the time" after the normal permission.
          if (!await Permission.location.isGranted) await _ask(loc);
          await _ask(always);
        },
      ),
      SetupItem(
        id: 'calls',
        icon: Icons.call,
        title: 'Calls and contacts',
        why: 'Show who is calling and answer from the handlebar.',
        granted: await _all(calls),
        fix: () => _ask(calls),
      ),
      SetupItem(
        id: 'notifications',
        icon: Icons.notifications_active_outlined,
        title: 'Notifications',
        why: 'Connection status, parking and SOS alerts.',
        granted: await _all(notif),
        fix: () => _ask(notif),
      ),
      SetupItem(
        id: 'access',
        icon: Icons.music_note,
        title: 'Notification access',
        why: 'Music, SMS/WhatsApp alerts and Google Maps directions on the cluster.',
        granted: app.notificationAccess,
        fix: app.phone.openNotificationAccess,
      ),
      SetupItem(
        id: 'battery',
        icon: Icons.battery_charging_full,
        title: 'Unrestricted battery',
        why: 'Keeps the bike connected with the screen off.',
        granted: app.batteryUnrestricted,
        fix: app.phone.requestIgnoreBatteryOptimizations,
      ),
    ];
  }
}
