import 'package:anthorum_ui/vault_storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// Files in memory, for a widget that reads and writes a few by name.
class MemStorage extends Fake implements VaultStorage {
  @override
  Object get syncIdentity => this;

  final files = <String, String>{};
  @override
  Future<bool> exists(String path) async => files.containsKey(path);
  @override
  Future<String> readText(String path) async => files[path]!;
  @override
  Future<void> createDirectory(String path) async {}
  @override
  Future<void> writeText(String path, String value) async =>
      files[path] = value;
}
