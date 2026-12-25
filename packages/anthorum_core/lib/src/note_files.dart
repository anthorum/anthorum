// The notes of a vault on disk, for the command line and the agent server.

import 'dart:convert';
import 'dart:io';

import 'app_paths.dart';
import 'storage.dart';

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
