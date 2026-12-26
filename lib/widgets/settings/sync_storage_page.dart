import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import '../settings_sheet.dart';
import '../../vault_registry.dart' show readableVaultLocation;
import 'folder_lock_page.dart';
import 'scope_note.dart';
import 'settings_page.dart';

class SyncStoragePage extends StatelessWidget {
  const SyncStoragePage({super.key, required this.settings});
  final SettingsSheet settings;
  @override
  Widget build(BuildContext context) => SettingsPage(
    title: 'Sync',
    children: [
      Padding(
        padding: const EdgeInsets.all(kSpace8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Local folder', style: Theme.of(context).textTheme.bodyLarge),
            const ScopeNote('This device'),
            const SizedBox(height: kSpace4),
            Text(readableVaultLocation(settings.vaultPath)),
          ],
        ),
      ),
      AppTile(
        icon: AppIcons.folder,
        title: 'Vaults',
        subtitle:
            '${settings.vaultCount} ${settings.vaultCount == 1 ? 'vault' : 'vaults'} · manage and switch',
        onTap: settings.onManageVaults,
      ),
      AppTile(
        icon: AppIcons.sync,
        title: 'This vault',
        subtitle: settings.syncStatusSubtitle,
        onTap: settings.onNextcloud,
      ),
      if (settings.onDevices != null)
        AppTile(
          icon: AppIcons.syncManaged,
          title: 'Devices',
          subtitle: 'Sync directly with your other devices',
          onTap: settings.onDevices,
        ),
      if (settings.folderLock)
        AppTile(
          icon: Icons.lock_outline,
          title: 'Lock and backup',
          subtitle: 'Anthorum password, encrypted backup',
          onTap: () => Navigator.push<void>(
            context,
            MaterialPageRoute(builder: (_) => const FolderLockPage()),
          ),
        ),
      if (settings.onShares != null)
        AppTile(
          icon: Icons.share_outlined,
          title: 'Shares',
          subtitle: 'Send pages to family or a class',
          onTap: settings.onShares,
        ),
    ],
  );
}
