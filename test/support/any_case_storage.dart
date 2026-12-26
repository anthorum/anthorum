import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_ui/vault_storage.dart';

/// A disk where `Page.typ` and `page.typ` are one file, as on a Mac, on
/// Windows and in an Android shared folder.
class AnyCaseStorage extends LocalVaultStorage {
  AnyCaseStorage(super.root, {this.writeRespells = false, this.renames = true});

  /// Whether replacing a file gives it the spelling of the write.
  final bool writeRespells;

  /// Whether the disk takes a rename in place.
  final bool renames;

  /// The spelling on disk of [path], or [path] itself when it is not there.
  Future<String> _actual(String path) async {
    if (path.isEmpty || await super.exists(path)) return path;
    final slash = path.lastIndexOf('/');
    final folder = slash < 0 ? '' : await _actual(path.substring(0, slash));
    final wanted =
        (folder.isEmpty ? '' : '$folder/') + path.substring(slash + 1);
    for (final entry in await super.list(path: folder)) {
      if (entry.path.toLowerCase() == wanted.toLowerCase()) return entry.path;
    }
    return wanted;
  }

  @override
  Future<bool> exists(String path) async => super.exists(await _actual(path));
  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final entry = await super.stat(await _actual(path));
    return entry == null
        ? null
        : VaultStorageEntry(
            path: path,
            isDirectory: entry.isDirectory,
            size: entry.size,
            modified: entry.modified,
          );
  }

  @override
  Future<Uint8List> readBytes(String path) async =>
      super.readBytes(await _actual(path));
  @override
  Stream<List<int>> openRead(String path, [int? start, int? end]) async* {
    yield* super.openRead(await _actual(path), start, end);
  }

  @override
  Future<String> hash(String path) async => super.hash(await _actual(path));
  @override
  Future<void> createDirectory(String path) async =>
      super.createDirectory(await _actual(path));
  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    final actual = await _actual(path);
    if (!writeRespells || actual == path || !await super.exists(actual)) {
      return super.writeBytes(actual, bytes);
    }
    await super.delete(actual);
    await super.writeBytes(path, bytes);
  }

  @override
  Future<bool> renameFile(String from, String to) async =>
      renames && await super.renameFile(await _actual(from), to);
  @override
  Future<void> delete(String path) async => super.delete(await _actual(path));
}

/// The names in [folder] as the disk spells them.
List<String> namesIn(Directory root, String folder) => [
  for (final file in Directory('${root.path}/$folder').listSync())
    file.uri.pathSegments.last,
]..sort();
