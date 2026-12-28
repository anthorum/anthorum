import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/desktop.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import '../settings_sheet.dart';
import '../../vault_registry.dart' show readableVaultLocation;
import 'folder_lock_page.dart';
import 'settings_page.dart';

// Frame: settings_sync_storage
/// Settings > Sync, its rows by what a person wants to do.
class SyncStoragePage extends StatefulWidget {
  const SyncStoragePage({super.key, required this.settings});
  final SettingsSheet settings;

  @override
  State<SyncStoragePage> createState() => _SyncStoragePageState();
}

class _SyncStoragePageState extends State<SyncStoragePage> {
  late Future<int>? _deleted = widget.settings.recentlyDeletedCount?.call();

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    final device = isDesktopTarget(Theme.of(context).platform)
        ? 'computer'
        : 'phone';
    return SettingsPage(
      title: 'Sync',
      children: [
        Padding(
          padding: const EdgeInsets.all(kSpace8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Kept on this $device',
                style: Theme.of(context).textTheme.bodyLarge,
              ),
              // A phone's own storage has no place a person could open.
              if (isDesktopTarget(Theme.of(context).platform) ||
                  settings.vaultPath.startsWith('content://') ||
                  !settings.vaultPath.startsWith('/') ||
                  settings.vaultPath.startsWith('/storage/')) ...[
                const SizedBox(height: kSpace4),
                Text(readableVaultLocation(settings.vaultPath)),
              ],
            ],
          ),
        ),
        if (settings.onDevices != null)
          // Surface: settingsSync
          AppTile(
            icon: AppIcons.syncManaged,
            title: 'My other devices',
            subtitle: 'Connect them with a code',
            onTap: settings.onDevices,
          ),
        if (settings.onShares != null)
          // Surface: shares
          AppTile(
            icon: Icons.share_outlined,
            title: 'Other people',
            subtitle: 'Send pages to family or a class',
            onTap: settings.onShares,
          ),
        // Surface: settingsSync
        AppTile(
          icon: AppIcons.sync,
          title: 'Backup',
          subtitle:
              'A copy on your Nextcloud server · ${settings.syncStatusSubtitle}',
          onTap: settings.onNextcloud,
        ),
        // Surface: moreVaults
        AppTile(
          icon: AppIcons.folder,
          title: 'Vaults',
          subtitle:
              '${settings.vaultCount} ${settings.vaultCount == 1 ? 'vault' : 'vaults'} · manage and switch',
          onTap: settings.onManageVaults,
        ),
        if (settings.folderLock)
          // Surface: settingsSync
          AppTile(
            icon: Icons.lock_outline,
            title: 'Lock and backup',
            subtitle: 'Anthorum password, encrypted backup',
            onTap: () => Navigator.push<void>(
              context,
              MaterialPageRoute(builder: (_) => const FolderLockPage()),
            ),
          ),
        if (settings.onRecentlyDeleted case final open?)
          FutureBuilder<int>(
            future: _deleted,
            builder: (context, count) => (count.data ?? 0) == 0
                ? const SizedBox.shrink()
                // Surface: settingsSync
                : AppTile(
                    icon: Icons.restore_from_trash_outlined,
                    title: 'Recently deleted',
                    count: count.data,
                    onTap: () async {
                      await open();
                      // What was put back there leaves the count.
                      if (!mounted) return;
                      setState(() {
                        _deleted = settings.recentlyDeletedCount?.call();
                      });
                    },
                  ),
          ),
      ],
    );
  }
}
