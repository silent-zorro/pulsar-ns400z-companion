import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/ble/bike_link.dart';
import '../../core/ble/bike_protocol.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../home/home_screen.dart';
import '../ride/ride_tab.dart';

/// What the phone is sharing with the instrument cluster, and what the
/// handlebar buttons have done.
class ClusterTab extends StatelessWidget {
  const ClusterTab({super.key});

  static String _actionLabel(ClusterAction a) => switch (a) {
        ClusterAction.setVolume => 'Volume',
        ClusterAction.acceptCall => 'Answer call',
        ClusterAction.rejectCall => 'Reject call',
        ClusterAction.rejectCallWithSms => 'Reject with SMS',
        ClusterAction.takeMeHome => 'Take me home',
        ClusterAction.play => 'Play',
        ClusterAction.pause => 'Pause',
        ClusterAction.next => 'Next track',
        ClusterAction.previous => 'Previous track',
        ClusterAction.stop => 'Stop music',
        ClusterAction.missedCallRequested => 'Missed calls',
        ClusterAction.alertRequested => 'Messages',
        ClusterAction.launchMediaPlayer => 'Open music app',
      };

  static IconData _actionIcon(ClusterAction a) => switch (a) {
        ClusterAction.setVolume => Icons.volume_up,
        ClusterAction.acceptCall => Icons.call,
        ClusterAction.rejectCall || ClusterAction.rejectCallWithSms => Icons.call_end,
        ClusterAction.takeMeHome => Icons.home,
        ClusterAction.play => Icons.play_arrow,
        ClusterAction.pause => Icons.pause,
        ClusterAction.next => Icons.skip_next,
        ClusterAction.previous => Icons.skip_previous,
        ClusterAction.stop => Icons.stop,
        ClusterAction.missedCallRequested => Icons.phone_missed,
        ClusterAction.alertRequested => Icons.sms,
        ClusterAction.launchMediaPlayer => Icons.library_music,
      };

  @override
  Widget build(BuildContext context) {
    final app = context.watch<BikeAppState>();
    final ready = app.linkState == LinkState.ready;
    final s = app.status;
    final m = app.media;
    final set = app.settings;
    final t = Theme.of(context).textTheme;

    String live(String whenReady) => ready ? whenReady : 'Shows on the cluster once connected';

    Widget toggle(bool v, void Function(AppSettings, bool) apply) =>
        Switch(value: v, onChanged: (x) => app.updateSettings((st) => apply(st, x)));

    final callText = switch (s.callState) {
      CallState.incoming => 'Incoming: ${s.callerName.isEmpty ? 'unknown' : s.callerName}',
      CallState.outgoing => 'Calling ${s.callerName}',
      CallState.active => 'On a call${s.callerName.isEmpty ? '' : ' with ${s.callerName}'}',
      _ => s.missedCallCount > 0 ? '${s.missedCallCount} missed this ride' : 'No calls',
    };

    final nav = app.navStep;
    final heardRecently =
        app.lastControlAt != null && DateTime.now().difference(app.lastControlAt!).inSeconds < 3;

    return ListView(
      padding: const EdgeInsets.fromLTRB(AppSpace.l, AppSpace.s, AppSpace.l, AppSpace.xl),
      children: [
        const ConnectionCard(),
        const SectionLabel('On your cluster'),
        GroupCard(children: [
          InfoRow(
            icon: Icons.call,
            title: 'Caller ID',
            subtitle: live(callText),
            color: set.callerId ? AppColors.accent : AppColors.textMuted,
            trailing: toggle(set.callerId, (st, x) => st.callerId = x),
          ),
          InfoRow(
            icon: Icons.music_note,
            title: 'Music',
            subtitle: !app.notificationAccess
                ? 'Needs notification access (More → Setup)'
                : live(m.title.isEmpty
                    ? 'Nothing playing'
                    : '${m.state == 'playing' ? '▶' : '❚❚'}  ${m.title}${m.artist.isEmpty ? '' : ' · ${m.artist}'}'),
            color: set.music ? AppColors.accent : AppColors.textMuted,
            trailing: toggle(set.music, (st, x) => st.music = x),
          ),
          InfoRow(
            icon: Icons.sms,
            title: 'SMS and WhatsApp',
            subtitle: !app.notificationAccess
                ? 'Needs notification access (More → Setup)'
                : live(s.smsCount == 0 ? 'No new messages' : '${s.smsCount} this ride'),
            color: set.alerts ? AppColors.accent : AppColors.textMuted,
            trailing: toggle(set.alerts, (st, x) => st.alerts = x),
          ),
          InfoRow(
            icon: Icons.navigation,
            title: 'Google Maps turns',
            subtitle: nav != null
                ? live('${RideTab.distance(nav.stepMeters)} · ${nav.clusterText}'
                    '${app.navShownOnBike ? '' : ' · hidden on bike'}')
                : 'Start navigation in Google Maps',
            color: set.directions ? AppColors.info : AppColors.textMuted,
            trailing: toggle(set.directions, (st, x) => st.directions = x),
          ),
          if (set.directions)
            InfoRow(
              icon: Icons.near_me_outlined,
              title: 'Only near turns',
              subtitle: set.navNearTurns
                  ? 'Bike shows its own screen on straights (keys work), turn screen ~25 s before each turn'
                  : 'Turn screen stays on the bike for the whole trip',
              color: set.navNearTurns ? AppColors.info : AppColors.textMuted,
              trailing: toggle(set.navNearTurns, (st, x) => st.navNearTurns = x),
            ),
          InfoRow(
            icon: Icons.smartphone,
            title: 'Phone status',
            subtitle: live('Battery ${s.batteryBars}/4 · Signal ${s.signalBars}/4 · Volume ${s.volume}/10'
                '${s.headsetConnected ? ' · Headset' : ''}'),
            color: AppColors.textMuted,
          ),
        ]),
        const SectionLabel('Bike screen reminders'),
        GroupCard(children: [
          InfoRow(
            icon: Icons.notifications_active_outlined,
            title: 'Fuel, service and new bests',
            subtitle: 'Low fuel (~50 km left), service due, new 0–100 best',
            color: set.bikeReminders ? AppColors.accent : AppColors.textMuted,
            trailing: toggle(set.bikeReminders, (st, x) => st.bikeReminders = x),
          ),
          InfoRow(
            icon: Icons.speed,
            title: 'Speed warning',
            subtitle: set.speedAlertKmh == 0
                ? 'Off · tap to set a limit'
                : 'Above ${set.speedAlertKmh} km/h for 3 s · at most every 2 min',
            color: set.speedAlertKmh > 0 ? AppColors.warn : AppColors.textMuted,
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _pickSpeedLimit(context, app),
          ),
        ]),
        SectionLabel(
          'Handlebar',
          trailing: ready
              ? StatusPill(
                  label: heardRecently ? 'LISTENING' : 'QUIET',
                  icon: heardRecently ? Icons.sensors : Icons.sensors_off,
                  color: heardRecently ? AppColors.good : AppColors.textMuted,
                )
              : null,
        ),
        Card(
          child: app.recentClusterEvents.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(AppSpace.xl),
                  child: Column(
                    children: [
                      const Icon(Icons.touch_app_outlined, size: 36, color: AppColors.textMuted),
                      const SizedBox(height: AppSpace.s),
                      Text(
                        ready
                            ? 'Press a music or volume button on the handlebar — it will show up here.'
                            : 'Answer calls, control music and volume, or navigate home from the handlebar.',
                        textAlign: TextAlign.center,
                        style: t.bodySmall,
                      ),
                    ],
                  ),
                )
              : Column(
                  children: [
                    for (final e in app.recentClusterEvents)
                      InfoRow(
                        icon: _actionIcon(e.event.action),
                        title: e.event.action == ClusterAction.setVolume
                            ? 'Volume ${e.event.value}'
                            : _actionLabel(e.event.action),
                        subtitle: RideTab.ago(e.at),
                      ),
                  ],
                ),
        ),
        if (ready) ...[
          const SizedBox(height: AppSpace.l),
          OutlinedButton.icon(
            onPressed: () {
              app.sendTestAlert();
              ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Test alert sent — check the cluster')));
            },
            icon: const Icon(Icons.notification_add_outlined),
            label: const Text('Send a test alert'),
          ),
        ],
      ],
    );
  }
}

Future<void> _pickSpeedLimit(BuildContext context, BikeAppState app) async {
  const options = [0, 60, 80, 100, 120, 140];
  final v = await showDialog<int>(
    context: context,
    builder: (c) => SimpleDialog(
      title: const Text('Speed warning'),
      children: [
        for (final o in options)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, o),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(o == 0 ? 'Off' : '$o km/h',
                  style: TextStyle(
                      fontWeight: app.settings.speedAlertKmh == o ? FontWeight.w800 : FontWeight.w400)),
            ),
          ),
      ],
    ),
  );
  if (v != null) await app.updateSettings((s) => s.speedAlertKmh = v);
}
