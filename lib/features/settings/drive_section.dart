import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/ride/ride_history.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../ride/ride_tab.dart';

/// More tab: Google Drive backup.
class DriveSection extends StatelessWidget {
  final BikeAppState app;
  const DriveSection({super.key, required this.app});

  void _toast(BuildContext context, String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  @override
  Widget build(BuildContext context) {
    final d = app.drive;
    final t = Theme.of(context).textTheme;
    final busy = app.driveBusy;
    if (!d.enabled) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionLabel('Google Drive backup'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpace.l),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    const IconBadge(Icons.cloud_upload_outlined, color: AppColors.info),
                    const SizedBox(width: 14),
                    Expanded(child: Text('Keep every ride in your Drive', style: t.titleMedium)),
                  ]),
                  const SizedBox(height: AppSpace.s),
                  Text(
                    'Rides, logs, fuel and service history go to a "NS400Z Companion" folder in '
                    'your Google Drive. The phone keeps the last ${RideHistory.keepDays} days plus '
                    'starred rides; Drive keeps everything. The app can only see files it created.',
                    style: t.bodySmall,
                  ),
                  if (d.lastError != null) ...[
                    const SizedBox(height: AppSpace.s),
                    Text(d.lastError!, style: t.bodySmall?.copyWith(color: AppColors.warn)),
                  ],
                  const SizedBox(height: AppSpace.m),
                  FilledButton.icon(
                    onPressed: busy
                        ? null
                        : () async {
                            final msg = await app.connectDrive();
                            if (context.mounted) _toast(context, msg);
                          },
                    icon: const Icon(Icons.login),
                    label: const Text('Connect Google Drive'),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }
    final last = d.lastSync;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('Google Drive backup'),
        GroupCard(children: [
          InfoRow(
            icon: busy ? Icons.sync : Icons.cloud_done_outlined,
            color: d.lastError != null ? AppColors.warn : AppColors.good,
            title: busy ? 'Backing up…' : (d.email ?? 'Connected'),
            subtitle: d.lastError != null
                ? 'Last attempt failed: ${d.lastError}'
                : last == null
                    ? 'Not backed up yet'
                    : 'Last backup ${RideTab.ago(last)} · rides older than '
                        '${RideHistory.keepDays} days live in Drive (starred ones stay here too)',
          ),
          if (app.driveNeedsSignIn)
            InfoRow(
              icon: Icons.login,
              color: AppColors.warn,
              title: 'Sign in again',
              subtitle: 'Google asks for this now and then; nothing is lost meanwhile',
              trailing: const Icon(Icons.chevron_right),
              onTap: busy
                  ? null
                  : () async {
                      final msg = await app.connectDrive();
                      if (context.mounted) _toast(context, msg);
                    },
            ),
          InfoRow(
            icon: Icons.backup_outlined,
            title: 'Back up now',
            subtitle: 'Runs on its own after every ride and every 6 hours',
            trailing: const Icon(Icons.chevron_right),
            onTap: busy
                ? null
                : () async {
                    final msg = await app.backupNow();
                    if (context.mounted) _toast(context, msg);
                  },
          ),
          if (d.folderUrl != null)
            InfoRow(
              icon: Icons.folder_open_outlined,
              title: 'Open the folder in Drive',
              subtitle: 'All rides, logs and the settings backup',
              trailing: const Icon(Icons.open_in_new, size: 20),
              onTap: () => app.phone.openUrl(d.folderUrl!),
            ),
          InfoRow(
            icon: Icons.settings_backup_restore,
            title: 'Restore from Drive',
            subtitle: 'For a new phone: settings, fuel, service and recent rides',
            trailing: const Icon(Icons.chevron_right),
            onTap: busy ? null : () => _confirmRestore(context),
          ),
          InfoRow(
            icon: Icons.link_off,
            color: AppColors.textMuted,
            title: 'Disconnect',
            subtitle: 'Stops backups; files already in Drive stay',
            onTap: busy ? null : () => _confirmDisconnect(context),
          ),
        ]),
      ],
    );
  }

  Future<void> _confirmRestore(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Restore from Drive?'),
        content: const Text('Settings, odometer, fuel log and service history on this phone are '
            'replaced by the copy in Drive. Rides on this phone are kept.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Restore')),
        ],
      ),
    );
    if (ok != true) return;
    final msg = await app.restoreFromDrive();
    if (context.mounted) _toast(context, msg);
  }

  Future<void> _confirmDisconnect(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Disconnect Google Drive?'),
        content: const Text('Backups stop and rides stay on the phone from now on. Nothing in '
            'Drive is deleted. To remove the app\'s access fully, go to your Google Account → '
            'Security → Third-party connections.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Disconnect')),
        ],
      ),
    );
    if (ok == true) await app.disconnectDrive();
  }
}
