import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/storage.dart';
import 'package:crypto/crypto.dart';

import 'note_chunk_sync.dart';

/// The pages of the open vault as its index knows them: each path with a stamp
/// that changes with the content, and a way to read some of them.
typedef VaultPages = ({
  Map<String, String> stamps,
  Future<Map<String, PageText>> Function(List<String> paths) read,
});

/// The pages search by meaning cuts into passages.
VaultPages vaultPages(VaultIndex index, VaultStorage storage) {
  final notes = index.notesByPath;
  return (
    stamps: {
      for (final MapEntry(key: path, value: note) in notes.entries)
        path: _stamp(note),
    },
    read: (paths) async => {
      for (final (path, bytes) in await _readable(storage, paths))
        if (notes[path] case final note?)
          path: (
            title: note.title,
            text: utf8.decode(bytes, allowMalformed: true),
            // Of the bytes that were read: a page saved since the scan is read
            // again after the next one.
            stamp: note.contentHash == null
                ? _stamp(note)
                : sha256.convert(bytes).toString(),
          ),
    },
  );
}

/// An index entry made without a hash still has the file's size and date.
String _stamp(NoteRef note) =>
    note.contentHash ?? '${note.fingerprint} ${note.modifiedMillis}';

/// A page that can't be read now (moved since the scan) is left out.
Future<List<(String, Uint8List)>> _readable(
  VaultStorage storage,
  List<String> paths,
) async {
  try {
    final all = await storage.readMany(paths);
    return [for (final (i, bytes) in all.indexed) (paths[i], bytes)];
  } on Exception {
    final found = <(String, Uint8List)>[];
    for (final path in paths) {
      try {
        found.add((path, await storage.readBytes(path)));
      } on Exception {
        continue; // asked for again at the next refresh
      }
    }
    return found;
  }
}
