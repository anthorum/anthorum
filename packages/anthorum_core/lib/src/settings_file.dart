import 'dart:convert';
import 'dart:io';

import 'storage.dart';

/// A settings file that is there but can't be used: broken, or written by a
/// newer version. Nothing is written over it, since the next save would lose
/// everything in it on every device. [startAgain] is the way out.
class UnreadableSettings implements Exception {
  const UnreadableSettings(this.storage, this.path, {this.newer = false});

  final VaultStorage storage;
  final String path;

  /// Written by a newer version: updating the app reads it.
  final bool newer;

  /// Moves the file to a copy beside it, so that the next save makes a new
  /// one. Returns the copy's path.
  Future<String> startAgain() async {
    final copy = '$path.corrupt-${tempFileStamp()}';
    await storage.writeBytes(copy, await storage.readBytes(path));
    await storage.delete(path);
    return copy;
  }

  @override
  String toString() => newer
      ? '$path is from a newer version. Update this app first. '
            'The file stays as it is.'
      : '$path is damaged. Nothing was saved and the file stays as it is.';
}

/// The JSON in the settings file [path], or null when there is no file.
/// Throws [UnreadableSettings] when it is not JSON; a read error propagates.
/// Every reader that later saves the file goes through here (or
/// [readSettingsMap]): "can't read it" must never look like "nothing there".
/// With [now] the read skips a shared queue ([VaultStorage.readBytesNow]).
Future<Object?> readSettingsJson(
  VaultStorage storage,
  String path, {
  bool now = false,
}) async {
  if (!await (now ? storage.existsNow(path) : storage.exists(path))) {
    return null;
  }
  try {
    final data = jsonDecode(
      now
          ? utf8.decode(await storage.readBytesNow(path))
          : await storage.readText(path),
    );
    if (data != null) return data;
  } on FormatException {
    // Told below.
  }
  throw UnreadableSettings(storage, path);
}

/// [readSettingsJson] for a file that holds one object. With [schema], a file
/// of another schema is refused too.
Future<Map<String, Object?>?> readSettingsMap(
  VaultStorage storage,
  String path, {
  int? schema,
  bool now = false,
}) async {
  final data = await readSettingsJson(storage, path, now: now);
  if (data == null) return null;
  if (data is! Map) throw UnreadableSettings(storage, path);
  final found = data['schema'];
  if (schema != null && found != schema) {
    throw UnreadableSettings(
      storage,
      path,
      newer: found is num && found > schema,
    );
  }
  return Map<String, Object?>.from(data);
}

/// Where an unreadable [file] outside a vault is kept: a name of its own
/// each time, so an earlier copy stays.
File corruptCopyOf(File file) =>
    File('${file.path}.corrupt-${tempFileStamp()}');
