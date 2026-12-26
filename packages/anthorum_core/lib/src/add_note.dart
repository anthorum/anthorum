import 'dart:convert';
import 'dart:io';

import '../anthorum_core.dart';
import '../safe_file_name.dart' show safeNoteFileName;
import '../values.dart' show slugify;
import 'record_write.dart' show createNote;

/// Makes a page under `notes/` from a Typst or Markdown [file] and returns its
/// path and id. A Typst file that has a note header keeps it; [id] and [title]
/// replace what it says. Without [title] the page is called like the file.
/// A page that exists is never changed, and an id of another page is refused.
Future<({String path, String id})> addNote(
  Directory root,
  File file, {
  String? id,
  String? title,
  DateTime? now,
}) async {
  final name = file.uri.pathSegments.last;
  final dot = name.lastIndexOf('.');
  final kind = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  if (!const {'typ', 'md', 'markdown'}.contains(kind)) {
    throw const FormatException('The file must be .typ, .md or .markdown');
  }
  for (final value in [?id, ?title]) {
    if (value.trim().isEmpty || value.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      throw const FormatException('An id or a title is one line of text');
    }
  }
  final text = (await file.readAsString()).replaceAll('\r\n', '\n');
  final own = kind == 'typ' && noteHeaderCall.hasMatch(text)
      ? scanNote('notes/$name', text)
      : null;
  final time = (now ?? DateTime.now()).toIso8601String();
  final newTitle = title ?? own?.title ?? name.substring(0, dot);
  final slug = slugify(newTitle);
  final stamp = time.substring(0, 19).replaceAll(RegExp('[-:]'), '');
  final newId =
      id ??
      own?.id ??
      [stamp.replaceFirst('T', '-'), if (slug.isNotEmpty) slug].join('-');

  final String source;
  if (own != null) {
    source = id == null && title == null
        ? text
        : replaceNoteHeader(
            text,
            NoteMetadataDraft(
              id: newId,
              title: newTitle,
              kind: own.kind,
              project: own.project,
              date: own.date,
              tags: own.tags,
              aliases: own.aliases,
              properties: own.properties,
            ),
          );
  } else {
    final header = serializeNoteHeader(
      NoteMetadataDraft(
        id: newId,
        title: newTitle,
        date: time.substring(0, 10),
      ),
    );
    final body = kind == 'typ' ? text : markdownToTypst(text, headingOffset: 1);
    source =
        '#import "/_system/$helperName.typ" as $helperName\n\n$header\n\n$body';
  }

  final other = (await NoteLookup(
    root,
  ).ids()).entries.where((note) => note.value == newId).firstOrNull;
  if (other != null) {
    throw FormatException('The id "$newId" is taken by ${other.key}');
  }
  final base = safeNoteFileName(newTitle);
  var path = 'notes/$base.typ';
  for (
    var number = 2;
    await FileSystemEntity.type('${root.path}/$path', followLinks: false) !=
        FileSystemEntityType.notFound;
    number++
  ) {
    path = 'notes/$base $number.typ';
  }
  guardNoteWrite(path, utf8.encode(source));
  await checkVaultPath(root, path, mayBeMissing: true);
  await Directory('${root.path}/notes').create();
  await createNote(root, path, source);
  return (path: path, id: newId);
}
