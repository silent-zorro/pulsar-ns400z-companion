import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_state.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Asks for the cluster's odometer reading and saves it.
Future<void> editOdometer(BuildContext context, BikeAppState app) async {
  final ctl = TextEditingController(text: app.rideStats.odometerKm.toStringAsFixed(0));
  final v = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Odometer'),
      content: TextField(
        controller: ctl,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
        autofocus: true,
        decoration: const InputDecoration(
            helperText: 'Type the reading shown on your cluster', suffixText: 'km'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, ctl.text), child: const Text('Save')),
      ],
    ),
  );
  final km = v == null ? null : double.tryParse(v);
  if (km == null) return;
  await app.ride.setOdometer(km);
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Odometer set to ${km.toStringAsFixed(0)} km')));
  }
}

/// Shown when the odometer is behind the service history.
class OdometerWarning extends StatelessWidget {
  final BikeAppState app;
  const OdometerWarning({super.key, required this.app});

  @override
  Widget build(BuildContext context) {
    return Card(
      color: const Color(0xFF3A2A10),
      child: InfoRow(
        icon: Icons.speed,
        color: AppColors.warn,
        title: 'Check your odometer',
        subtitle: 'The app shows ${app.rideStats.odometerKm.toStringAsFixed(0)} km, which is '
            'less than your last service. Enter the reading from your cluster so service '
            'reminders are right.',
        onTap: () => editOdometer(context, app),
        trailing: FilledButton.tonal(
          onPressed: () => editOdometer(context, app),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
          child: const Text('Set'),
        ),
      ),
    );
  }
}
