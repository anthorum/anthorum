import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart' show UnreadableSettings;
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/write_turns.dart';

enum ViewSaveResult { saved, unchanged, blocked, changedOnDisk, failed }

class DatabaseViewStore {
  DatabaseViewStore(this.storage, this.name);

  final VaultStorage storage;
  final String name;

  static String pathFor(String name) => '_system/databases/$name.views.json';

  DatabaseViews _views = DatabaseViews.defaults();
  Object? _problem;
  String? _loadedText;

  DatabaseViews get views => _views;

  /// Why the views file could not be read; null when it was, or there is none.
  Object? get problem => _problem;
  bool get blocked => _problem != null;

  Future<DatabaseViews> load() async {
    final path = pathFor(name);
    _loadedText = null;
    _problem = null;
    try {
      if (!await storage.exists(path)) return _views = DatabaseViews.defaults();
      final text = await storage.readText(path);
      final decoded = jsonDecode(text);
      final schema = decoded is Map ? decoded['schema'] : null;
      if (schema != 1) {
        throw UnreadableSettings(
          storage,
          path,
          newer: schema is int && schema > 1,
        );
      }
      _views = DatabaseViews.parse(text);
      _loadedText = text;
      return _views;
    } on FormatException {
      _problem = UnreadableSettings(storage, path);
    } catch (error) {
      _problem = error;
    }
    return _views = DatabaseViews.defaults();
  }

  Future<ViewSaveResult> save(DatabaseViews next) async {
    if (blocked) {
      // The person may have put the damaged file aside, or a sync mended it.
      await load();
      if (blocked) return ViewSaveResult.blocked;
      // [next] was made without the views in the mended file.
      if (_loadedText != null) return ViewSaveResult.changedOnDisk;
    }
    final path = pathFor(name);
    // A sync that brings the file waits, and sees what was written here.
    return inWriteTurn(storage, path, () => _write(path, next));
  }

  Future<ViewSaveResult> _write(String path, DatabaseViews next) async {
    try {
      final text = await storage.exists(path)
          ? await storage.readText(path)
          : null;
      if (text != _loadedText) return ViewSaveResult.changedOnDisk;
      if (next.canonicalJson == _views.canonicalJson) {
        return ViewSaveResult.unchanged;
      }
      await storage.createDirectory('_system/databases');
      final nextText = next.canonicalJson;
      await storage.writeText(path, nextText);
      _loadedText = nextText;
      _views = next;
      return ViewSaveResult.saved;
    } catch (_) {
      return ViewSaveResult.failed;
    }
  }
}
