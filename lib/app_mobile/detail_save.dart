// Feature: entities
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/scanner.dart' show scanNote;
import 'package:anthorum_ui/ds/snack.dart';
import 'package:material_ui/material_ui.dart';

import '../vault.dart';
import '../workspace_controller.dart';
import 'home_flow.dart';

/// Writes a detail typed on [page] of the vault [from]. A field also saves when
/// it closes, which a rename, a deletion or another vault can cause: a renamed
/// page gets it under its new path, and what can't be written is said.
Future<void> saveDetail(
  BuildContext context,
  WorkspaceController workspace,
  Vault? from,
  NoteRef page,
  String Function(String source) change,
) async {
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  try {
    var saved = false;
    var path = page.path;
    if (identical(workspace.vault, from)) {
      if (toldReader(context, workspace)) return;
      try {
        saved = await workspace.mutateNote(page.path, change);
      } on NoteDeletedException {
        (saved, path) = await _saveRenamed(workspace, from, page, change);
      }
    }
    if (saved || !context.mounted || toldReader(context, workspace)) return;
    if (identical(workspace.vault, from) && workspace.note == path) {
      if (workspace.noteIsExtension) {
        showSnack(context, 'Could not update that page: it takes no changes.');
        return;
      }
      // Only the save failed: the page has the detail and is saved again
      // later, and the status line says it.
      if (workspace.dirty) return;
    }
    showSnack(context, 'Could not update that page: the box changed.');
  } on NoteDeletedException {
    if (context.mounted) {
      showSnack(context, 'Could not update that page: it was deleted.');
    }
  } catch (error, stack) {
    showError(messenger, 'update that page', error, stack: stack);
  }
}

/// Whether it was saved, and the path the page has now.
Future<(bool, String)> _saveRenamed(
  WorkspaceController workspace,
  Vault? from,
  NoteRef page,
  String Function(String source) change,
) async {
  // A page without an id of its own is named after its file, here not its own.
  bool same(String source) =>
      scanNote('notes/another name.typ', source).id == page.id;
  String? find() {
    final open = workspace.note;
    if (open != null && same(workspace.source)) return open;
    return workspace.index?.notes
        .where(
          (note) =>
              note.id == page.id &&
              note.path != page.path &&
              !note.path.startsWith('ext/'),
        )
        .singleOrNull
        ?.path;
  }

  var path = find();
  if (path == null) {
    // Renamed on another device: the page can be newer than the index.
    await workspace.refreshIndex(updateStatus: false, always: true);
    if (!identical(workspace.vault, from)) return (false, page.path);
    path = find();
  }
  if (path == null) throw NoteDeletedException();
  final saved = await workspace.mutateNote(
    path,
    (source) => same(source) ? change(source) : throw NoteDeletedException(),
  );
  return (saved, path);
}
