import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/progress_dialog.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../workspace_controller.dart';

/// Rewrites every note the [transform] changes, but only after saying how
/// many and taking a copy.
///
/// These are one-tap tiles that write to every note in the vault, and there
/// is no vault-level undo — the editor's history is a 100-entry in-memory
/// stack cleared on every `setSource`. Before this, one mis-tap rewrote
/// 3,351 files with no confirmation and nothing to recover from but the
/// server's own versioning.
///
/// The pass is computed first and applied second, so the count in the dialog
/// is the real one rather than an estimate, and a note is only copied if it
/// is actually about to change.
Future<void> runBulkRewrite(
  BuildContext context, {
  required WorkspaceController workspace,
  required String Function() currentSource,
  required Future<bool> Function() save,
  required String title,
  required String confirmLabel,
  required String pastTense,
  required String nothingToDo,
  required String Function(String source) transform,
}) async {
  final v = workspace.vault;
  final ix = workspace.index;
  if (v == null || ix == null) return;

  final messenger = ScaffoldMessenger.of(context);
  final pending = <String>{};
  var reading = '';
  try {
    await withProgress(context, title, (progress) async {
      final notes = ix.notes.toList();
      for (final (i, note) in notes.indexed) {
        reading = note.path;
        if (i % 50 == 0) {
          progress.say(
            'Reading ${i + 1} of ${notes.length}',
            done: i / notes.length,
          );
        }
        final source = note.path == workspace.note
            ? currentSource()
            : await v.storage.readText(note.path);
        final updated = transform(source);
        if (updated != source) pending.add(note.path);
      }
    });
  } catch (error, stack) {
    showError(
      messenger,
      'read $reading, so nothing was changed',
      error,
      stack: stack,
    );
    return;
  }
  if (!context.mounted) return;
  if (pending.isEmpty) {
    showSnack(context, nothingToDo);
    return;
  }

  final count = '${pending.length} page${pending.length == 1 ? '' : 's'}';
  final confirmed = await showConfirmDialog(
    context,
    title: title,
    message:
        'This rewrites $count and cannot be undone from inside Anthorum.\n\n'
        'A copy of each page as it is now will be written to '
        '.anthorum/undo/ first.',
    confirmLabel: confirmLabel,
    destructive: true,
  );
  if (!confirmed || !context.mounted) return;

  // The editor may have changed while the confirmation dialog was open.
  // Persist it before taking the undo snapshot, so the backup and the
  // subsequent mutateNote both start from the latest user-visible source.
  if (pending.contains(workspace.note) && workspace.dirty && !await save()) {
    if (context.mounted) showSnack(context, 'Could not save the open page.');
    return;
  }

  final String undoDirectory;
  try {
    undoDirectory = await v.snapshotNotes(pending);
  } catch (error, stack) {
    // No snapshot, no rewrite. The whole point of the copy is that it exists
    // before anything is overwritten.
    if (!context.mounted) return;
    showError(
      ScaffoldMessenger.of(context),
      'save a backup, so nothing was changed',
      error,
      stack: stack,
    );
    return;
  }

  try {
    for (final path in pending) {
      reading = path;
      if (!await workspace.mutateNote(path, transform)) {
        if (context.mounted) {
          showSnack(context, 'Rewrite stopped because the vault changed.');
        }
        return;
      }
    }
  } catch (error, stack) {
    showError(
      messenger,
      'change $reading. The pages before it are changed; copies are in $undoDirectory',
      error,
      stack: stack,
    );
    return;
  }
  await workspace.waitForMutationRefresh();
  if (!context.mounted) return;
  showSnack(context, '$pastTense $count — previous copies in $undoDirectory');
}
