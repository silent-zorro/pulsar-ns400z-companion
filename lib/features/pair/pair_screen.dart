import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/ble/bike_protocol.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Manual fallback when "Find my bike" doesn't pick the right device.
class PairScreen extends StatefulWidget {
  const PairScreen({super.key});

  @override
  State<PairScreen> createState() => _PairScreenState();
}

class _PairScreenState extends State<PairScreen> {
  bool _scanning = false;
  List<ScanResult> _results = [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    final app = context.read<BikeAppState>();
    setState(() {
      _scanning = true;
      _error = null;
    });
    try {
      if (!await app.link.ensurePermissions()) {
        setState(() => _error = 'Allow "Nearby devices" to search for your bike.');
        return;
      }
      final r = await app.link.scanAll();
      if (mounted) setState(() => _results = r);
    } catch (e) {
      if (mounted) setState(() => _error = 'Search failed: $e');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  String _name(ScanResult r) => r.device.platformName.isNotEmpty
      ? r.device.platformName
      : r.advertisementData.advName;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final bikes = _results
        .where((r) => _name(r).toUpperCase().startsWith(BikeProtocol.deviceNamePrefix))
        .toList();
    final others = _results.where((r) => !bikes.contains(r) && _name(r).isNotEmpty).toList();

    Widget row(ScanResult r, bool isBike) => InfoRow(
          icon: isBike ? Icons.two_wheeler : Icons.bluetooth,
          color: isBike ? AppColors.accent : AppColors.textMuted,
          title: _name(r),
          subtitle: '${r.device.remoteId.str} · ${r.rssi} dBm',
          trailing: isBike ? const Icon(Icons.chevron_right) : null,
          onTap: () {
            context.read<BikeAppState>().link.pairWith(r.device);
            Navigator.of(context).pop();
          },
        );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Choose your bike'),
        actions: [
          IconButton(
            onPressed: _scanning ? null : _scan,
            icon: const Icon(Icons.refresh),
            tooltip: 'Search again',
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpace.l),
        children: [
          if (_scanning) const LinearProgressIndicator(),
          Text('Turn the ignition on. Your bike appears as PULSAR followed by numbers.',
              style: t.bodyMedium?.copyWith(color: AppColors.textMuted)),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpace.m),
              child: Text(_error!, style: const TextStyle(color: AppColors.bad)),
            ),
          const SectionLabel('Bikes'),
          if (bikes.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpace.xl),
                child: Text(_scanning ? 'Searching…' : 'No Pulsar found yet. Is the ignition on?',
                    textAlign: TextAlign.center, style: t.bodySmall),
              ),
            )
          else
            GroupCard(children: [for (final r in bikes) row(r, true)]),
          if (others.isNotEmpty) ...[
            const SectionLabel('Other devices'),
            GroupCard(children: [for (final r in others.take(15)) row(r, false)]),
          ],
        ],
      ),
    );
  }
}
