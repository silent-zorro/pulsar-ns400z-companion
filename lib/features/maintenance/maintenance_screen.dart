import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models/maintenance_item.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../settings/odometer_dialog.dart';
import 'fuel_section.dart';

class MaintenanceScreen extends StatelessWidget {
  const MaintenanceScreen({super.key});

  static IconData _icon(String id) => switch (id) {
        'engine_oil' => Icons.oil_barrel_outlined,
        'brake_pads_front' || 'brake_pads_rear' => Icons.album_outlined,
        'chain_lube' => Icons.link,
        'air_filter' => Icons.air,
        'coolant' => Icons.water_drop_outlined,
        _ => Icons.build_outlined,
      };

  static double _used(MaintenanceItem i, double odo) =>
      ((odo - i.lastServiceOdometerKm) / i.intervalKm).clamp(0.0, 1.5);

  static Color _color(double used) => used >= 1
      ? AppColors.bad
      : used >= 0.8
          ? AppColors.warn
          : AppColors.good;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<BikeAppState>();
    final odo = app.rideStats.odometerKm;
    final items = [...app.maintenanceItems]
      ..sort((a, b) => a.remainingKm(odo).compareTo(b.remainingKm(odo)));
    final next = items.isEmpty ? null : items.first;
    final overdue = items.where((i) => i.isOverdue(odo)).length;
    final t = Theme.of(context).textTheme;

    return ListView(
      padding: const EdgeInsets.fromLTRB(AppSpace.l, AppSpace.s, AppSpace.l, AppSpace.xl),
      children: [
        if (app.odometerLooksWrong) ...[
          OdometerWarning(app: app),
          const SizedBox(height: AppSpace.m),
        ],
        if (next != null)
          Card(
            color: overdue > 0 ? const Color(0xFF3A1416) : AppColors.surface,
            child: Padding(
              padding: const EdgeInsets.all(AppSpace.l),
              child: Row(
                children: [
                  IconBadge(overdue > 0 ? Icons.warning_amber_rounded : _icon(next.id),
                      color: overdue > 0 ? AppColors.bad : AppColors.accent, size: 52),
                  const SizedBox(width: AppSpace.l),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(overdue > 0 ? '$overdue service${overdue == 1 ? '' : 's'} overdue' : 'Next up',
                            style: t.bodySmall),
                        const SizedBox(height: 2),
                        Text(next.name, style: t.titleLarge),
                        Text(
                          next.isOverdue(odo)
                              ? 'Overdue by ${next.remainingKm(odo).abs().toStringAsFixed(0)} km'
                              : 'in ${next.remainingKm(odo).toStringAsFixed(0)} km',
                          style: t.titleMedium?.copyWith(
                              color: next.isOverdue(odo) ? AppColors.bad : AppColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        const SectionLabel('Schedule'),
        for (final item in items) ...[
          _ServiceCard(item: item, odo: odo),
          const SizedBox(height: AppSpace.s),
        ],
        const SizedBox(height: AppSpace.s),
        Text(
          'Based on the GPS odometer (${odo.toStringAsFixed(0)} km). Set it to your cluster\'s '
          'reading in More → Ride for accurate reminders. Intervals are general guidelines — '
          'follow your owner\'s manual.',
          textAlign: TextAlign.center,
          style: t.bodySmall,
        ),
        FuelSection(app: app),
      ],
    );
  }
}

class _ServiceCard extends StatelessWidget {
  final MaintenanceItem item;
  final double odo;
  const _ServiceCard({required this.item, required this.odo});

  Future<void> _mark(BuildContext context) async {
    final app = context.read<BikeAppState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Mark ${item.name.toLowerCase()} done?'),
        content: Text('Records it at ${odo.toStringAsFixed(0)} km, today. '
            'The next one is due at ${(odo + item.intervalKm).toStringAsFixed(0)} km.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Mark done')),
        ],
      ),
    );
    if (ok != true) return;
    await app.markServiced(item.id);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('${item.name} recorded'),
      action: SnackBarAction(label: 'Undo', onPressed: app.undoLastService),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final used = MaintenanceScreen._used(item, odo);
    final color = MaintenanceScreen._color(used);
    final remaining = item.remainingKm(odo);
    final t = Theme.of(context).textTheme;
    final last = item.lastServiceDate;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpace.l, AppSpace.l, AppSpace.s, AppSpace.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconBadge(MaintenanceScreen._icon(item.id), color: color),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.name, style: t.titleMedium),
                      Text(
                        remaining <= 0
                            ? 'Overdue by ${remaining.abs().toStringAsFixed(0)} km'
                            : '${remaining.toStringAsFixed(0)} km left · every ${item.intervalKm.toStringAsFixed(0)} km',
                        style: t.bodySmall?.copyWith(color: remaining <= 0 ? AppColors.bad : null),
                      ),
                    ],
                  ),
                ),
                TextButton(onPressed: () => _mark(context), child: const Text('Done')),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(54, AppSpace.s, AppSpace.s, 0),
              child: UsageBar(fraction: used, color: color),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(54, 6, AppSpace.s, 0),
              child: Text(
                last == null
                    ? 'No service recorded yet'
                    : 'Last done ${DateFormat('d MMM yyyy').format(last)} at '
                        '${item.lastServiceOdometerKm.toStringAsFixed(0)} km',
                style: t.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
