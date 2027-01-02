import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart'
    show UnreadableSettings, readSettingsMap;
import 'package:anthorum_core/storage.dart';
import 'write_turns.dart';

/// A saved search with a name, query, and optional tag/status filters.
class SavedSearch {
  const SavedSearch({
    required this.name,
    required this.query,
    this.tag,
    this.status,
  });

  final String name;
  final String query;
  final String? tag;
  final String? status;

  SavedSearch _named(String name) =>
      SavedSearch(name: name, query: query, tag: tag, status: status);

  Map<String, Object?> toJson() => {
    'name': name,
    'query': query,
    if (tag != null) 'tag': tag,
    if (status != null) 'status': status,
  };

  factory SavedSearch.fromJson(Map<String, Object?> json) => SavedSearch(
    name: _castString(json['name']) ?? 'Untitled',
    query: _castString(json['query']) ?? '',
    tag: _castString(json['tag']),
    status: _castString(json['status']),
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SavedSearch &&
          runtimeType == other.runtimeType &&
          name == other.name &&
          query == other.query &&
          tag == other.tag &&
          status == other.status;

  @override
  int get hashCode =>
      name.hashCode ^
      query.hashCode ^
      (tag?.hashCode ?? 0) ^
      (status?.hashCode ?? 0);
}

/// Manages persistence of saved searches to '_system/saved-searches.json'.
class SavedSearchStore {
  SavedSearchStore(this.storage);

  final VaultStorage storage;
  static const _path = '_system/saved-searches.json';
  static const _version = 1;

  /// The saved searches; empty when there is no file. A file that can't be
  /// used throws [UnreadableSettings]: read as empty, the next save would lose
  /// every search on every device. Two devices can each have saved a search of
  /// one name: the second gets a number, so that each can be changed alone.
  Future<List<SavedSearch>> load() async {
    final searches = (await _read())?['searches'];
    final read = [
      if (searches is List)
        for (final item in searches)
          if (item is Map<String, Object?>) SavedSearch.fromJson(item),
    ];
    final taken = {for (final search in read) search.name};
    final seen = <String>{};
    return [
      for (final search in read)
        seen.add(search.name)
            ? search
            : search._named(_free(search.name, taken)),
    ];
  }

  static String _free(String name, Set<String> taken) {
    for (var n = 2; ; n++) {
      if (taken.add('$name ($n)')) return '$name ($n)';
    }
  }

  Future<Map<String, Object?>?> _read() =>
      readSettingsMap(storage, _path, schema: _version);

  /// Adds [search] in place of one with the same name; the list as saved. Reads
  /// the file first, so that a search from another device stays.
  Future<List<SavedSearch>> add(SavedSearch search) => _change(search, true);

  Future<List<SavedSearch>> remove(SavedSearch search) =>
      _change(search, false);

  Future<List<SavedSearch>> _change(SavedSearch search, bool keep) async {
    return inWriteTurn(storage, _path, () async {
      final next = [
        for (final saved in await load())
          if (saved.name != search.name) saved,
        if (keep) search,
      ];
      await save(next);
      return next;
    });
  }

  /// Saves a list of searches to storage as JSON.
  Future<void> save(List<SavedSearch> searches) async {
    final data = {
      ...?await _read(),
      'schema': _version,
      'searches': [for (final search in searches) search.toJson()],
    };
    await storage.writeText(_path, jsonEncode(data));
  }
}

/// Defensively cast to String, returning null if the value is not a string.
String? _castString(Object? value) => value is String ? value : null;
