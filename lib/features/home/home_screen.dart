import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/ble/bike_link.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../cluster/cluster_tab.dart';
import '../maintenance/maintenance_screen.dart';
import '../pair/pair_screen.dart';
import '../ride/ride_tab.dart';
import '../settings/settings_tab.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  int _tab = 0;

  static const _titles = ['Ride', 'Bike', 'Service', 'More'];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // Notification access and battery settings are granted in system
    // screens; re-check when the rider comes back.
    if (s == AppLifecycleState.resumed) {
      final app = context.read<BikeAppState>();
      app.refreshPermissionsState();
      app.onAppResumed();
    }
  }

  @override
  Widget build(BuildContext context) {
    final sos = context.select<BikeAppState, int?>((a) => a.sosSecondsLeft);
    if (sos != null) return _SosScreen(secondsLeft: sos);

    return Scaffold(
      appBar: AppBar(
        title: Text(_titles[_tab]),
        actions: const [LinkPill(), SizedBox(width: AppSpace.l)],
      ),
      body: SafeArea(
        child: IndexedStack(
          index: _tab,
          children: const [RideTab(), ClusterTab(), MaintenanceScreen(), SettingsTab()],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.speed_outlined), selectedIcon: Icon(Icons.speed), label: 'Ride'),
          NavigationDestination(
              icon: Icon(Icons.two_wheeler_outlined),
              selectedIcon: Icon(Icons.two_wheeler),
              label: 'Bike'),
          NavigationDestination(
              icon: Icon(Icons.build_circle_outlined),
              selectedIcon: Icon(Icons.build_circle),
              label: 'Service'),
          NavigationDestination(
              icon: Icon(Icons.tune_outlined), selectedIcon: Icon(Icons.tune), label: 'More'),
        ],
      ),
    );
  }
}

/// Connection state as a compact pill in the app bar.
class LinkPill extends StatelessWidget {
  const LinkPill({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<BikeAppState>().linkState;
    final (label, icon, color) = switch (s) {
      LinkState.ready => ('Connected', Icons.bluetooth_connected, AppColors.good),
      LinkState.connecting || LinkState.settingUp => ('Connecting', Icons.bluetooth_searching, AppColors.warn),
      LinkState.searching => ('Searching', Icons.bluetooth_searching, AppColors.warn),
      LinkState.waiting => ('Waiting', Icons.hourglass_top, AppColors.warn),
      LinkState.bluetoothOff => ('Bluetooth off', Icons.bluetooth_disabled, AppColors.bad),
      LinkState.idle => ('Offline', Icons.bluetooth_disabled, AppColors.textMuted),
    };
    return StatusPill(label: label, icon: icon, color: color);
  }
}

/// The bike connection hero, shared by the Ride and Bike tabs.
class ConnectionCard extends StatelessWidget {
  final bool compact;
  const ConnectionCard({super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<BikeAppState>();
    final s = app.linkState;
    final t = Theme.of(context).textTheme;
    final bike = app.link.savedName ?? 'your NS400Z';
    final ready = s == LinkState.ready;
    final busy = s == LinkState.searching || s == LinkState.connecting || s == LinkState.settingUp;
    final active = s != LinkState.idle && s != LinkState.bluetoothOff;

    // When connected, the Ride tab only needs a slim confirmation.
    if (compact && ready) return const SizedBox.shrink();

    final (title, body, color) = switch (s) {
      LinkState.ready => ('Connected', bike, AppColors.good),
      LinkState.searching => ('Looking for your bike', 'Keep the ignition on and the phone close', AppColors.warn),
      LinkState.connecting => ('Connecting', bike, AppColors.warn),
      LinkState.settingUp => ('Setting up', 'Almost there…', AppColors.warn),
      LinkState.waiting => ('Waiting for the bike', 'Turn the ignition on — it connects by itself', AppColors.warn),
      LinkState.bluetoothOff => ('Bluetooth is off', 'Turn it on to connect', AppColors.bad),
      LinkState.idle => app.link.savedRemoteId == null
          ? ('No bike yet', 'Turn the ignition on and tap Find my bike', AppColors.textMuted)
          : ('Not connected', bike, AppColors.textMuted),
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                SizedBox(
                  width: 48,
                  height: 48,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (busy)
                        const SizedBox(
                            width: 48, height: 48, child: CircularProgressIndicator(strokeWidth: 2.5)),
                      IconBadge(ready ? Icons.check_rounded : Icons.two_wheeler,
                          color: color, size: busy ? 38 : 48),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: t.titleMedium),
                      const SizedBox(height: 2),
                      Text(body, style: t.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
            if (!ready || !compact) ...[
              const SizedBox(height: AppSpace.l),
              if (!active)
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: app.connect,
                        icon: const Icon(Icons.bluetooth_searching),
                        label: Text(app.link.savedRemoteId == null ? 'Find my bike' : 'Connect'),
                      ),
                    ),
                    const SizedBox(width: AppSpace.s),
                    IconButton.outlined(
                      tooltip: 'Pick from a list',
                      style: IconButton.styleFrom(
                        minimumSize: const Size(52, 52),
                        side: const BorderSide(color: AppColors.outline),
                      ),
                      onPressed: () => Navigator.of(context)
                          .push(MaterialPageRoute(builder: (_) => const PairScreen())),
                      icon: const Icon(Icons.list),
                    ),
                  ],
                )
              else
                OutlinedButton.icon(
                  onPressed: app.disconnect,
                  icon: const Icon(Icons.link_off),
                  label: Text(ready ? 'Disconnect' : 'Stop trying'),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SosScreen extends StatelessWidget {
  final int secondsLeft;
  const _SosScreen({required this.secondsLeft});

  @override
  Widget build(BuildContext context) {
    final app = context.read<BikeAppState>();
    final t = Theme.of(context).textTheme;
    final n = app.settings.sosContacts.length;
    final progress = secondsLeft / BikeAppState.sosCountdownSeconds;
    return Scaffold(
      backgroundColor: const Color(0xFF7A0E12),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: AppSpace.xl),
              const Icon(Icons.warning_amber_rounded, size: 48, color: Colors.white),
              const SizedBox(height: AppSpace.m),
              Text(app.sosIsTest ? 'Test: crash detected' : 'Are you OK?',
                  textAlign: TextAlign.center,
                  style: t.headlineMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
              const SizedBox(height: AppSpace.s),
              Text('Your location will be texted to $n emergency contact${n == 1 ? '' : 's'}.',
                  textAlign: TextAlign.center,
                  style: t.titleMedium?.copyWith(color: Colors.white70)),
              Expanded(
                child: Center(
                  child: SizedBox(
                    width: 220,
                    height: 220,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        CircularProgressIndicator(
                          value: progress,
                          strokeWidth: 10,
                          color: Colors.white,
                          backgroundColor: Colors.white24,
                        ),
                        Center(
                          child: Text('$secondsLeft',
                              style: const TextStyle(
                                  fontSize: 96,
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontFeatures: tabular)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              SizedBox(
                height: 96,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFF7A0E12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpace.radius)),
                  ),
                  onPressed: () => app.cancelSos(reason: 'I\'m OK tapped'),
                  child: const Text("I'M OK", style: TextStyle(fontSize: 32, fontWeight: FontWeight.w900)),
                ),
              ),
              const SizedBox(height: AppSpace.m),
              Text('Any handlebar button also cancels.',
                  textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: Colors.white70)),
            ],
          ),
        ),
      ),
    );
  }
}
