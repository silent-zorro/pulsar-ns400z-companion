import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/app_state.dart';
import '../../core/fuel/fuel_log.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Fuel log on the Service tab: economy, range and recent fill-ups.
class FuelSection extends StatelessWidget {
  final BikeAppState app;
  const FuelSection({super.key, required this.app});

  @override
  Widget build(BuildContext context) {
    final f = app.fuel;
    final kmpl = f.kmpl;
    final range = app.fuelRangeKm;
    final cpk = f.costPerKm;
    final recent = f.fills.reversed.take(5).toList();
    final t = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('Fuel'),
        TwoColumn(children: [
          StatTile(
            label: 'Range',
            value: range == null ? '—' : '~${range.round()}',
            unit: range == null ? null : 'km',
            icon: Icons.local_gas_station_outlined,
          ),
          StatTile(
            label: kmpl == null ? 'Economy (typical)' : 'Economy',
            value: (kmpl ?? FuelLog.typicalKmpl).toStringAsFixed(1),
            unit: 'km/l',
            icon: Icons.eco_outlined,
          ),
        ]),
        const SizedBox(height: AppSpace.s),
        FilledButton.icon(
          onPressed: () => showFillUpDialog(context, app),
          icon: const Icon(Icons.add),
          label: const Text('Log a fill-up'),
        ),
        const SizedBox(height: AppSpace.s),
        GroupCard(children: [
          for (final x in recent)
            InfoRow(
              icon: x.full ? Icons.local_gas_station : Icons.water_drop_outlined,
              color: AppColors.info,
              title: '${x.litres.toStringAsFixed(1)} L${x.cost == null ? '' : ' · ₹${x.cost!.round()}'}',
              subtitle: '${DateFormat('d MMM').format(x.date)} · ${x.odometerKm.round()} km'
                  '${x.full ? '' : ' · top-up'}',
              trailing: IconButton(
                tooltip: 'Delete',
                icon: const Icon(Icons.close, size: 20),
                onPressed: () => app.removeFill(x),
              ),
            ),
          InfoRow(
            icon: Icons.propane_tank_outlined,
            color: AppColors.textMuted,
            title: 'Tank ${f.tankLitres.toStringAsFixed(1)} L',
            subtitle: cpk == null ? 'Tap to change' : '₹${cpk.toStringAsFixed(2)} per km · tap to change tank',
            onTap: () => _editTank(context),
          ),
        ]),
        const SizedBox(height: AppSpace.s),
        Text(
          kmpl == null
              ? 'Fill to the brim and log it twice to measure your real km/l. Range uses the '
                  'odometer, so keep it matched to your cluster.'
              : 'Measured between full-tank fill-ups. Range uses the odometer.',
          textAlign: TextAlign.center,
          style: t.bodySmall,
        ),
      ],
    );
  }

  Future<void> _editTank(BuildContext context) async {
    final ctl = TextEditingController(text: app.fuel.tankLitres.toStringAsFixed(1));
    final v = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Tank size'),
        content: TextField(
          controller: ctl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          decoration: const InputDecoration(suffixText: 'litres'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, ctl.text), child: const Text('Save')),
        ],
      ),
    );
    final l = v == null ? null : double.tryParse(v);
    if (l != null && l > 1 && l < 40) await app.setTank(l);
  }
}

Future<void> showFillUpDialog(BuildContext context, BikeAppState app) async {
  final litres = TextEditingController();
  final cost = TextEditingController();
  var full = true;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: const Text('Log a fill-up'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: litres,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                decoration: const InputDecoration(labelText: 'Litres', suffixText: 'L'),
              ),
              TextField(
                controller: cost,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                decoration: const InputDecoration(labelText: 'Amount paid (optional)', prefixText: '₹ '),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: full,
                onChanged: (v) => set(() => full = v),
                title: const Text('Filled to full'),
              ),
              Text('Odometer ${app.rideStats.odometerKm.round()} km',
                  style: Theme.of(c).textTheme.bodySmall),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
        ],
      ),
    ),
  );
  final l = double.tryParse(litres.text);
  if (ok != true || l == null || l <= 0) return;
  await app.addFill(litres: l, cost: double.tryParse(cost.text), full: full);
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Fill-up saved: ${l.toStringAsFixed(1)} L')));
  }
}
