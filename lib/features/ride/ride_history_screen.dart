import 'dart:math';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/ride/ride_history.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'ride_tab.dart';

class RideHistoryScreen extends StatelessWidget {
  const RideHistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<BikeAppState>();
    final rides = app.history.rides;
    final t = Theme.of(context).textTheme;
    final totalKm = rides.fold(0.0, (s, r) => s + r.distanceKm);
    return Scaffold(
      appBar: AppBar(title: const Text('Ride history')),
      body: rides.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(AppSpace.xl),
                child: Text(
                  'Rides are saved automatically while GPS is on. Your first one will show up here.',
                  textAlign: TextAlign.center,
                  style: t.bodyMedium,
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(AppSpace.l),
              children: [
                Text('${rides.length} rides · ${totalKm.toStringAsFixed(0)} km', style: t.bodySmall),
                const SizedBox(height: 4),
                Text(
                  app.drive.enabled
                      ? 'Rides older than ${RideHistory.keepDays} days are kept in Google Drive and '
                          'leave this phone, unless starred ★.'
                      : 'Connect Google Drive (More tab) to keep every ride. Until then all rides stay here.',
                  style: t.bodySmall,
                ),
                const SizedBox(height: AppSpace.s),
                for (final r in rides) ...[
                  _RideTile(ride: r),
                  const SizedBox(height: AppSpace.s),
                ],
              ],
            ),
    );
  }
}

class _RideTile extends StatelessWidget {
  final RideRecord ride;
  const _RideTile({required this.ride});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.push(
            context, MaterialPageRoute(builder: (_) => RideDetailScreen(ride: ride))),
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.l),
          child: Row(
            children: [
              SizedBox(
                width: 56,
                height: 56,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                      color: AppColors.surfaceHigh, borderRadius: BorderRadius.circular(12)),
                  child: CustomPaint(painter: RoutePainter(ride.points, stroke: 2)),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(DateFormat('EEE d MMM · h:mm a').format(ride.start), style: t.titleMedium),
                    const SizedBox(height: 2),
                    Text(
                      '${ride.distanceKm.toStringAsFixed(1)} km · '
                      '${RideTab.duration(ride.movingSeconds)}${ride.movingSeconds >= 3600 ? '' : ' min'} · '
                      'max ${ride.maxKmh.round()} km/h',
                      style: t.bodySmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: ride.flagged ? 'Unstar' : 'Star to keep on this phone',
                icon: Icon(ride.flagged ? Icons.star_rounded : Icons.star_border_rounded,
                    color: ride.flagged ? AppColors.warn : AppColors.textMuted),
                onPressed: () => context.read<BikeAppState>().toggleRideFlag(ride),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class RideDetailScreen extends StatelessWidget {
  final RideRecord ride;
  const RideDetailScreen({super.key, required this.ride});

  @override
  Widget build(BuildContext context) {
    final app = context.read<BikeAppState>();
    final r = ride;
    String secs(double? v) => v == null ? '—' : v.toStringAsFixed(1);
    return Scaffold(
      appBar: AppBar(
        title: Text(DateFormat('d MMM, h:mm a').format(r.start)),
        actions: [
          _StarButton(ride: r),
          IconButton(
            tooltip: 'Delete ride',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: const Text('Delete this ride?'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                    FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
                  ],
                ),
              );
              if (ok == true && context.mounted) {
                await app.deleteRide(r);
                if (context.mounted) Navigator.pop(context);
              }
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpace.l),
        children: [
          Card(
            child: AspectRatio(
              aspectRatio: 1.4,
              child: Padding(
                padding: const EdgeInsets.all(AppSpace.l),
                child: r.points.length < 2
                    ? const Center(child: Text('No route recorded'))
                    : CustomPaint(painter: RoutePainter(r.points, stroke: 4)),
              ),
            ),
          ),
          if (r.points.length >= 2) ...[
            const SizedBox(height: AppSpace.s),
            OutlinedButton.icon(
              onPressed: () => app.phone.openUrl(r.mapsUrl()),
              icon: const Icon(Icons.map_outlined),
              label: const Text('Open route in Google Maps'),
            ),
          ],
          const SectionLabel('Ride'),
          TwoColumn(children: [
            StatTile(label: 'Distance', value: r.distanceKm.toStringAsFixed(1), unit: 'km', icon: Icons.route),
            StatTile(
                label: 'Moving time',
                value: RideTab.duration(r.movingSeconds),
                unit: r.movingSeconds >= 3600 ? null : 'min',
                icon: Icons.timer_outlined),
            StatTile(label: 'Average', value: r.avgKmh.toStringAsFixed(0), unit: 'km/h', icon: Icons.av_timer),
            StatTile(label: 'Top speed', value: r.maxKmh.toStringAsFixed(0), unit: 'km/h', icon: Icons.bolt),
            StatTile(label: 'Max lean L', value: r.maxLeanLeft.toStringAsFixed(0), unit: '°', icon: Icons.turn_left),
            StatTile(label: 'Max lean R', value: r.maxLeanRight.toStringAsFixed(0), unit: '°', icon: Icons.turn_right),
            StatTile(label: '0–60', value: secs(r.best0to60), unit: r.best0to60 == null ? null : 's', icon: Icons.speed),
            StatTile(label: '0–100', value: secs(r.best0to100), unit: r.best0to100 == null ? null : 's', icon: Icons.speed),
          ]),
        ],
      ),
    );
  }
}

/// Draws a route's shape, north up, with start (green) and end (orange).
class RoutePainter extends CustomPainter {
  final List<List<double>> points;
  final double stroke;
  RoutePainter(this.points, {this.stroke = 3});

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    var minLat = points.first[0], maxLat = minLat, minLng = points.first[1], maxLng = minLng;
    for (final p in points) {
      minLat = min(minLat, p[0]);
      maxLat = max(maxLat, p[0]);
      minLng = min(minLng, p[1]);
      maxLng = max(maxLng, p[1]);
    }
    // Longitude degrees shrink away from the equator.
    final k = cos((minLat + maxLat) / 2 * pi / 180);
    final w = max((maxLng - minLng) * k, 1e-9), h = max(maxLat - minLat, 1e-9);
    final pad = stroke * 2 + 2;
    final scale = min((size.width - 2 * pad) / w, (size.height - 2 * pad) / h);
    final ox = (size.width - w * scale) / 2, oy = (size.height - h * scale) / 2;
    Offset at(List<double> p) =>
        Offset(ox + (p[1] - minLng) * k * scale, oy + (maxLat - p[0]) * scale);
    final path = Path()..moveTo(at(points.first).dx, at(points.first).dy);
    for (final p in points.skip(1)) {
      final o = at(p);
      path.lineTo(o.dx, o.dy);
    }
    canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round
          ..color = AppColors.info);
    canvas.drawCircle(at(points.first), stroke + 1.5, Paint()..color = AppColors.good);
    canvas.drawCircle(at(points.last), stroke + 1.5, Paint()..color = AppColors.accent);
  }

  @override
  bool shouldRepaint(RoutePainter old) => old.points != points;
}

class _StarButton extends StatelessWidget {
  final RideRecord ride;
  const _StarButton({required this.ride});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<BikeAppState>();
    return IconButton(
      tooltip: ride.flagged ? 'Unstar' : 'Star to keep on this phone',
      icon: Icon(ride.flagged ? Icons.star_rounded : Icons.star_border_rounded,
          color: ride.flagged ? AppColors.warn : null),
      onPressed: () => app.toggleRideFlag(ride),
    );
  }
}
