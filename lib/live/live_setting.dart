import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart'
    show UnreadableSettings, readSettingsMap;

import 'package:anthorum_ui/vault_storage.dart';

/// Whether this device types together in [vault]'s notes (LV.3b). Kept with
/// the device's own bookkeeping, never synced: each device is turned on by
/// itself. Off until somebody turns it on.
const liveSettingPath = '.anthorum/live.json';

Future<bool> readLiveOn(VaultStorage vault) async {
  final local = await deviceLocalStorage(vault);
  try {
    return (await readSettingsMap(local, liveSettingPath))?['on'] == true;
  } on UnreadableSettings {
    return false;
  }
}

Future<void> writeLiveOn(VaultStorage vault, bool on) async {
  final local = await deviceLocalStorage(vault);
  await local.createDirectory('.anthorum');
  await local.writeText(liveSettingPath, jsonEncode({'on': on}));
}
