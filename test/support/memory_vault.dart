import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_ui/vault_storage.dart';
import 'package:crypto/crypto.dart';

/// A whole vault in memory: folders, sizes, hashes.
class MemoryVault extends VaultStorage {
  final Map<String, Uint8List> files = {};

  /// Paths written, so a test can assert a write did *not* happen.
  final writes = <String>[];

  /// Refuses every write, as a full disk does.
  bool full = false;

  /// Refuses to write notes; other files go through.
  bool failNotes = false;

  /// The one page it refuses to write.
  String? refused;

  /// How often a file was read.
  int readBytesCalls = 0;

  /// What was appended to each file.
  final appended = <String, List<String>>{};

  final Set<String> directories = {''};

  @override
  Future<void> createDirectory(String path) async {
    if (path.isEmpty) return;
    final parts = path.split('/');
    for (var i = 1; i <= parts.length; i++) {
      directories.add(parts.take(i).join('/'));
    }
  }

  @override
  Future<void> delete(String path) async {
    files.removeWhere((key, _) => key == path || key.startsWith('$path/'));
    directories.removeWhere((key) => key == path || key.startsWith('$path/'));
  }

  @override
  Future<bool> exists(String path) async =>
      files.containsKey(path) ||
      directories.contains(path) ||
      files.keys.any((key) => key.startsWith('$path/'));

  @override
  Future<String> hash(String path) async =>
      sha256.convert(files[path]!).toString();

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    final prefix = path.isEmpty ? '' : '$path/';
    bool included(String candidate) {
      if (!candidate.startsWith(prefix) || candidate == path) return false;
      return recursive || !candidate.substring(prefix.length).contains('/');
    }

    return [
      for (final directory in directories)
        if (included(directory))
          VaultStorageEntry(path: directory, isDirectory: true),
      for (final entry in files.entries)
        if (included(entry.key))
          VaultStorageEntry(
            path: entry.key,
            isDirectory: false,
            size: entry.value.length,
            modified: DateTime.utc(2026, 7, 14),
          ),
    ];
  }

  @override
  Future<Uint8List> readBytes(String path) async {
    readBytesCalls++;
    return files[path] ??
        (throw FileSystemException('No such file in the test vault', path));
  }

  @override
  Future<void> appendBytes(String path, List<int> bytes) async {
    appended.putIfAbsent(path, () => []).add(utf8.decode(bytes));
    await super.appendBytes(path, bytes);
  }

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final bytes = files[path];
    if (bytes != null) {
      return VaultStorageEntry(
        path: path,
        isDirectory: false,
        size: bytes.length,
        modified: DateTime.utc(2026, 7, 14),
      );
    }
    return directories.contains(path)
        ? VaultStorageEntry(path: path, isDirectory: true)
        : null;
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (full) throw const FileSystemException('No space left on device');
    if (path == refused || failNotes && path.endsWith('.typ')) {
      throw const FileSystemException('injected write failure');
    }
    writes.add(path);
    final slash = path.lastIndexOf('/');
    if (slash > 0) await createDirectory(path.substring(0, slash));
    files[path] = Uint8List.fromList(bytes);
  }
}

/// [MemoryVault] whose list waits for [hold].
class SlowScanVault extends MemoryVault {
  Completer<void>? hold;

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    final gate = hold;
    if (gate != null) await gate.future;
    return super.list(path: path, recursive: recursive);
  }
}
