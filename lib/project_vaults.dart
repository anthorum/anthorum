// Feature: vaults
// The vaults of projects that were moved out of another one
// (packages/anthorum_core/lib/src/project_vault.dart): making one, and finding
// it on this device.

import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/project_vault.dart';
import 'package:anthorum_core/safe_file_name.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';

import 'vault.dart';
import 'vault_bin.dart';
import 'vault_registry.dart';

/// The vault of the project with the record [id]; null when this device does
/// not have it.
Future<VaultEntry?> findProjectVault(VaultRegistry registry, String id) async {
  for (final entry in registry.entries) {
    try {
      if (await projectVaultId(
            entry.storage,
          ).timeout(const Duration(seconds: 2)) ==
          id) {
        return entry;
      }
    } catch (error, stack) {
      // A disk that is not connected: the other vaults are still looked at.
      unawaited(AppLog.instance?.record('look for a project', error, stack));
    }
  }
  return null;
}

/// A new, empty vault called [name]: on a computer beside the folder of
/// [main], on a phone in the app's storage. Never a folder that is there, nor
/// the place of a vault in Recently deleted, which Undo needs.
Future<VaultEntry> makeProjectVault(
  VaultRegistry registry,
  VaultEntry main,
  String name,
) async {
  if (main.storageKind != 'local-path') return registry.createAppLocal(name);
  final parent = Directory(main.path).absolute.parent.path;
  final base = '$parent${Platform.pathSeparator}${safeNoteFileName(name)}';
  final bin = VaultBin.of(registry);
  var path = base;
  for (
    var n = 2;
    await FileSystemEntity.type(path) != FileSystemEntityType.notFound ||
        await bin.freePath(path) != path;
    n++
  ) {
    path = '$base $n';
  }
  await Vault(Directory(path)).ensureCreated();
  return registry.add(path);
}
