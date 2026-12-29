import 'dart:io';
import 'dart:isolate';

import 'storage.dart';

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
        ? await searchNamedApart(
            part.syncIdentity as String,
            left,
            except: except,
            whole: true,
          )
        : await leftUnnamed(part, left, _always, except: except, whole: true);
  }
  return [...?left];
}

/// [leftUnnamed] for a vault folder of this device, on another isolate.
/// Top level, so that the closure carries only what it needs.
Future<Set<String>?> searchNamedApart(
  String root,
  Set<String> pictures, {
  Set<String> except = const {},
  bool whole = false,
}) => Isolate.run(
  () => leftUnnamed(
    LocalVaultStorage(Directory(root)),
    pictures,
    _always,
    except: except,
    whole: whole,
  ),
);

/// Those of [pictures] that no page of [storage] names; null when that can't
/// be told.
Future<Set<String>?> leftUnnamed(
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
    } on Exception catch (_) {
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

bool _canName(String path) =>
    !path.startsWith('.') &&
    !path.startsWith('_index/') &&
    (path.endsWith('.typ') ||
        path.endsWith('.md') ||
        path.endsWith('.board.json'));
