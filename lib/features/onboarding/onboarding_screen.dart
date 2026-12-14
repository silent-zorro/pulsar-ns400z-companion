import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/ble/bike_link.dart';
import '../../core/phone/setup_check.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> with WidgetsBindingObserver {
  final _pages = PageController();
  int _page = 0;
  List<SetupItem> _items = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pages.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final items = await SetupCheck.items(context.read<BikeAppState>());
    if (mounted) setState(() => _items = items);
  }

  void _go(int p) => _pages.animateToPage(p,
      duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.xl, AppSpace.l, AppSpace.l, 0),
              child: Row(
                children: [
                  for (var i = 0; i < 3; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      margin: const EdgeInsets.only(right: 6),
                      height: 6,
                      width: i == _page ? 28 : 10,
                      decoration: BoxDecoration(
                        color: i <= _page ? AppColors.accent : AppColors.surfaceHigh,
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  const Spacer(),
                  if (_page > 0)
                    TextButton(
                      onPressed: () => context.read<BikeAppState>().finishOnboarding(),
                      child: const Text('Skip'),
                    ),
                ],
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pages,
                physics: const NeverScrollableScrollPhysics(),
                onPageChanged: (p) => setState(() => _page = p),
                children: [
                  _Welcome(onNext: () => _go(1)),
                  _Permissions(items: _items, onRefresh: _refresh, onNext: () => _go(2)),
                  const _Connect(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Page extends StatelessWidget {
  final List<Widget> children;
  final Widget bottom;
  const _Page({required this.children, required this.bottom});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: ListView(children: children)),
          const SizedBox(height: AppSpace.l),
          bottom,
        ],
      ),
    );
  }
}

class _Welcome extends StatelessWidget {
  final VoidCallback onNext;
  const _Welcome({required this.onNext});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    Widget feature(IconData i, String title, String body) => Padding(
          padding: const EdgeInsets.only(bottom: AppSpace.l),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconBadge(i),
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
        );

    return _Page(
      bottom: FilledButton(onPressed: onNext, child: const Text('Get started')),
      children: [
        const SizedBox(height: AppSpace.xl),
        Container(
          width: 84,
          height: 84,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFFFF8A3D), AppColors.accent],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(26),
            boxShadow: [
              BoxShadow(color: AppColors.accent.withValues(alpha: 0.35), blurRadius: 30),
            ],
          ),
          child: const Icon(Icons.two_wheeler, size: 48, color: Colors.black),
        ),
        const SizedBox(height: AppSpace.xl),
        Text('Your NS400Z,\nconnected.',
            style: t.displaySmall?.copyWith(fontWeight: FontWeight.w800, height: 1.1)),
        const SizedBox(height: AppSpace.m),
        Text('A faster, simpler companion for your Pulsar\'s cluster. No account, no internet.',
            style: t.bodyLarge?.copyWith(color: AppColors.textMuted)),
        const SizedBox(height: AppSpace.xl),
        feature(Icons.dashboard_customize_outlined, 'On your cluster',
            'Caller ID, music, SMS and WhatsApp alerts, and Google Maps turns.'),
        feature(Icons.sports_motorsports_outlined, 'From your handlebar',
            'Answer calls, skip songs, change volume, navigate home.'),
        feature(Icons.speed, 'Every ride',
            'GPS speed, trip, odometer and service reminders.'),
        feature(Icons.health_and_safety_outlined, 'Ride safer',
            'Crash detection texts your location, and your parking spot is saved.'),
      ],
    );
  }
}

class _Permissions extends StatelessWidget {
  final List<SetupItem> items;
  final Future<void> Function() onRefresh;
  final VoidCallback onNext;
  const _Permissions({required this.items, required this.onRefresh, required this.onNext});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final btOk = items.any((i) => i.id == 'bluetooth' && i.granted);
    final missing = items.where((i) => !i.granted).toList();

    return _Page(
      bottom: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (missing.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.s),
              child: OutlinedButton(
                onPressed: () async {
                  for (final i in missing.where((i) => i.id != 'access' && i.id != 'battery')) {
                    await i.fix();
                  }
                  await onRefresh();
                },
                child: const Text('Allow all'),
              ),
            ),
          FilledButton(
            onPressed: btOk ? onNext : null,
            child: Text(btOk ? 'Continue' : 'Allow nearby devices to continue'),
          ),
        ],
      ),
      children: [
        Text('A few permissions', style: t.headlineSmall),
        const SizedBox(height: AppSpace.s),
        Text('Each one unlocks a feature. You can change them later in More → Setup.',
            style: t.bodyMedium?.copyWith(color: AppColors.textMuted)),
        const SizedBox(height: AppSpace.l),
        for (final i in items)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.s),
            child: Card(
              child: InfoRow(
                icon: i.icon,
                color: i.granted ? AppColors.good : AppColors.accent,
                title: i.required ? '${i.title} · required' : i.title,
                subtitle: i.why,
                trailing: i.granted
                    ? const Icon(Icons.check_circle, color: AppColors.good)
                    : TextButton(
                        onPressed: () async {
                          await i.fix();
                          await onRefresh();
                        },
                        child: const Text('Allow'),
                      ),
              ),
            ),
          ),
      ],
    );
  }
}

class _Connect extends StatelessWidget {
  const _Connect();

  @override
  Widget build(BuildContext context) {
    final app = context.watch<BikeAppState>();
    final s = app.linkState;
    final t = Theme.of(context).textTheme;
    final ready = s == LinkState.ready;
    final busy = s == LinkState.searching || s == LinkState.connecting || s == LinkState.settingUp;

    return _Page(
      bottom: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!ready)
            FilledButton.icon(
              onPressed: busy ? null : app.connect,
              icon: busy
                  ? const SizedBox(
                      width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.bluetooth_searching),
              label: Text(busy ? 'Looking for your bike…' : 'Find my bike'),
            ),
          const SizedBox(height: AppSpace.s),
          if (ready)
            FilledButton(onPressed: app.finishOnboarding, child: const Text('Start riding'))
          else
            TextButton(onPressed: app.finishOnboarding, child: const Text('I\'ll connect later')),
        ],
      ),
      children: [
        Text('Connect your bike', style: t.headlineSmall),
        const SizedBox(height: AppSpace.s),
        Text('Turn the ignition on and keep the phone near the bike. '
            'Close the Bajaj app first; the cluster talks to one app at a time.',
            style: t.bodyMedium?.copyWith(color: AppColors.textMuted)),
        const SizedBox(height: AppSpace.xl * 1.5),
        Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 400),
            width: 160,
            height: 160,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: (ready ? AppColors.good : AppColors.accent).withValues(alpha: 0.10),
              border: Border.all(
                  color: (ready ? AppColors.good : AppColors.accent).withValues(alpha: 0.5),
                  width: 2),
            ),
            child: Icon(ready ? Icons.check_rounded : Icons.two_wheeler,
                size: 72, color: ready ? AppColors.good : AppColors.accent),
          ),
        ),
        const SizedBox(height: AppSpace.xl),
        Text(
          switch (s) {
            LinkState.ready => 'Connected to ${app.link.savedName ?? 'your bike'}',
            LinkState.searching => 'Searching…',
            LinkState.connecting => 'Connecting…',
            LinkState.settingUp => 'Almost there…',
            LinkState.waiting => 'Waiting for the bike — is the ignition on?',
            LinkState.bluetoothOff => 'Turn Bluetooth on to continue',
            LinkState.idle => app.link.savedRemoteId == null
                ? 'Not connected yet'
                : 'Not found. Check the ignition and try again.',
          },
          textAlign: TextAlign.center,
          style: t.titleMedium,
        ),
        if (ready)
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.s),
            child: Text('It will reconnect by itself from now on.',
                textAlign: TextAlign.center, style: t.bodySmall),
          ),
      ],
    );
  }
}
