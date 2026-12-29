import 'package:anthorum_core/unnamed_files.dart';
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
        ? await searchNamedApart(part.syncIdentity as String, left)
        : await leftUnnamed(part, left, stillWanted);
  }
  // Again the pages written while the others were read. File times can be
  // whole seconds.
  final since = began.subtract(const Duration(seconds: 2));
  for (final part in [main, ...mounts]) {
    if (left == null || left.isEmpty) return const [];
    left = await leftUnnamed(part, left, stillWanted, since: since);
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

bool _always() => true;

bool _never(String path) => false;
