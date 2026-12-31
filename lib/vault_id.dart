// Feature: p2p
/// The id a vault keeps on every device it syncs to. The registry's id is
/// local to one device, and two vaults can have one name.
library;

import 'dart:convert';
import 'dart:math';

import 'package:anthorum_ui/vault_storage.dart';

/// Synced. When two devices make it at the same time, the smaller id stays.
const vaultIdPath = '_system/settings/vault-id.json';

/// Null while the vault has none, or when the file is damaged.
Future<String?> readVaultId(VaultStorage storage) async {
  try {
    if (!await storage.exists(vaultIdPath)) return null;
    final json = jsonDecode(await storage.readText(vaultIdPath));
    final id = json is Map ? json['id'] : null;
    return id is String && id.isNotEmpty ? id : null;
  } on FormatException {
    return null;
  }
}

/// Gives the vault an id unless it has the file already.
Future<void> ensureVaultId(VaultStorage storage) async {
  if (await storage.exists(vaultIdPath)) return;
  final random = Random.secure();
  final id = [
    for (var i = 0; i < 16; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
  await storage.writeText(vaultIdPath, '${jsonEncode({'id': id})}\n');
}
