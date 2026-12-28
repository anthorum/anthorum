import 'dart:io';
import 'dart:isolate';

import 'package:anthorum_ui/vault_storage.dart';

/// Deletes those of [pictures] (vault paths) that no page and no board names
/// any more, and returns them.
///
/// Reads the text of every page; [shown] says what unsaved text names: the index knows `tylog.attachment` calls and
/// `pictures` fields, not a plain `#image("…")`. A name counts wherever it
/// stands, also in a comment, and a page that can't be read keeps them all.
Future<List<String>> deleteUnusedPictures(
  VaultStorage storage,
  Set<String> pictures, {
  bool Function() stillWanted = _always,
  bool Function(String path) shown = _never,
}) async {
  final began = DateTime.now();
  // A vault folder of this device is read on another isolate: every page of a
  // big vault is too much for the one that draws.
  final (main, mounts) = switch (storage) {
    CompositeVaultStorage() => (storage.main, storage.mounts.values),
    _ => (storage, const <VaultStorage>[]),
  };
  Set<String>? left = {...pictures};
  for (final part in [main, ...mounts]) {
    if (left == null || left.isEmpty || !stillWanted()) return const [];
    left = part.runtimeType == LocalVaultStorage
        ? await _searchApart(part.syncIdentity as String, left)
        : await _unnamed(part, left, stillWanted);
  }
  // Again the pages written while the others were read. File times can be
  // whole seconds.
  final since = began.subtract(const Duration(seconds: 2));
  for (final part in [main, ...mounts]) {
    if (left == null || left.isEmpty) return const [];
    left = await _unnamed(part, left, stillWanted, since: since);
  }
  if (left == null) return const [];
  final deleted = <String>[];
  for (final path in left) {
    if (!stillWanted()) break;
    if (shown(path)) continue;
    if (!await storage.exists(path)) continue;
    await storage.delete(path);
    deleted.add(path);
  }
  return deleted;
}

/// Those of [files] that no page or board outside [except] names; none when
/// that can't be told. A name with its ending counts, so `1.png` is not found
/// in every number.
Future<List<String>> unnamedFiles(
  VaultStorage storage,
  Set<String> files, {
  Set<String> except = const {},
}) async {
  final (main, mounts) = switch (storage) {
    CompositeVaultStorage() => (storage.main, storage.mounts.values),
    _ => (storage, const <VaultStorage>[]),
  };
  Set<String>? left = {...files};
  for (final part in [main, ...mounts]) {
    if (left == null || left.isEmpty) break;
    left = part.runtimeType == LocalVaultStorage
        ? await _searchApart(
            part.syncIdentity as String,
            left,
            except: except,
            whole: true,
          )
        : await _unnamed(part, left, _always, except: except, whole: true);
  }
  return [...?left];
}

/// Top level, so that the closure carries only what it needs.
Future<Set<String>?> _searchApart(
  String root,
  Set<String> pictures, {
  Set<String> except = const {},
  bool whole = false,
}) => Isolate.run(
  () => _unnamed(
    LocalVaultStorage(Directory(root)),
    pictures,
    _always,
    except: except,
    whole: whole,
  ),
);

/// Those of [pictures] that no page of [storage] names; null when that can't
/// be told.
Future<Set<String>?> _unnamed(
  VaultStorage storage,
  Set<String> pictures,
  bool Function() stillWanted, {
  DateTime? since,
  Set<String> except = const {},
  bool whole = false,
}) async {
  String name(String path) => whole
      ? path.split('/').last
      : path.split('/').last.replaceFirst(RegExp(r'\.[^.]*$'), '');
  final left = {...pictures};
  for (final entry in await storage.list(recursive: true)) {
    if (left.isEmpty || !stillWanted()) return null;
    if (entry.isDirectory || !_canName(entry.path)) continue;
    if (except.contains(entry.path)) continue;
    if (since != null && (entry.modified?.isBefore(since) ?? false)) continue;
    final String text;
    try {
      text = await storage.readText(entry.path);
    } catch (_) {
      if (!await storage.exists(entry.path)) continue;
      return null;
    }
    left.removeWhere(
      (path) =>
          text.contains(name(path)) ||
          whole && text.contains(Uri.encodeComponent(name(path))),
    );
  }
  return left;
}

bool _always() => true;

bool _never(String path) => false;

bool _canName(String path) =>
    !path.startsWith('.') &&
    !path.startsWith('_index/') &&
    (path.endsWith('.typ') ||
        path.endsWith('.md') ||
        path.endsWith('.board.json'));
