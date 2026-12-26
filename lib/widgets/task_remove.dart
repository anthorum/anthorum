import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart' show removeTask;

import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/ds/snack.dart';

/// Takes [task] out of its note at once and offers Undo (the shared removal
/// rule, docs/design-system.md → Removing). Undo puts the note back as it
/// was, unless something else changed the note in the meantime.
Future<void> removeTaskWithUndo(
  BuildContext context,
  TaskRef task,
  Future<bool> Function(String path, String Function(String source) edit)
  mutate,
) async {
  String? before;
  String? after;
  bool ok;
  try {
    ok = await mutate(task.notePath, (source) {
      before = source;
      return after = removeTask(source, task.id);
    });
  } on StateError catch (error, stack) {
    if (context.mounted) {
      final messenger = ScaffoldMessenger.of(context);
      showError(messenger, 'remove that task', error, stack: stack);
    }
    return;
  }
  if (!context.mounted) return;
  if (!ok || before == null) {
    showSnack(context, 'Could not remove that task: the vault changed.');
    return;
  }
  showUndoSnack(context, 'Removed ${task.text}', () {
    unawaited(
      mutate(task.notePath, (source) {
        if (source != after) throw StateError('the page changed since');
        return before!;
      }).then(
        (restored) {
          if (!restored && context.mounted) {
            showSnack(context, 'Could not put the task back.');
          }
        },
        onError: (Object error, StackTrace stack) {
          if (!context.mounted) return;
          final messenger = ScaffoldMessenger.of(context);
          showError(messenger, 'put the task back', error, stack: stack);
        },
      ),
    );
  });
}
