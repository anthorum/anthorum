import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart' show replaceDetail, scanNote;

import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/project_vault.dart' show ownVaultOf;

/// Why [note] cannot be edited (`ext`, `pack`, `openlabtwin`,
/// `owner:<name>`, `own-box`), or null.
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
    // The short page of a project in its own vault: Put back writes over it.
    : ownVaultOf(note) != null
    ? 'own-box'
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
  return replaceDetail(
    source,
    column.name,
    value == removeProperty ? null : value,
    path: path,
  );
}

/// Applies a change of a field with links or several values, from the text
/// [before] to [after], to what [source] holds now: what the field did not
/// show yet stays.
String applyListChange(
  String source,
  String path,
  TableColumn column,
  String before,
  String after, {
  ResolveLink? resolve,
}) {
  if (column.type != ColumnType.entity) {
    final stored = scanNote(path, source).properties[column.name];
    final shown = splitMultiSelect(before);
    final wanted = splitMultiSelect(after);
    final held = splitMultiSelect(cellText(stored, column));
    final merged = [
      for (final item in held)
        if (!shown.contains(item) || wanted.contains(item)) item,
      for (final item in wanted)
        if (!shown.contains(item) && !held.contains(item)) item,
    ];
    return applyTypedProperty(source, path, column, joinMultiSelect(merged));
  }
  if (column.readOnly) return source;
  final value = changedLinks(
    scanNote(path, source).properties[column.name],
    column,
    before: before,
    after: after,
    resolve: resolve,
  );
  return replaceDetail(
    source,
    column.name,
    value == removeProperty ? null : value,
    path: path,
  );
}
