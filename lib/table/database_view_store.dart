import 'dart:convert';

import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';

enum ViewSaveResult { saved, unchanged, blocked, changedOnDisk, failed }

class DatabaseViewStore {
  DatabaseViewStore(this.storage, this.name);

  final VaultStorage storage;
  final String name;

  static String pathFor(String name) => '_system/databases/$name.views.json';

  DatabaseViews _views = DatabaseViews.defaults();
  bool _blocked = false;
  String? _loadedText;

  DatabaseViews get views => _views;
  bool get blocked => _blocked;

  Future<DatabaseViews> load() async {
    try {
      final path = pathFor(name);
      if (!await storage.exists(path)) {
        _loadedText = null;
        _blocked = false;
        return _views = DatabaseViews.defaults();
      }
      final text = await storage.readText(path);
      final decoded = jsonDecode(text);
      if (decoded is! Map || decoded['schema'] != 1) {
        _blocked = true;
        return _views = DatabaseViews.defaults();
      }
      _views = DatabaseViews.parse(text);
      _loadedText = text;
      _blocked = false;
      return _views;
    } catch (_) {
      _blocked = true;
      return _views = DatabaseViews.defaults();
    }
  }

  Future<ViewSaveResult> save(DatabaseViews next) async {
    if (_blocked) return ViewSaveResult.blocked;
    try {
      final path = pathFor(name);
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
