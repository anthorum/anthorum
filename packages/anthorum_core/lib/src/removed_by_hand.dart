// The files a person deleted on purpose, many at once. Sync refuses to delete
// a large part of a vault, because a broken listing looks the same. This list
// lets it tell the two apart: it names each file, by fingerprints, with the
// text it had, so it excuses that deletion and no other. A line counts for 60
// days, and no longer once its file is here again.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'nfc.dart';
import 'storage.dart';
import 'write_turns.dart';

/// One file per device, so two devices never write the same one.
const removedByHandDir = '_system/removed';

/// Names this device's list, for sync, which does not know the device.
const _mine = '.anthorum/removed_by_hand';

/// The vaults in which files are being deleted now: their lines come first, so
/// the files are still here.
final removingIn = <Object>{};

/// How long a line counts. A device that syncs later brings the files back.
const _counts = Duration(days: 60);

String _file(String device) =>
    '$removedByHandDir/${device.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '-')}'
    '.jsonl';

String _fingerprint(String path) =>
    sha256.convert(utf8.encode(nfcPath(path))).toString();

/// What stands in the list for [path] with the content [hash].
String removedKey(String path, String hash) => '${_fingerprint(path)}:$hash';

/// The keys of one list file that still count, each with when it was written.
Map<String, DateTime> _parse(String text, DateTime now) {
  final keys = <String, DateTime>{};
  for (final line in const LineSplitter().convert(text)) {
    final parts = line.trim().split(' ');
    final at = parts.length == 2 ? DateTime.tryParse(parts[1]) : null;
    if (at == null || !parts[0].contains(':')) continue;
    // A date to come is a wrong clock, and would count for longer.
    if (now.difference(at) > _counts ||
        at.difference(now) > const Duration(days: 1)) {
      continue;
    }
    keys[parts[0]] = at;
  }
  return keys;
}

String _text(Map<String, DateTime> keys) => [
  for (final MapEntry(key: key, value: at) in keys.entries)
    '$key ${at.toUtc().toIso8601String()}\n',
].join();

/// The keys of one list file.
Set<String> parseRemoved(String text, {DateTime? now}) =>
    _parse(text, now ?? DateTime.now()).keys.toSet();

/// Every key of every device.
Future<Set<String>> readRemoved(VaultStorage storage, {DateTime? now}) async =>
    {
      if (await storage.exists(removedByHandDir))
        for (final entry in await storage.list(path: removedByHandDir))
          if (!entry.isDirectory && entry.path.endsWith('.jsonl'))
            ...parseRemoved(await storage.readText(entry.path), now: now),
    };

/// The device whose list this copy of the vault keeps; null before its first.
/// For a program that has no device of its own, such as the command line.
Future<String?> removedByHandDevice(VaultStorage storage) async {
  if (!await storage.exists(_mine)) return null;
  final path = (await storage.readText(_mine)).trim();
  return path.startsWith('$removedByHandDir/') && path.endsWith('.jsonl')
      ? path.substring(removedByHandDir.length + 1, path.length - 6)
      : null;
}

/// Says that [device] is about to delete [files], by path with their hashes.
Future<void> recordRemoved(
  VaultStorage storage,
  String device,
  Map<String, String> files, {
  DateTime? now,
}) async {
  final path = _file(device);
  await storage.createDirectory(removedByHandDir);
  await storage.writeText(_mine, path);
  final at = now ?? DateTime.now();
  await inWriteTurn(
    storage,
    path,
    () => storage.appendBytes(
      path,
      utf8.encode(
        _text({
          for (final MapEntry(key: file, value: hash) in files.entries)
            removedKey(file, hash): at,
        }),
      ),
    ),
  );
}

/// Takes [files] out of the list of [device] again: they are back.
Future<void> forgetRemoved(
  VaultStorage storage,
  String device,
  Map<String, String> files,
) => _drop(storage, _file(device), files);

/// Before a sync: takes [here], the files of this vault with their hashes, out
/// of this device's list. A file that came back by another way than Undo must
/// not be excused when it is missing again. The listing behind [here] can be
/// minutes old, so a file deleted since then keeps its line. Gives the list's
/// path when it changed.
Future<String?> forgetReturned(
  VaultStorage storage,
  Map<String, String> Function() here,
) async {
  if (removingIn.contains(storage.syncIdentity) ||
      !await storage.exists(_mine)) {
    return null;
  }
  final path = (await storage.readText(_mine)).trim();
  if (!path.startsWith('$removedByHandDir/')) return null;
  return await _drop(storage, path, null, here) ? path : null;
}

Future<bool> _drop(
  VaultStorage storage,
  String path,
  Map<String, String>? files, [
  Map<String, String> Function()? here,
]) => inWriteTurn(storage, path, () async {
  if (!await storage.exists(path)) return false;
  final before = await storage.readText(path);
  if (before.isEmpty) return false;
  final keys = _parse(before, DateTime.now());
  if (keys.isNotEmpty) {
    for (final MapEntry(key: file, value: hash) in (files ?? here!()).entries) {
      final key = removedKey(file, hash);
      if (!keys.containsKey(key)) continue;
      if (files == null && !await storage.exists(file)) continue;
      keys.remove(key);
    }
  }
  final after = _text(keys);
  if (after == before) return false;
  await storage.writeText(path, after);
  return true;
});
