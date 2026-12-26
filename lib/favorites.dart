import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart'
    show UnreadableSettings, readSettingsMap;

import 'package:anthorum_ui/vault_storage.dart';

class FavoritesStore {
  FavoritesStore(this.storage);

  final VaultStorage storage;
  static const _path = '_system/favorites.json';
  static const _version = 1;

  Future<List<String>> load() async {
    final data = await readSettingsMap(storage, _path, schema: _version);
    if (data == null) return const [];
    final ids = data['ids'];
    if (ids is! List) throw UnreadableSettings(storage, _path);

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
    await storage.writeText(_path, jsonEncode(data));
  }
}

List<String> toggleFavorite(List<String> ids, String id) {
  final index = ids.indexOf(id);
  if (index != -1) {
    return [...ids.sublist(0, index), ...ids.sublist(index + 1)];
  }
  return [id, ...ids];
}

Future<List<String>> toggleStoredFavorite(
  FavoritesStore store,
  String id,
) async {
  final ids = toggleFavorite(await store.load(), id);
  await store.save(ids);
  return ids;
}
