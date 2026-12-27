import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart' show Mount, NoteRef;
import 'package:material_ui/material_ui.dart';

import '../../bot_vault/decisions.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import '../../incoming_day.dart';
import '../../workspace_controller.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/widgets/extension_error.dart';

/// Only a page the bot offers takes an answer.
final _offered = RegExp(r'^ext/[^/]+/items/item-[a-zA-Z0-9_-]+\.typ$');

/// The pages of a bot vault without those already answered; a tap reads one.
Future<void> showBotItems(
  BuildContext context,
  WorkspaceController workspace,
  Mount mount,
) async {
  await checkBotManifest(mount.source.path!);
  final decided = await BotVaultDecisions(
    Directory(mount.source.path!),
  ).decidedItems();
  if (!context.mounted) return;
  final notes = [
    for (final note in workspace.index?.notes ?? const <NoteRef>[])
      if (note.path.startsWith('ext/${mount.id}/') &&
          !(note.path.startsWith('ext/${mount.id}/items/') &&
              decided.contains(botItemId(note))))
        note,
  ];
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: Text(mount.name),
        content: SizedBox(
          width: 500,
          child: notes.isEmpty
              ? const Text('No items found')
              : ListView(
                  shrinkWrap: true,
                  children: [
                    for (final note in notes)
                      ListTile(
                        title: Text(note.title),
                        onTap: () async {
                          final answered = await _readBotItem(
                            context,
                            workspace,
                            mount,
                            note,
                          );
                          if (answered && context.mounted) {
                            setDialogState(() => notes.remove(note));
                          }
                        },
                      ),
                  ],
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    ),
  );
}

/// A dialog of its own: a snack would lie behind the open one.
Future<void> _sayFailed(
  BuildContext context,
  String title,
  Object error,
  StackTrace stack,
) {
  unawaited(AppLog.instance?.record(title, error, stack));
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(extensionErrorText(error)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

/// Shows one item; true when the person answered it.
Future<bool> _readBotItem(
  BuildContext context,
  WorkspaceController workspace,
  Mount mount,
  NoteRef note,
) async {
  final String text;
  try {
    await checkBotManifest(mount.source.path!);
    text = await workspace.vault!.storage.readText(note.path);
  } catch (error, stack) {
    if (context.mounted) {
      await _sayFailed(context, 'Could not read item', error, stack);
    }
    return false;
  }
  if (!context.mounted) return false;
  final answered = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(note.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(child: SingleChildScrollView(child: SelectableText(text))),
          if (_offered.hasMatch(note.path))
            Padding(
              padding: const EdgeInsets.only(top: kSpace16),
              child: Wrap(
                spacing: kSpace8,
                runSpacing: kSpace8,
                children: [
                  for (final (label, action) in const [
                    ('Accept', 'accepted'),
                    ('Reject', 'rejected'),
                    ('Dismiss', 'dismissed'),
                  ])
                    OutlinedButton(
                      onPressed: () async {
                        try {
                          await BotVaultDecisions(
                            Directory(mount.source.path!),
                          ).record(botItemId(note), action);
                          // Incoming stops asking for it too.
                          unawaited(
                            workspace.refreshIndex(
                              updateStatus: false,
                              always: true,
                            ),
                          );
                          if (context.mounted) Navigator.pop(context, true);
                        } catch (error, stack) {
                          if (!context.mounted) return;
                          await _sayFailed(
                            context,
                            'Could not send the answer',
                            error,
                            stack,
                          );
                        }
                      },
                      child: Text(label),
                    ),
                ],
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
  return answered ?? false;
}
