import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/ble/bike_protocol.dart';
import '../../core/safety/crash_detector.dart';
import '../../core/phone/setup_check.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../pair/pair_screen.dart';
import 'drive_section.dart';
import 'log_screen.dart';

class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key});

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> with WidgetsBindingObserver {
  List<SetupItem> _setup = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final items = await SetupCheck.items(context.read<BikeAppState>());
    if (mounted) setState(() => _setup = items);
  }

  void _toast(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<String?> _prompt(String title, String initial,
      {String? helper, TextInputType? type, String? suffix, List<TextInputFormatter>? formatters}) {
    final ctl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctl,
          keyboardType: type,
          inputFormatters: formatters,
          autofocus: true,
          decoration: InputDecoration(helperText: helper, helperMaxLines: 3, suffixText: suffix),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, ctl.text), child: const Text('Save')),
        ],
      ),
    );
  }

  Future<void> _editOdometer(BikeAppState app) async {
    final v = await _prompt('Odometer', app.rideStats.odometerKm.toStringAsFixed(0),
        helper: 'Type the reading shown on your cluster',
        type: TextInputType.number,
        suffix: 'km',
        formatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))]);
    final km = v == null ? null : double.tryParse(v);
    if (km != null) {
      await app.ride.setOdometer(km);
      _toast('Odometer set to ${km.toStringAsFixed(0)} km');
    }
  }

  Future<void> _editContacts(BikeAppState app) async {
    final v = await _prompt('Emergency contacts', app.settings.sosContacts.join(', '),
        helper: 'Up to 3 numbers with country code, separated by commas, e.g. +919876543210',
        type: TextInputType.phone);
    if (v == null) return;
    final numbers = v
        .split(RegExp(r'[,;\n]'))
        .map((n) => n.replaceAll(RegExp(r'[^0-9+]'), ''))
        .where((n) => n.length >= 8)
        .take(3)
        .toList();
    await app.updateSettings((x) {
      x.sosContacts = numbers;
      if (numbers.isEmpty) x.sosEnabled = false;
    });
  }

  Future<void> _editName(BikeAppState app) async {
    final v = await _prompt('Your name', app.settings.riderName,
        helper: 'Used in the SOS message, e.g. "Possible motorcycle crash: Alex stopped…"');
    if (v != null) await app.updateSettings((x) => x.riderName = v.trim());
  }

  Future<void> _toggleSos(BikeAppState app, bool v) async {
    if (v && !await Permission.sms.request().isGranted) {
      _toast('Crash SOS needs permission to send SMS');
      return;
    }
    await app.updateSettings((x) => x.sosEnabled = v);
  }

  Future<void> _forget(BikeAppState app) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Forget ${app.link.savedName ?? 'this bike'}?'),
        content: const Text('The app disconnects and stops reconnecting. You can pair again any time.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.bad),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Forget'),
          ),
        ],
      ),
    );
    if (ok == true) await app.forgetBike();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<BikeAppState>();
    final s = app.settings;
    final t = Theme.of(context).textTheme;
    final done = _setup.where((i) => i.granted).length;
    final missing = _setup.where((i) => !i.granted).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(AppSpace.l, AppSpace.s, AppSpace.l, AppSpace.xl),
      children: [
        // ---- setup health ----
        if (_setup.isNotEmpty)
          Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(AppSpace.l),
                  child: Row(
                    children: [
                      IconBadge(
                        missing.isEmpty ? Icons.verified_rounded : Icons.checklist_rounded,
                        color: missing.isEmpty ? AppColors.good : AppColors.warn,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(missing.isEmpty ? 'All set' : 'Finish setup', style: t.titleMedium),
                            const SizedBox(height: 6),
                            UsageBar(
                              fraction: done / _setup.length,
                              color: missing.isEmpty ? AppColors.good : AppColors.warn,
                            ),
                            const SizedBox(height: 4),
                            Text('$done of ${_setup.length} ready', style: t.bodySmall),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                for (final i in missing) ...[
                  const Divider(indent: 70),
                  InfoRow(
                    icon: i.icon,
                    color: AppColors.warn,
                    title: i.title,
                    subtitle: i.why,
                    trailing: TextButton(
                      onPressed: () async {
                        await i.fix();
                        await _refresh();
                      },
                      child: const Text('Allow'),
                    ),
                  ),
                ],
              ],
            ),
          ),

        // ---- bike ----
        const SectionLabel('Bike'),
        GroupCard(children: [
          InfoRow(
            icon: Icons.bluetooth_connected,
            title: 'Connect automatically',
            subtitle: 'When the app opens and whenever the ignition turns on',
            trailing: Switch(
                value: s.autoConnect,
                onChanged: (v) => app.updateSettings((x) => x.autoConnect = v)),
          ),
          if (app.link.savedRemoteId != null)
            InfoRow(
              icon: Icons.two_wheeler,
              title: app.link.savedName ?? 'Saved bike',
              subtitle: app.link.savedRemoteId,
              trailing: TextButton(
                onPressed: () => _forget(app),
                style: TextButton.styleFrom(foregroundColor: AppColors.bad),
                child: const Text('Forget'),
              ),
            )
          else
            InfoRow(
              icon: Icons.add_link,
              title: 'Pair a bike',
              subtitle: 'Pick it from a list of nearby devices',
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const PairScreen())),
            ),
          InfoRow(
            icon: Icons.home_outlined,
            title: 'Home location',
            subtitle: s.homeLat == null
                ? 'Used by the "take me home" handlebar button'
                : 'Set · ${s.homeLat!.toStringAsFixed(4)}, ${s.homeLng!.toStringAsFixed(4)}',
            trailing: TextButton(
              onPressed: () async {
                final ok = await app.setHomeHere();
                _toast(ok ? 'Home set to where you are now' : 'Couldn\'t get a GPS fix — try outdoors');
              },
              child: Text(s.homeLat == null ? 'Set here' : 'Update'),
            ),
          ),
        ]),

        // ---- safety ----
        const SectionLabel('Crash SOS'),
        GroupCard(children: [
          InfoRow(
            icon: Icons.health_and_safety,
            color: s.sosReady ? AppColors.good : AppColors.accent,
            title: 'Detect crashes',
            subtitle: s.sosContacts.isEmpty
                ? 'Add an emergency contact to turn this on'
                : 'Hard impact, bike on its side and stopped → 30 s countdown → your location is texted',
            trailing: Switch(
              value: s.sosEnabled,
              onChanged: s.sosContacts.isEmpty ? null : (v) => _toggleSos(app, v),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InfoRow(
                icon: Icons.tune,
                color: AppColors.textMuted,
                title: 'Sensitivity',
                subtitle: switch (s.crashSensitivity) {
                  CrashSensitivity.low => 'Low — only big impacts. Fewest false alarms.',
                  CrashSensitivity.normal => 'Normal — recommended for a handlebar mount.',
                  CrashSensitivity.high => 'High — also smaller falls. More false alarms.',
                },
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpace.l, 0, AppSpace.l, AppSpace.l),
                child: SegmentedButton<CrashSensitivity>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: CrashSensitivity.low, label: Text('Low')),
                    ButtonSegment(value: CrashSensitivity.normal, label: Text('Normal')),
                    ButtonSegment(value: CrashSensitivity.high, label: Text('High')),
                  ],
                  selected: {s.crashSensitivity},
                  onSelectionChanged: (v) =>
                      app.updateSettings((x) => x.crashSensitivity = v.first),
                ),
              ),
            ],
          ),
          InfoRow(
            icon: Icons.contact_phone_outlined,
            title: 'Emergency contacts',
            subtitle: s.sosContacts.isEmpty ? 'None yet' : s.sosContacts.join(' · '),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _editContacts(app),
          ),
          InfoRow(
            icon: Icons.badge_outlined,
            title: 'Your name',
            subtitle: s.riderName.isEmpty ? 'Shown in the SOS message' : s.riderName,
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _editName(app),
          ),
          InfoRow(
            icon: Icons.science_outlined,
            title: 'Run a test',
            subtitle: app.lastSosResult ??
                'Full countdown; contacts get a message marked TEST ONLY if it finishes',
            trailing: const Icon(Icons.chevron_right),
            onTap: s.sosContacts.isEmpty
                ? () => _toast('Add an emergency contact first')
                : () async {
                    if (!await Permission.sms.request().isGranted) {
                      _toast('Needs permission to send SMS');
                      return;
                    }
                    app.testSos();
                  },
          ),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, AppSpace.s, 4, 0),
          child: Text(
            'Made for a phone on a handlebar mount: hard braking and potholes don\'t count, '
            'because the phone stays upright. It\'s a safety net, not a guarantee.',
            style: t.bodySmall,
          ),
        ),

        // ---- ride ----
        const SectionLabel('Ride'),
        GroupCard(children: [
          InfoRow(
            icon: Icons.gps_fixed,
            title: 'GPS while connected',
            subtitle: 'Starts speed and trip tracking when the bike connects',
            trailing: Switch(
                value: s.gpsWhileConnected,
                onChanged: (v) => app.updateSettings((x) => x.gpsWhileConnected = v)),
          ),
          InfoRow(
            icon: Icons.timeline,
            title: 'Odometer',
            subtitle: '${app.rideStats.odometerKm.toStringAsFixed(0)} km · tap to match your cluster',
            trailing: const Icon(Icons.edit_outlined, size: 20),
            onTap: () => _editOdometer(app),
          ),
        ]),

        // ---- advanced ----
        DriveSection(app: app),
        const SectionLabel('Advanced'),
        GroupCard(children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InfoRow(
                icon: Icons.settings_input_antenna,
                color: AppColors.textMuted,
                title: 'Cluster protocol',
                subtitle: s.protocol == GeneralProtocol.legacy
                    ? 'Legacy — expected for this NS400Z. Try V2 only if the cluster shows nothing.'
                    : 'V2 — for newer Bajaj clusters',
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(70, 0, AppSpace.l, AppSpace.l),
                child: SegmentedButton<GeneralProtocol>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: GeneralProtocol.legacy, label: Text('Legacy')),
                    ButtonSegment(value: GeneralProtocol.v2, label: Text('V2')),
                  ],
                  selected: {s.protocol},
                  onSelectionChanged: (v) => app.updateSettings((x) => x.protocol = v.first),
                ),
              ),
            ],
          ),
          InfoRow(
            icon: Icons.article_outlined,
            color: AppColors.textMuted,
            title: 'Connection log',
            subtitle: 'Copy it when reporting a problem',
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const LogScreen())),
          ),
          InfoRow(
            icon: Icons.replay,
            color: AppColors.textMuted,
            title: 'Show the welcome tour again',
            trailing: const Icon(Icons.chevron_right),
            onTap: () => app.updateSettings((x) => x.onboarded = false),
          ),
        ]),
        const SizedBox(height: AppSpace.xl),
        Center(
          child: Text('NS400Z Companion 0.2 · works offline · not affiliated with Bajaj Auto',
              textAlign: TextAlign.center, style: t.bodySmall),
        ),
      ],
    );
  }
}
