import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/error_text.dart';
import '../vault_facts.dart';
import '../vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';

// Frame: vaults_sheet
class VaultsSheet extends StatelessWidget {
  const VaultsSheet({
    super.key,
    required this.vaults,
    required this.activeVaultId,
    required this.onAddVault,
    required this.onVault,
    required this.onAbout,
    this.onOpenSharedFile,
    this.onScan,
    this.onOpenSample,
    this.onDashboard,
  });

  final List<VaultFacts> vaults;
  final String? activeVaultId;
  final VoidCallback onAddVault;

  /// Opens one vault.
  final ValueChanged<VaultEntry> onVault;

  /// Opens the page with everything about one vault.
  final ValueChanged<VaultEntry> onAbout;

  /// Opens a `.anthorumshare` someone sent (docs/sharing.md); null hides it.
  final VoidCallback? onOpenSharedFile;

  /// Adds the box whose code another device shows; null hides it.
  final VoidCallback? onScan;

  /// Opens the sample vault that shows what the app can do; null hides it.
  final VoidCallback? onOpenSample;

  /// Opens Boxes and devices on the boxes; null hides it.
  final VoidCallback? onDashboard;

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'Boxes',
    children: [
      for (final vault in vaults)
        AppTile(
          icon: vault.others.isEmpty && vault.share == null
              ? AppIcons.folder
              : Icons.folder_shared_outlined,
          title: vault.entry.name,
          subtitle: [
            if (vault.entry.id == activeVaultId) 'Open now',
            vault.line(_device(context)),
          ].join(' · '),
          selected: vault.entry.id == activeVaultId,
          trailing: IconButton(
            icon: const Icon(Icons.info_outline),
            tooltip: 'About ${vault.entry.name}',
            onPressed: () {
              Navigator.pop(context);
              onAbout(vault.entry);
            },
          ),
          onTap: () {
            Navigator.pop(context);
            onVault(vault.entry);
          },
        ),
      if (onDashboard != null)
        // Surface: settingsSync
        AppTile(
          icon: AppIcons.syncManaged,
          title: 'Boxes and devices',
          subtitle: 'Where each box is and who has it',
          onTap: () {
            Navigator.pop(context);
            onDashboard!();
          },
        ),
      // Surface: moreVaults
      AppTile(
        icon: AppIcons.folderAdd,
        title: 'New box',
        subtitle: 'Only yours until you share it',
        onTap: () {
          Navigator.pop(context);
          onAddVault();
        },
      ),
      if (onScan != null)
        // Surface: vaultsScan
        AppTile(
          icon: Icons.qr_code_scanner,
          title: 'Scan a code',
          subtitle: 'Add a box from another device or person',
          onTap: () {
            Navigator.pop(context);
            onScan!();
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
