import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_scan/anthorum_scan.dart' show Pt, Quad;
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:anthorum_ui/vault_storage.dart' show deviceLocalStorage;

/// A scanned page on its way into the collection.
class KeptPage {
  KeptPage._(this.id, this.original, this.corners, this.page, this._name);

  /// The scan it becomes, so storing it again adds nothing.
  final String? id;

  /// The photo as taken.
  final Uint8List original;

  /// The page's corners in [original].
  final Quad? corners;

  /// The flat page; null until it is made.
  Uint8List? page;

  /// Its files on this device; null when they could not be written.
  final String? _name;

  /// Whether it would still be here after the app stops.
  bool get onDevice => _name != null;
}

/// What a person scanned or typed and the vault does not have yet, kept on
/// this device: pages until they are stored, and corrections of a scan until
/// it is marked reviewed. Never synced.
class ScanKeep {
  ScanKeep(VaultStorage vault)
    : _storage = deviceLocalStorage(vault),
      _drafts = _allDrafts[vault.syncIdentity] ??= {},
      _unread = _allUnread[vault.syncIdentity] ??= {};

  final Future<VaultStorage> _storage;

  static const _dir = '.anthorum/scan-unsaved';

  /// Pages a screen of this run holds, so another one does not store them too.
  static final _held = <String>{};

  /// As after a new start of the app: no screen holds a page.
  @visibleForTesting
  static void newRun() {
    _held.clear();
    _allDrafts.clear();
    _allUnread.clear();
  }

  /// Read before the files, which a quick return can be ahead of.
  final Map<String, Map<String, String>> _drafts;

  /// Per vault: two can have a scan with the same collection and id.
  /// By its folder: each opening of a vault makes a new storage.
  static final _allDrafts = <Object, Map<String, Map<String, String>>>{};
  static final _allUnread = <Object, Set<String>>{};

  static int _count = 0;

  /// Keeps a taken page, before it is made flat.
  Future<KeptPage> page(
    String collection,
    Uint8List original,
    Quad corners,
  ) async {
    final name =
        '$_dir/$collection/${DateTime.now().microsecondsSinceEpoch}-${_count++}';
    final id = newScanId(DateTime.now());
    _held.add(name);
    try {
      final storage = await _storage;
      await storage.createDirectory('$_dir/$collection');
      await storage.writeText(
        '$name.kept.json',
        jsonEncode({
          'scan': id,
          'corners': [
            for (final p in corners.points) ...[p.x, p.y],
          ],
        }),
      );
      // Last: a page counts as kept once its photo is there.
      await storage.writeBytes('$name.photo.jpg', original);
      return KeptPage._(id, original, corners, null, name);
    } catch (_) {
      _held.remove(name);
      // The screen has it in memory.
      return KeptPage._(id, original, corners, null, null);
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
          String? id;
          Quad? corners;
          if (await storage.existsNow('$name.kept.json')) {
            final json = jsonDecode(
              utf8.decode(await storage.readBytesNow('$name.kept.json')),
            );
            id = (json as Map)['scan'] as String;
            final at = (json['corners'] as List).cast<num>();
            Pt pt(int i) => Pt(at[i].toDouble(), at[i + 1].toDouble());
            corners = Quad(pt(0), pt(2), pt(4), pt(6));
          }
          out.add(
            KeptPage._(
              id,
              await storage.readBytesNow('$name.photo.jpg'),
              corners,
              // Kept flat by an earlier version.
              await storage.existsNow('$name.page.jpg')
                  ? await storage.readBytesNow('$name.page.jpg')
                  : null,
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
      // The photo first: without it the rest is no page.
      await storage.delete('$name.photo.jpg');
      for (final rest in ['$name.kept.json', '$name.page.jpg']) {
        if (await storage.existsNow(rest)) await storage.delete(rest);
      }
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
    final known = _drafts[path];
    if (known != null && !_unread.contains(path)) return known;
    var kept = const <String, String>{};
    try {
      final storage = await _storage;
      if (await storage.existsNow(path)) {
        final json = jsonDecode(utf8.decode(await storage.readBytesNow(path)));
        kept = (json as Map).cast<String, String>();
      }
    } on FormatException {
      // Damaged: started again.
    } catch (_) {
      _unread.add(path);
      return known ?? const {};
    }
    _unread.remove(path);
    // Typed while the file could not be read, or while it was read just now:
    // over what it holds.
    final typed = _drafts[path];
    if (typed == null) return kept;
    final both = {...kept, ...typed};
    if (both.isEmpty || !await keepDraft(scan, both)) _drafts[path] = both;
    return both;
  }

  /// Whether [scan] has a draft that could not be read.
  bool unread(ScanRecord scan) => _unread.contains(_draftPath(scan));

  /// Drafts that are there and could not be read: nothing is written over them.
  /// For every screen of the run, like [_drafts], which hides the file.
  final Set<String> _unread;

  /// Keeps [fields]; an empty map forgets the draft. False when they are only
  /// in memory, while the app runs. [reviewed]: the scan holds the last word, so
  /// a draft that could not be read goes too.
  Future<bool> keepDraft(
    ScanRecord scan,
    Map<String, String> fields, {
    bool reviewed = false,
  }) async {
    final path = _draftPath(scan);
    _drafts[path] = fields;
    if (_unread.contains(path) && !reviewed) return false;
    try {
      final storage = await _storage;
      if (fields.isEmpty) {
        if (await storage.exists(path)) {
          try {
            await storage.delete(path);
          } catch (_) {
            // Left there it would come back over the reviewed text.
            await storage.writeText(path, '{}');
          }
        }
        _unread.remove(path);
      } else {
        await storage.createDirectory('$_dir/${scan.collection}');
        await storage.writeText(path, jsonEncode(fields));
      }
      return true;
    } catch (_) {
      return false;
    }
  }
}
