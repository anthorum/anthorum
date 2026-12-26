import 'dart:typed_data';

import 'package:anthorum_ui/vault_storage.dart';

/// Fails on every read that waits in the queue: only the "now" calls work.
class PriorityOnlyStorage extends LocalVaultStorage {
  PriorityOnlyStorage(super.root);

  @override
  Future<bool> exists(String path) => throw StateError('Queued exists');

  @override
  Future<String> readText(String path) => throw StateError('Queued readText');

  @override
  Future<Uint8List> readBytes(String path) => throw StateError('Queued read');

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) => throw StateError('Queued list');

  @override
  Future<bool> existsNow(String path) => super.exists(path);

  @override
  Future<Uint8List> readBytesNow(String path) => super.readBytes(path);

  @override
  Future<List<VaultStorageEntry>> listNow({
    String path = '',
    bool recursive = false,
  }) => super.list(path: path, recursive: recursive);
}
