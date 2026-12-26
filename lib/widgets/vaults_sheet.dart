import 'package:material_ui/material_ui.dart';

import '../ds/app_icons.dart';
import '../vault_registry.dart';
import '../ds/dialogs.dart';
import '../ds/app_sheet.dart';
import '../ds/app_tile.dart';

class VaultsSheet extends StatelessWidget {
  const VaultsSheet({
    super.key,
    required this.vaults,
    required this.activeVaultId,
    required this.onAddVault,
    required this.onSwitchVault,
    required this.onForgetVault,
    required this.onDeleteVault,
    this.onMoveToAppStorage,
    this.onOpenSharedFile,
    this.onNewGroupSpace,
    this.onOpenSample,
    this.sharedSubtitles = const {},
  });

  final List<VaultEntry> vaults;
  final String? activeVaultId;
  final VoidCallback onAddVault;
  final ValueChanged<VaultEntry> onSwitchVault;
  final ValueChanged<VaultEntry> onForgetVault;
  final ValueChanged<VaultEntry> onDeleteVault;
  final ValueChanged<VaultEntry>? onMoveToAppStorage;

  /// Opens a `.anthorumshare` someone sent (docs/sharing.md); null hides it.
  final VoidCallback? onOpenSharedFile;

  /// Starts a group space (docs/sharing.md, Group spaces); null hides it.
  final VoidCallback? onNewGroupSpace;

  /// Opens the sample vault that shows what the app can do; null hides it.
  final VoidCallback? onOpenSample;

  /// "Shared by … · read-only" for shared spaces, by vault id.
  final Map<String, String> sharedSubtitles;

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'Vaults',
    children: [
      for (final entry in vaults)
        AppTile(
          icon: entry.id == activeVaultId
              ? Icons.radio_button_checked
              : Icons.radio_button_off,
          title: entry.name,
          subtitle:
              sharedSubtitles[entry.id] ??
              (entry.storageKind == 'app-local'
                  ? 'App storage'
                  : friendlyVaultPath(entry.treeUri ?? entry.path)),
          singleLineSubtitle: true,
          onTap: entry.id == activeVaultId
              ? null
              : () {
                  Navigator.pop(context);
                  onSwitchVault(entry);
                },
          trailing: PopupMenuButton<String>(
            tooltip: 'Vault actions',
            onSelected: (action) {
              Navigator.pop(context);
              if (action == 'forget') onForgetVault(entry);
              if (action == 'delete') onDeleteVault(entry);
              if (action == 'move') onMoveToAppStorage?.call(entry);
            },
            itemBuilder: (context) {
              final errorColor = Theme.of(context).colorScheme.error;
              return [
                if (entry.storageKind == 'android-tree' &&
                    onMoveToAppStorage != null)
                  const PopupMenuItem(
                    value: 'move',
                    child: Text('Move to app storage'),
                  ),
                const PopupMenuItem(
                  value: 'forget',
                  child: Text('Disconnect (keep files)'),
                ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'delete',
                  child: Text(
                    'Delete permanently…',
                    style: TextStyle(color: errorColor),
                  ),
                ),
              ];
            },
          ),
        ),
      AppTile(
        icon: AppIcons.folderAdd,
        title: 'Add or create vault',
        subtitle: Theme.of(context).platform == TargetPlatform.android
            ? 'App storage or external folder'
            : 'Choose an existing or empty folder',
        onTap: () {
          Navigator.pop(context);
          onAddVault();
        },
      ),
      if (onNewGroupSpace != null)
        AppTile(
          icon: Icons.group_outlined,
          title: 'New group space',
          subtitle: 'A vault you edit together with classmates',
          onTap: () {
            Navigator.pop(context);
            onNewGroupSpace!();
          },
        ),
      if (onOpenSharedFile != null)
        AppTile(
          icon: Icons.file_open_outlined,
          title: 'Open shared file',
          subtitle: 'A share, review or group changes someone sent you',
          onTap: () {
            Navigator.pop(context);
            onOpenSharedFile!();
          },
        ),
      if (onOpenSample != null)
        AppTile(
          icon: Icons.explore_outlined,
          title: 'Open the tutorial',
          subtitle: 'Short lessons with made-up notes; yours stay as they are',
          onTap: () {
            Navigator.pop(context);
            onOpenSample!();
          },
        ),
    ],
  );
}

/// `content://…/tree/primary%3ADownload%2FTyLog` → `Internal storage/Download/TyLog`.
String friendlyVaultPath(String location) {
  if (!location.startsWith('content://')) return location;
  final tree = location.split('/tree/').last.split('/document/').first;
  final decoded = Uri.decodeComponent(tree);
  final colon = decoded.indexOf(':');
  if (colon < 0) return decoded;
  final volume = decoded.substring(0, colon);
  final rest = decoded.substring(colon + 1);
  if (volume == 'raw') {
    // Downloads provider: `raw:/storage/emulated/0/Download/X`.
    final trimmed = rest.replaceFirst(RegExp(r'^/storage/emulated/\d+/?'), '');
    return trimmed.isEmpty ? 'Internal storage' : 'Internal storage/$trimmed';
  }
  final root = volume == 'primary' ? 'Internal storage' : 'SD card';
  return rest.isEmpty ? root : '$root/$rest';
}

/// Asks what to do about [entry], which did not open because of [reason]:
/// the new vault beside it on a yes, null when nothing should change.
Future<VaultEntry?> askNewVault(
  BuildContext context,
  VaultRegistry registry,
  VaultEntry entry,
  String reason,
) async =>
    await confirmNewVault(
      context,
      name: entry.name,
      path: entry.path,
      reason: reason,
    )
    ? registry.addBeside(entry)
    : null;
