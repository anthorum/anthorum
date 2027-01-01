// The notes of a vault on disk, for the command line and the agent server.

import 'dart:convert';
import 'dart:io';

import 'app_paths.dart';
import 'models.dart';
import 'scanner.dart';
import 'search_index.dart';
import 'storage.dart';
import 'vault.dart';

/// The folders whose `.typ` files are notes.
const noteFolders = [
  'daily',
  'notes',
  'projects',
  'articles',
  'screenshots',
  'ext',
];

/// Every note below [root] as vault path and text. Links are not followed. A
/// file that can't be read as text is left out and its path added to
/// [unreadable]: one damaged page must not hide all others.
Stream<({String path, String source})> readNoteFiles(
  Directory root, {
  List<String>? unreadable,
}) async* {
  for (final name in noteFolders) {
    final folder = Directory('${root.path}/$name');
    if (await FileSystemEntity.type(folder.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      continue;
    }
    await for (final entry in folder.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entry is! File || !entry.path.endsWith('.typ')) continue;
      final path = entry.path
          .substring(root.path.length + 1)
          .replaceAll(Platform.pathSeparator, '/');
      final String source;
      try {
        source = utf8.decode(await entry.readAsBytes());
      } on FormatException {
        unreadable?.add(path);
        continue;
      } on FileSystemException {
        unreadable?.add(path);
        continue;
      }
      yield (path: path, source: source);
    }
  }
}

/// One line that names [unreadable] pages, or null when there are none.
String? unreadableNotesLine(List<String> unreadable) => unreadable.isEmpty
    ? null
    : 'Not readable as text and left out: '
          '${([...unreadable]..sort()).take(10).join(', ')}'
          '${unreadable.length > 10 ? ' and ${unreadable.length - 10} more' : ''}';

/// Copies of pages a command is about to change or delete, in the app's
/// backup folder: `<app folder>/backups/<what>-<stamp>/<vault path>`. Not in
/// the vault, whose files sync to every device.
class NoteBackup {
  NoteBackup(String what, {DateTime? now})
    : folder = Directory(
        '${AppPaths.current().backups}/$what-'
        '${(now ?? DateTime.now()).toIso8601String().replaceAll(RegExp(r'[^0-9]'), '')}',
      );

  final Directory folder;

  /// Keeps [source], the text of the page at [path]; the first copy stays.
  Future<void> keep(String path, String source) async {
    final copy = File('${folder.path}/$path');
    if (await copy.exists()) return;
    await writeFileAtomic(copy, utf8.encode(source));
  }
}

/// The header call of a note, at the start of a line.
final noteHeaderCall = RegExp(
  r'^\s*#show\s*:\s*(?:tylog|anthorum)\.note\.with\s*\([\s\S]*?\)',
  multiLine: true,
);

/// Refuses [path], a file of the vault at [root], when a part of it is a link
/// or not what it should be. With [mayBeMissing], parts that don't exist yet
/// are fine.
Future<void> checkVaultPath(
  Directory root,
  String path, {
  bool mayBeMissing = false,
  String what = 'note path',
}) async {
  final parts = path.split('/');
  for (var i = 1; i <= parts.length; i++) {
    final type = await FileSystemEntity.type(
      '${root.path}/${parts.take(i).join('/')}',
      followLinks: false,
    );
    if (type == FileSystemEntityType.notFound && mayBeMissing) return;
    if (type !=
        (i == parts.length
            ? FileSystemEntityType.file
            : FileSystemEntityType.directory)) {
      throw FileSystemException('Unsafe $what');
    }
  }
}

/// Which note has which id, kept between the calls of one agent server: a
/// file is read and parsed again only when its size or date changed.
class NoteLookup {
  NoteLookup(this.root, {this.view});

  final Directory root;

  /// What the caller may see of the vault, when that is not all of it: the
  /// lists and the search know only that. [single] gives the note as it is.
  final VaultStorage? view;

  VaultStorage get _storage => view ?? LocalVaultStorage(root);
  final _known =
      <String, ({int? size, DateTime? modified, String? id, String? title})>{};
  VaultIndex? _index;

  /// The text of the pages in small letters, for [containing] only.
  final _lower = <String, String>{};

  /// Pages that can't be read as text, as [_refresh] last saw them.
  List<String> get unreadable => [
    for (final MapEntry(:key, :value) in _known.entries)
      if (value.id == null) key,
  ];

  Future<void> _refresh() async {
    final storage = _storage;
    final here = <String>{};
    for (final folder in noteFolders) {
      if (await FileSystemEntity.type(
            '${root.path}/$folder',
            followLinks: false,
          ) !=
          FileSystemEntityType.directory) {
        continue;
      }
      for (final entry in await storage.list(path: folder, recursive: true)) {
        final path = entry.path;
        if (entry.isDirectory || !path.endsWith('.typ')) continue;
        // A link has no size of its own here; notes are plain files.
        if (entry.size == null) continue;
        here.add(path);
        final known = _known[path];
        if (known != null &&
            known.size == entry.size &&
            known.modified == entry.modified) {
          continue;
        }
        _lower.remove(path);
        String? id, title;
        try {
          final note = scanNote(path, await storage.readText(path));
          (id, title) = (note.id, note.title);
        } on FormatException {
          // Not text: listed in [unreadable].
        } on FileSystemException {
          // Gone since the listing, or no right to read it.
        }
        _known[path] = (
          size: entry.size,
          modified: entry.modified,
          id: id,
          title: title,
        );
      }
    }
    _known.removeWhere((path, _) => !here.contains(path));
    _lower.removeWhere((path, _) => !here.contains(path));
  }

  /// The ids of all notes, by path.
  Future<Map<String, String>> ids() async {
    await _refresh();
    return {
      for (final MapEntry(:key, :value) in _known.entries) key: ?value.id,
    };
  }

  /// The pages that hold every one of [words] (in small letters) somewhere in
  /// their text, by path. A page is read again only when it changed.
  Future<List<({String id, String title, String path})>> containing(
    List<String> words,
  ) async {
    await _refresh();
    if (words.isEmpty) return const [];
    final storage = _storage;
    final found = <({String id, String title, String path})>[];
    for (final path in _known.keys.toList()..sort()) {
      final (:id, :title, size: _, modified: _) = _known[path]!;
      if (id == null || title == null) continue;
      final String text;
      try {
        text = _lower[path] ??= (await storage.readText(path)).toLowerCase();
      } on FileSystemException {
        continue; // Gone since the listing.
      } on FormatException {
        continue; // Written over since, and no longer text.
      }
      if (words.every(text.contains)) {
        found.add((id: id, title: title, path: path));
      }
    }
    return found;
  }

  /// The one note whose id is [id], with its text as it is now, or a
  /// [FormatException] that says why there is none.
  Future<({String path, String source})> single(String id) async {
    final found = [
      for (final MapEntry(:key, :value) in (await ids()).entries)
        if (value == id) key,
    ];
    if (found.length != 1) {
      throw FormatException(
        found.isEmpty
            ? ['Note not found', ?unreadableNotesLine(unreadable)].join('. ')
            : 'Note ID is ambiguous',
      );
    }
    await checkVaultPath(root, found.single);
    return (
      path: found.single,
      source: await LocalVaultStorage(root).readText(found.single),
    );
  }

  /// The index of the vault as it is now; pages that did not change since the
  /// last call, or since the app saved its index, are not parsed again.
  Future<VaultIndex> index() async {
    final storage = ReadOnlyVaultStorage(_storage);
    return _index = await scanVaultStorage(
      storage,
      // A view has no saved index: it makes one from what this returns.
      previous: _index ?? (view == null ? await loadVaultIndex(storage) : null),
    );
  }

  PkmsSearchIndex? _words;

  /// The pages that match [query], in the order the app gives them: [pages]
  /// with every word, then [someWords], pages with a part of the words. And the
  /// pages that could not be read. The app's search file is the start; what
  /// changed since is added in memory, and nothing is written.
  Future<
    ({List<NoteRef> pages, List<NoteRef> someWords, List<String> unreadable})
  >
  search(String query) async {
    final storage = ReadOnlyVaultStorage(_storage);
    final vault = await index();
    final words = _words = await PkmsSearchIndex.buildStorage(
      storage,
      vault,
      previous: _words ?? await _savedWords(storage),
    );
    // A task or a file that matches stands for its page.
    final every = <String>{}, some = <String>{};
    for (final hit in words.search(
      query,
      limit: vault.notes.length * 2 + 50,
      someWords: true,
    )) {
      (hit.matchedIn == SearchMatch.someWords ? some : every).add(hit.path);
    }
    return (
      pages: [for (final path in every) ?vault.notesByPath[path]],
      someWords: [for (final path in some) ?vault.notesByPath[path]],
      unreadable: words.missingPages(vault),
    );
  }

  static Future<PkmsSearchIndex?> _savedWords(VaultStorage storage) async {
    try {
      return await PkmsSearchIndex.loadStorage(
        storage,
        AnthorumVaultPaths.searchIndex,
      );
    } on FormatException {
      return null; // a damaged cache; the app makes a new one
    }
  }
}
