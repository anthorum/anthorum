import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show removeNoteProperty, replaceNoteProperty, scanNote;

import '../models.dart';

/// Why [note] cannot be edited (`ext`, `pack`, `openlabtwin`,
/// `owner:<name>`), or null.
String? noteLockReason(NoteRef note, Set<String> packPaths) =>
    note.path.startsWith('ext/')
    ? 'ext'
    : packPaths.contains(note.path)
    ? 'pack'
    : note.properties['source'] == 'openlabtwin'
    ? 'openlabtwin'
    // A record an agent keeps (MCP upsert_record): the agent rewrites the
    // file, so an edit here would be lost. Decisions go through its outbox.
    : note.path.startsWith('notes/records/') &&
          note.properties['owner'] is String
    ? 'owner:${note.properties['owner']}'
    : null;

/// [source] with [column]'s property set from the edited [text], stored with
/// the column's type; an empty text removes the property.
String applyTypedProperty(
  String source,
  String path,
  TableColumn column,
  String text,
) {
  if (column.readOnly) return source;
  final current = scanNote(path, source).properties;
  final value = storedValue(text, column, previous: current[column.name]);
  return value == removeProperty
      ? removeNoteProperty(source, column.name)
      : replaceNoteProperty(source, column.name, value);
}
