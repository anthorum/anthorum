import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart'
    show UnreadableSettings, readSettingsMap;

import 'package:anthorum_ui/vault_storage.dart';

import 'write_turns.dart';

class FavoritesStore {
  FavoritesStore(this.storage);

  final VaultStorage storage;
  static const path = '_system/favorites.json';
  static const _version = 1;

  Future<List<String>> load() async {
    final data = await readSettingsMap(storage, path, schema: _version);
    if (data == null) return const [];
    final ids = data['ids'];
    if (ids is! List) throw UnreadableSettings(storage, path);

    return [
      for (final id in ids)
        if (id is String) id,
    ];
  }

  Future<void> save(List<String> ids) async {
    final seen = <String>{};
    final deduped = <String>[];
    for (final id in ids) {
      if (seen.add(id)) {
        deduped.add(id);
      }
    }

    final data = {'schema': _version, 'ids': deduped};
    await storage.writeText(path, jsonEncode(data));
  }
}

List<String> toggleFavorite(List<String> ids, String id) {
  final index = ids.indexOf(id);
  if (index != -1) {
    return [...ids.sublist(0, index), ...ids.sublist(index + 1)];
  }
  return [id, ...ids];
}

/// Makes [id] a favorite or not ([on], what the person saw and wanted): the
/// file can know of another device's star that the screen did not show yet.
Future<List<String>> setStoredFavorite(
  FavoritesStore store,
  String id,
  bool on,
) => inWriteTurn(store.storage, FavoritesStore.path, () async {
  final ids = await store.load();
  if (ids.contains(id) == on) return ids;
  final next = toggleFavorite(ids, id);
  await store.save(next);
  return next;
});
