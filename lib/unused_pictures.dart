import 'dart:io';
import 'dart:isolate';

import 'package:anthorum_ui/vault_storage.dart';

/// Deletes those of [pictures] (vault paths) that no page and no board names
/// any more, and returns them.
///
/// Reads the text of every page: the index knows `tylog.attachment` calls and
/// `pictures` fields, not a plain `#image("…")`. A name counts wherever it
/// stands, also in a comment, and a page that can't be read keeps them all.
Future<List<String>> deleteUnusedPictures(
  VaultStorage storage,
  Set<String> pictures, {
  bool Function() stillWanted = _always,
}) async {
  // A vault folder of this device is read on another isolate: every page of a
  // big vault is too much for the one that draws.
  final (main, mounts) = switch (storage) {
    CompositeVaultStorage() => (storage.main, storage.mounts.values),
    _ => (storage, const <VaultStorage>[]),
  };
  Set<String>? left = {...pictures};
  if (main.runtimeType == LocalVaultStorage) {
    final root = main.syncIdentity as String;
    left = await _searchApart(root, left);
    for (final mount in mounts) {
      if (left == null || left.isEmpty || !stillWanted()) return const [];
      left = await _unnamed(mount, left, stillWanted);
    }
  } else {
    left = await _unnamed(storage, left, stillWanted);
  }
  if (left == null) return const [];
  final deleted = <String>[];
  for (final path in left) {
    if (!stillWanted()) break;
    if (!await storage.exists(path)) continue;
    await storage.delete(path);
    deleted.add(path);
  }
  return deleted;
}

/// Top level, so that the closure carries only what it needs.
Future<Set<String>?> _searchApart(String root, Set<String> pictures) =>
    Isolate.run(
      () => _unnamed(LocalVaultStorage(Directory(root)), pictures, _always),
    );

/// Those of [pictures] that no page of [storage] names; null when that can't
/// be told.
Future<Set<String>?> _unnamed(
  VaultStorage storage,
  Set<String> pictures,
  bool Function() stillWanted,
) async {
  String name(String path) =>
      path.split('/').last.replaceFirst(RegExp(r'\.[^.]*$'), '');
  final left = {...pictures};
  for (final entry in await storage.list(recursive: true)) {
    if (left.isEmpty || !stillWanted()) return null;
    if (entry.isDirectory || !_canName(entry.path)) continue;
    final String text;
    try {
      text = await storage.readText(entry.path);
    } catch (_) {
      if (!await storage.exists(entry.path)) continue;
      return null;
    }
    left.removeWhere((path) => text.contains(name(path)));
  }
  return left;
}

bool _always() => true;

bool _canName(String path) =>
    !path.startsWith('.') &&
    !path.startsWith('_index/') &&
    (path.endsWith('.typ') ||
        path.endsWith('.md') ||
        path.endsWith('.board.json'));
