import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/error_text.dart';
import '../vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';

// Frame: vaults_sheet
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
              _where(context, entry, open: entry.id == activeVaultId),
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
                  // Surface: moreVaults
                  const PopupMenuItem(
                    value: 'move',
                    child: Text('Move to app storage'),
                  ),
                // Surface: moreVaults
                const PopupMenuItem(
                  value: 'forget',
                  child: Text('Disconnect (keep files)'),
                ),
                const PopupMenuDivider(),
                // Surface: moreVaults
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
      // Surface: moreVaults
      AppTile(
        icon: AppIcons.folderAdd,
        title: 'New vault',
        subtitle: 'Kept on this ${_device(context)}',
        onTap: () {
          Navigator.pop(context);
          onAddVault();
        },
      ),
      if (onNewGroupSpace != null)
        // Surface: vaultsGroupSpace
        AppTile(
          icon: Icons.group_outlined,
          title: 'New shared vault',
          subtitle: 'Pages you edit together with other people',
          onTap: () {
            Navigator.pop(context);
            onNewGroupSpace!();
          },
        ),
      if (onOpenSharedFile != null)
        // Surface: shares
        AppTile(
          icon: Icons.file_open_outlined,
          title: 'Open an invitation or a file someone sent',
          onTap: () {
            Navigator.pop(context);
            onOpenSharedFile!();
          },
        ),
      if (onOpenSample != null)
        // Surface: vaultsTutorial
        AppTile(
          icon: Icons.explore_outlined,
          title: 'Open the tutorial',
          subtitle: 'Short lessons with made-up pages; yours stay as they are',
          onTap: () {
            Navigator.pop(context);
            onOpenSample!();
          },
        ),
    ],
  );
}

String _device(BuildContext context) => switch (Theme.of(context).platform) {
  TargetPlatform.android || TargetPlatform.iOS => 'phone',
  _ => 'computer',
};

/// The line under a vault's name: where it is, and whether it is the open one.
String _where(BuildContext context, VaultEntry entry, {required bool open}) {
  final where = entry.storageKind == 'app-local'
      ? 'kept on this ${_device(context)}'
      : friendlyVaultPath(entry.treeUri ?? entry.path);
  return open
      ? 'Open now · $where'
      : entry.storageKind == 'app-local'
      ? 'Kept on this ${_device(context)}'
      : where;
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

/// Selects the registered [entry] and opens it with [open]. When its folder is
/// not there, asks first (see [askNewVault]): on no, nothing is selected or
/// opened and [refused] gets the reason.
Future<void> openRegisteredVault(
  BuildContext context,
  VaultRegistry registry,
  VaultEntry entry,
  Future<void> Function(VaultEntry entry) open, {
  void Function(String reason)? refused,
}) async {
  VaultEntry? next = entry;
  try {
    await registry.checkFolder(entry);
  } on StateError catch (error) {
    if (!context.mounted) return;
    try {
      next = await askNewVault(context, registry, entry, error.message);
    } on FileSystemException catch (e) {
      if (context.mounted) {
        showSnack(context, failedLine('Could not open the folder', e));
      }
      next = null;
    }
    if (next == null) {
      refused?.call('${entry.name} did not open: ${error.message}');
    }
  }
  if (next == null) return;
  await registry.select(next);
  await open(next);
}

/// Says what to pick, then opens the Android folder picker.
Future<AndroidTreeSelection?> requestAndroidVaultAccess(
  BuildContext context,
) async {
  final allowed = await showConfirmDialog(
    context,
    title: 'Choose the folder for your pages',
    message:
        'Android opens its folder picker next. Go to the folder with your '
        'pages, often inside your sync app\'s folder, then tap '
        '“Use this folder”. Anthorum sees only that folder.',
    confirmLabel: 'Choose folder',
    barrierDismissible: false,
  );
  if (!allowed || !context.mounted) return null;
  return AndroidTreeVaultStorage.pick();
}
