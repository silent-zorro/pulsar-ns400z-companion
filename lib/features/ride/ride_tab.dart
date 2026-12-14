import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/nav/maps_nav.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../home/home_screen.dart';
import '../maintenance/fuel_section.dart';
import '../settings/odometer_dialog.dart';
import 'lean_card.dart';
import 'ride_history_screen.dart';

class RideTab extends StatelessWidget {
  const RideTab({super.key});

  static String duration(int s) {
    final h = s ~/ 3600, m = (s % 3600) ~/ 60;
    return h > 0 ? '${h}h ${m.toString().padLeft(2, '0')}' : '$m';
  }

  static String distance(int m) =>
      m < 1000 ? '$m m' : '${(m / 1000).toStringAsFixed(m < 10000 ? 1 : 0)} km';

  static String ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ${d.inMinutes % 60} min ago';
    return '${d.inDays} d ago';
  }

  static IconData arrowIcon(int a) => switch (a) {
        TurnArrow.turnLeft || TurnArrow.sharpLeft => Icons.turn_left,
        TurnArrow.turnRight || TurnArrow.sharpRight => Icons.turn_right,
        TurnArrow.slightLeft || TurnArrow.keepLeft => Icons.turn_slight_left,
        TurnArrow.slightRight || TurnArrow.keepRight => Icons.turn_slight_right,
        TurnArrow.uTurnLeft => Icons.u_turn_left,
        TurnArrow.uTurnRight => Icons.u_turn_right,
        TurnArrow.roundaboutClockwise || TurnArrow.roundaboutCounterClockwise =>
          Icons.roundabout_left,
        TurnArrow.forkLeft || TurnArrow.rampLeft => Icons.fork_left,
        TurnArrow.forkRight || TurnArrow.rampRight => Icons.fork_right,
        TurnArrow.merge => Icons.merge,
        TurnArrow.destination => Icons.sports_score,
        _ => Icons.straight,
      };

  Future<void> _confirmReset(BuildContext context, BikeAppState app) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Reset trip?'),
        content: const Text('Trip distance, max and average speed and moving time go back to zero. '
            'The odometer is kept.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Reset')),
        ],
      ),
    );
    if (ok == true) await app.ride.resetTrip();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<BikeAppState>();
    final r = app.rideStats;
    final tracking = app.ride.tracking;
    final nav = app.navStep;
    final parked = app.parkedSpot;
    final t = Theme.of(context).textTheme;

    return ListView(
      padding: const EdgeInsets.fromLTRB(AppSpace.l, AppSpace.s, AppSpace.l, AppSpace.xl),
      children: [
        const ConnectionCard(compact: true),
        if (app.linkState.name != 'ready') const SizedBox(height: AppSpace.m),
        Wrap(
          spacing: AppSpace.s,
          runSpacing: AppSpace.s,
          children: [
            StatusPill(
              label: tracking ? 'GPS ON' : 'GPS OFF',
              icon: tracking ? Icons.gps_fixed : Icons.gps_off,
              color: tracking ? AppColors.good : AppColors.textMuted,
            ),
            if (app.settings.sosReady)
              StatusPill(
                label: app.crash.running ? 'SOS ARMED' : 'SOS READY',
                icon: Icons.health_and_safety,
                color: app.crash.running ? AppColors.good : AppColors.textMuted,
              ),
            if (nav != null)
              const StatusPill(label: 'NAVIGATING', icon: Icons.navigation, color: AppColors.info),
          ],
        ),
        const SizedBox(height: AppSpace.m),
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppSpace.l, AppSpace.l, AppSpace.l, AppSpace.s),
            child: Column(
              children: [
                SpeedGauge(
                  speed: r.speedKmh,
                  maxSpeed: r.maxKmh,
                  caption: !tracking
                      ? 'GPS is off'
                      : r.gpsAccuracyM == null
                          ? 'Waiting for GPS…'
                          : 'GPS ± ${r.gpsAccuracyM!.toStringAsFixed(0)} m',
                ),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () async {
                          if (!await app.toggleGps() && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                                content: Text('Turn on location and allow it for this app')));
                          }
                        },
                        style: tracking
                            ? FilledButton.styleFrom(
                                backgroundColor: AppColors.surfaceHigh,
                                foregroundColor: AppColors.text)
                            : null,
                        icon: Icon(tracking ? Icons.stop_rounded : Icons.play_arrow_rounded),
                        label: Text(tracking ? 'Stop GPS' : 'Start GPS'),
                      ),
                    ),
                    const SizedBox(width: AppSpace.s),
                    IconButton.outlined(
                      tooltip: 'Reset trip',
                      style: IconButton.styleFrom(
                        minimumSize: const Size(52, 52),
                        side: const BorderSide(color: AppColors.outline),
                      ),
                      onPressed: () => _confirmReset(context, app),
                      icon: const Icon(Icons.restart_alt),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpace.s),
              ],
            ),
          ),
        ),
        if (nav != null && !app.settings.directions) ...[
          const SizedBox(height: AppSpace.m),
          Card(
            color: const Color(0xFF3A2A10),
            child: InfoRow(
              icon: Icons.navigation,
              color: AppColors.warn,
              title: 'Turns aren\'t going to the bike',
              subtitle: 'Google Maps is navigating, but "Google Maps turns" is off.',
              trailing: FilledButton.tonal(
                onPressed: app.turnOnDirections,
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                child: const Text('Turn on'),
              ),
            ),
          ),
        ],
        if (nav != null) ...[
          const SizedBox(height: AppSpace.m),
          Card(
            color: const Color(0xFF0F2A40),
            child: Padding(
              padding: const EdgeInsets.all(AppSpace.l),
              child: Row(
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: AppColors.info.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Icon(arrowIcon(nav.arrow), size: 40, color: AppColors.info),
                  ),
                  const SizedBox(width: AppSpace.l),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (nav.stepMeters > 0)
                          Text(distance(nav.stepMeters),
                              style: const TextStyle(
                                  fontSize: 28, fontWeight: FontWeight.w800, fontFeatures: tabular)),
                        Text(nav.instruction.isNotEmpty ? nav.instruction : nav.street,
                            maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleMedium),
                        const SizedBox(height: 2),
                        Text(
                          [
                            '${distance(nav.remainingMeters)} to go',
                            if (nav.eta != null)
                              'arrive ${nav.eta!.hour.toString().padLeft(2, '0')}:${nav.eta!.minute.toString().padLeft(2, '0')}',
                          ].join(' · '),
                          style: t.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (app.settings.directions && app.linkState.name == 'ready') ...[
            const SizedBox(height: AppSpace.s),
            OutlinedButton.icon(
              onPressed: app.toggleNavOnBike,
              icon: Icon(app.navShownOnBike ? Icons.visibility_off_outlined : Icons.visibility_outlined),
              label: Text(app.navShownOnBike ? 'Hide turns on bike' : 'Show turns on bike now'),
            ),
          ],
        ],
        if (parked != null && nav == null) ...[
          const SizedBox(height: AppSpace.m),
          Card(
            child: InfoRow(
              icon: Icons.local_parking_rounded,
              color: AppColors.info,
              title: 'Bike parked',
              subtitle: 'Saved ${ago(parked.time)}',
              onTap: app.walkToBike,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: app.walkToBike,
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                    icon: const Icon(Icons.directions_walk, size: 18),
                    label: const Text('Walk'),
                  ),
                  IconButton(
                    tooltip: 'Clear',
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: app.clearParking,
                  ),
                ],
              ),
            ),
          ),
        ],
        const SectionLabel('This trip'),
        TwoColumn(
          children: [
            StatTile(label: 'Distance', value: r.tripKm.toStringAsFixed(1), unit: 'km', icon: Icons.route),
            StatTile(
                label: 'Moving time',
                value: duration(r.movingSeconds),
                unit: r.movingSeconds >= 3600 ? null : 'min',
                icon: Icons.timer_outlined),
            StatTile(label: 'Average', value: r.avgKmh.toStringAsFixed(0), unit: 'km/h', icon: Icons.av_timer),
            StatTile(label: 'Top speed', value: r.maxKmh.toStringAsFixed(0), unit: 'km/h', icon: Icons.bolt),
          ],
        ),
        const SizedBox(height: AppSpace.m),
        LeanCard(app: app),
        const SectionLabel('Acceleration'),
        TwoColumn(children: [
          StatTile(
            label: '0–60 best',
            value: app.launch.best60?.toStringAsFixed(1) ?? '—',
            unit: app.launch.best60 == null ? null : 's',
            icon: Icons.speed,
          ),
          StatTile(
            label: '0–100 best',
            value: app.launch.best100?.toStringAsFixed(1) ?? '—',
            unit: app.launch.best100 == null ? null : 's',
            icon: Icons.rocket_launch_outlined,
          ),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, AppSpace.s, 4, 0),
          child: Text(
            'Timed automatically from a standstill while GPS is on'
            '${app.launch.last100 != null ? ' · last 0–100: ${app.launch.last100!.toStringAsFixed(1)} s' : ''}. '
            'Only on a closed, empty road.',
            style: t.bodySmall,
          ),
        ),
        const SizedBox(height: AppSpace.m),
        GroupCard(children: [
          InfoRow(
            icon: Icons.history,
            color: AppColors.info,
            title: 'Ride history',
            subtitle: app.history.current != null
                ? 'Recording this ride · ${app.history.current!.distanceKm.toStringAsFixed(1)} km'
                : app.history.rides.isEmpty
                    ? 'Rides save automatically while GPS is on'
                    : '${app.history.rides.length} rides · last ${ago(app.history.rides.first.end)}',
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => const RideHistoryScreen())),
          ),
          InfoRow(
            icon: Icons.local_gas_station_outlined,
            color: AppColors.info,
            title: app.fuelRangeKm == null ? 'Fuel' : '~${app.fuelRangeKm!.round()} km range',
            subtitle: app.fuel.fills.isEmpty
                ? 'Log a fill-up to see your range'
                : '${(app.fuel.kmpl ?? 28).toStringAsFixed(1)} km/l · tap to log a fill-up',
            trailing: const Icon(Icons.add),
            onTap: () => showFillUpDialog(context, app),
          ),
        ]),
        const SizedBox(height: AppSpace.m),
        if (app.odometerLooksWrong)
          OdometerWarning(app: app)
        else
          Card(
            child: InfoRow(
              icon: Icons.timeline,
              title: '${r.odometerKm.toStringAsFixed(0)} km',
              subtitle: 'Odometer (GPS estimate) — tap to match your cluster',
              onTap: () => editOdometer(context, app),
            ),
          ),
        const SizedBox(height: AppSpace.l),
        Text(
          'Your bike doesn\'t share its own speed or odometer over Bluetooth, so these numbers '
          'come from the phone\'s GPS.',
          textAlign: TextAlign.center,
          style: t.bodySmall,
        ),
      ],
    );
  }
}
