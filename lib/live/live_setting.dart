import 'dart:convert';

import '../vault_storage.dart';

/// Whether this device types together in [vault]'s notes (LV.3b). Kept with
/// the device's own bookkeeping, never synced: each device is turned on by
/// itself. Off until somebody turns it on.
const liveSettingPath = '.anthorum/live.json';

Future<bool> readLiveOn(VaultStorage vault) async {
  final local = await deviceLocalStorage(vault);
  try {
    if (!await local.exists(liveSettingPath)) return false;
    final json = jsonDecode(await local.readText(liveSettingPath));
    return json is Map && json['on'] == true;
  } on FormatException {
    return false;
  }
}

Future<void> writeLiveOn(VaultStorage vault, bool on) async {
  final local = await deviceLocalStorage(vault);
  await local.createDirectory('.anthorum');
  await local.writeText(liveSettingPath, jsonEncode({'on': on}));
}
