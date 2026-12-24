import 'vault_storage.dart';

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
  String name(String path) =>
      path.split('/').last.replaceFirst(RegExp(r'\.[^.]*$'), '');
  final left = {...pictures};
  for (final entry in await storage.list(recursive: true)) {
    if (left.isEmpty || !stillWanted()) return const [];
    if (entry.isDirectory || !_canName(entry.path)) continue;
    final String text;
    try {
      text = await storage.readText(entry.path);
    } catch (_) {
      if (!await storage.exists(entry.path)) continue;
      return const [];
    }
    left.removeWhere((path) => text.contains(name(path)));
  }
  final deleted = <String>[];
  for (final path in left) {
    if (!stillWanted()) break;
    if (!await storage.exists(path)) continue;
    await storage.delete(path);
    deleted.add(path);
  }
  return deleted;
}

bool _always() => true;

bool _canName(String path) =>
    !path.startsWith('.') &&
    !path.startsWith('_index/') &&
    (path.endsWith('.typ') ||
        path.endsWith('.md') ||
        path.endsWith('.board.json'));
