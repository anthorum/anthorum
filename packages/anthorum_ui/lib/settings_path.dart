import 'dart:typed_data';

import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/write_turns.dart';

String localSettingsPath(String sharedPath) =>
    sharedPath.replaceFirst(RegExp(r'\.json$'), '.local.json');

Future<String> settingsPathFor(VaultStorage storage, String sharedPath) async {
  final localPath = localSettingsPath(sharedPath);
  return await storage.existsNow(localPath) ? localPath : sharedPath;
}

/// Runs [change] with the file that holds the settings now, in one turn with
/// the switch to "This device only": a saver that chose its file before
/// waiting could write the one that is no longer used.
Future<T> inSettingsTurn<T>(
  VaultStorage storage,
  String sharedPath,
  Future<T> Function(String path) change,
) => inWriteTurn(
  storage,
  sharedPath,
  () async => change(await settingsPathFor(storage, sharedPath)),
);

/// Copy whole files, preserving unknown keys and the shared copy when enabled.
Future<void> setSettingsDeviceOnly(
  VaultStorage storage,
  String sharedPath,
  bool enabled,
) {
  final localPath = localSettingsPath(sharedPath);
  // A setting saved in between would go with the file it was written to.
  return inWriteTurn(
    storage,
    sharedPath,
    () => _setDeviceOnly(storage, sharedPath, localPath, enabled),
  );
}

Future<void> _setDeviceOnly(
  VaultStorage storage,
  String sharedPath,
  String localPath,
  bool enabled,
) async {
  final activePath = await settingsPathFor(storage, sharedPath);
  if ((activePath == localPath) == enabled) return;
  final bytes = await storage.existsNow(activePath)
      ? await storage.readBytesNow(activePath)
      : Uint8List.fromList('{}'.codeUnits);
  await storage.createDirectory('_system/settings');
  await storage.writeBytes(enabled ? localPath : sharedPath, bytes);
  if (!enabled) await storage.delete(localPath);
}
