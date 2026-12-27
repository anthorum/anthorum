// The files a person deleted on purpose, many at once. Sync refuses to delete
// a large part of a vault, because a broken listing looks the same. This list
// lets it tell the two apart: it names each file, by fingerprints, with the
// text it had, so it excuses that deletion and no other.

import 'dart:convert';

import 'package:anthorum_core/storage.dart';
import 'package:crypto/crypto.dart';

/// One file per device, so two devices never write the same one.
const removedByHandDir = '_system/removed';

String _file(String device) =>
    '$removedByHandDir/${device.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '-')}'
    '.jsonl';

String _fingerprint(String path) =>
    sha256.convert(utf8.encode(path)).toString();

/// What stands in the list for [path] with the content [hash].
String removedKey(String path, String hash) => '${_fingerprint(path)}:$hash';

/// The keys of one list file.
Set<String> parseRemoved(String text) => {
  for (final line in const LineSplitter().convert(text))
    if (line.contains(':')) line.trim(),
};

/// Every key of every device.
Future<Set<String>> readRemoved(VaultStorage storage) async => {
  if (await storage.exists(removedByHandDir))
    for (final entry in await storage.list(path: removedByHandDir))
      if (!entry.isDirectory && entry.path.endsWith('.jsonl'))
        ...parseRemoved(await storage.readText(entry.path)),
};

/// Says that [device] is about to delete [files], by path with their bytes.
Future<void> recordRemoved(
  VaultStorage storage,
  String device,
  Map<String, List<int>> files,
) async {
  await storage.createDirectory(removedByHandDir);
  await storage.appendBytes(
    _file(device),
    utf8.encode(
      [
        for (final MapEntry(key: path, value: bytes) in files.entries)
          '${removedKey(path, '${sha256.convert(bytes)}')}\n',
      ].join(),
    ),
  );
}

/// Takes [files] out of the list of [device] again: they are back.
Future<void> forgetRemoved(
  VaultStorage storage,
  String device,
  Map<String, List<int>> files,
) async {
  final path = _file(device);
  if (!await storage.exists(path)) return;
  final gone = {
    for (final MapEntry(key: file, value: bytes) in files.entries)
      removedKey(file, '${sha256.convert(bytes)}'),
  };
  final left = parseRemoved(await storage.readText(path)).difference(gone);
  await storage.writeText(path, [for (final key in left) '$key\n'].join());
}
