import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';

import '../vault_storage.dart' show deviceLocalStorage;

/// A scanned page on its way into the collection.
class KeptPage {
  KeptPage._(this.original, this.page, this._name);

  final Uint8List original;
  final Uint8List page;

  /// Its files on this device; null when they could not be written.
  final String? _name;
}

/// What a person scanned or typed and the vault does not have yet, kept on
/// this device: pages until they are stored, and corrections of a scan until
/// it is marked reviewed. Never synced.
class ScanKeep {
  ScanKeep(VaultStorage vault) : _storage = deviceLocalStorage(vault);

  final Future<VaultStorage> _storage;

  static const _dir = '.anthorum/scan-unsaved';

  /// Pages a screen of this run holds, so another one does not store them too.
  static final _held = <String>{};

  /// Read before the files, which a quick return can be ahead of.
  static final _drafts = <String, Map<String, String>>{};

  static int _count = 0;

  Future<KeptPage> page(
    String collection,
    Uint8List original,
    Uint8List page,
  ) async {
    final name =
        '$_dir/$collection/${DateTime.now().microsecondsSinceEpoch}-${_count++}';
    _held.add(name);
    try {
      final storage = await _storage;
      await storage.createDirectory('$_dir/$collection');
      await storage.writeBytes('$name.page.jpg', page);
      // Last: a page counts as kept once its photo is there.
      await storage.writeBytes('$name.photo.jpg', original);
      return KeptPage._(original, page, name);
    } catch (_) {
      _held.remove(name);
      return KeptPage._(original, page, null); // the screen has it in memory
    }
  }

  /// Pages no screen of this run holds, the oldest first. They are held now.
  Future<List<KeptPage>> left(String collection) async {
    final out = <KeptPage>[];
    try {
      final storage = await _storage;
      final folder = '$_dir/$collection';
      if (!await storage.existsNow(folder)) return out;
      final names = [
        for (final entry in await storage.listNow(path: folder))
          if (entry.path.endsWith('.photo.jpg'))
            entry.path.substring(0, entry.path.length - '.photo.jpg'.length),
      ]..sort();
      for (final name in names) {
        if (!_held.add(name)) continue;
        try {
          out.add(
            KeptPage._(
              await storage.readBytesNow('$name.photo.jpg'),
              await storage.readBytesNow('$name.page.jpg'),
              name,
            ),
          );
        } catch (_) {
          _held.remove(name);
        }
      }
    } catch (_) {
      // Asked again when the collection is opened the next time.
    }
    return out;
  }

  /// The screen goes away: the next one may take the page.
  void release(KeptPage page) => _held.remove(page._name);

  /// The page is in the collection.
  Future<void> drop(KeptPage page) async {
    final name = page._name;
    if (name == null) return;
    try {
      final storage = await _storage;
      await storage.delete('$name.photo.jpg');
      await storage.delete('$name.page.jpg');
      _held.remove(name);
    } catch (_) {
      // Stays held: this run does not store it a second time.
    }
  }

  String _draftPath(ScanRecord scan) =>
      '$_dir/${scan.collection}/${scan.id}.draft.json';

  /// The fields typed in [scan] and not saved, by name; empty when none.
  Future<Map<String, String>> draft(ScanRecord scan) async {
    final path = _draftPath(scan);
    if (_drafts[path] case final known?) return known;
    try {
      final storage = await _storage;
      if (!await storage.existsNow(path)) return const {};
      final json = jsonDecode(utf8.decode(await storage.readBytesNow(path)));
      return (json as Map).cast<String, String>();
    } catch (_) {
      return const {};
    }
  }

  /// Keeps [fields]; an empty map forgets the draft.
  Future<void> keepDraft(ScanRecord scan, Map<String, String> fields) async {
    final path = _draftPath(scan);
    _drafts[path] = fields;
    try {
      final storage = await _storage;
      if (fields.isEmpty) {
        if (await storage.exists(path)) await storage.delete(path);
      } else {
        await storage.createDirectory('$_dir/${scan.collection}');
        await storage.writeText(path, jsonEncode(fields));
      }
    } catch (_) {
      // Still in memory while the app runs.
    }
  }
}
