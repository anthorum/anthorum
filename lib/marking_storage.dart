import 'dart:typed_data';

import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/write_turns.dart';

/// [inner], telling [onWrite] every path of the vault that is written or
/// deleted through it. Screens that write files themselves (boards) get this
/// one ([Vault.markedStorage]), so none of them has to remember to tell sync.
class MarkingVaultStorage extends VaultStorage implements SameVaultStorage {
  MarkingVaultStorage(this.inner, this.onWrite);

  @override
  final VaultStorage inner;
  final void Function(String path) onWrite;

  void _wrote(String path) {
    // Device files (kept copies, indexes) never sync.
    if (!path.startsWith('.')) onWrite(path);
  }

  @override
  Object get syncIdentity => inner.syncIdentity;
  @override
  Future<bool> exists(String path) => inner.exists(path);
  @override
  Future<bool> existsNow(String path) => inner.existsNow(path);
  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) => inner.list(path: path, recursive: recursive);
  @override
  Future<List<VaultStorageEntry>> listNow({
    String path = '',
    bool recursive = false,
  }) => inner.listNow(path: path, recursive: recursive);
  @override
  Future<VaultStorageEntry?> stat(String path) => inner.stat(path);
  @override
  Future<Uint8List> readBytes(String path) => inner.readBytes(path);
  @override
  Future<Uint8List> readBytesNow(String path) => inner.readBytesNow(path);
  @override
  Future<List<Uint8List>> readMany(List<String> paths) => inner.readMany(paths);
  @override
  Stream<List<int>>? openRead(String path, [int? start, int? end]) =>
      inner.openRead(path, start, end);
  @override
  Future<String> hash(String path) => inner.hash(path);
  @override
  Future<void> createDirectory(String path) => inner.createDirectory(path);
  @override
  Future<void> deleteEmptyDirectory(String path) =>
      inner.deleteEmptyDirectory(path);

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    await inner.writeBytes(path, bytes);
    _wrote(path);
  }

  @override
  Future<void> appendBytes(String path, List<int> bytes) async {
    await inner.appendBytes(path, bytes);
    _wrote(path);
  }

  @override
  Future<void> delete(String path) async {
    await inner.delete(path);
    _wrote(path);
  }

  @override
  Future<bool> renameFile(String from, String to) async {
    if (!await inner.renameFile(from, to)) return false;
    _wrote(from);
    _wrote(to);
    return true;
  }
}
