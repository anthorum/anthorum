import 'dart:convert';

import 'enrich.dart';
import 'storage.dart';

/// Insertion order records age for both notes and their skipped card keys.
class EnrichSkipped {
  final Map<String, Set<String>> notes = {};

  /// Throws when the file is there and can't be read now: saving an empty list
  /// would replace it.
  static Future<EnrichSkipped> load(VaultStorage storage, String device) async {
    final result = EnrichSkipped();
    final path = '$enrichSkippedDir/$device.json';
    if (!await storage.exists(path)) return result;
    try {
      final json = jsonDecode(await storage.readText(path));
      if (json is! Map ||
          json.values.any((v) => v is! List || v.any((k) => k is! String))) {
        return result;
      }
      for (final entry in json.entries) {
        if (entry.key is! String) return EnrichSkipped();
        for (final key in entry.value as List) {
          result.skip(entry.key as String, key as String);
        }
      }
    } on FormatException {
      return EnrichSkipped();
    }
    return result;
  }

  /// Adds what [other] holds, as older than what is here.
  void addBefore(EnrichSkipped other) {
    final mine = {...notes};
    notes
      ..clear()
      ..addAll({
        for (final MapEntry(:key, :value) in other.notes.entries)
          key: {...value},
      });
    for (final MapEntry(:key, :value) in mine.entries) {
      for (final item in value) {
        skip(key, item);
      }
    }
  }

  void skip(String path, String key) {
    final keys = notes.remove(path) ?? <String>{};
    keys.remove(key);
    keys.add(key);
    while (keys.length > 200) {
      keys.remove(keys.first);
    }
    notes[path] = keys;
    while (notes.length > 500) {
      notes.remove(notes.keys.first);
    }
  }

  bool prune(String path, Set<String> validKeys) {
    final keys = notes[path];
    if (keys == null) return false;
    final before = keys.length;
    keys.removeWhere((key) => !validKeys.contains(key));
    if (keys.isEmpty) notes.remove(path);
    return before != keys.length;
  }

  String serialize() => jsonEncode({
    for (final entry in notes.entries) entry.key: entry.value.toList(),
  });
}
