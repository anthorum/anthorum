import 'package:material_ui/material_ui.dart';

import '../ds/constants.dart';

/// What the user chose after a save was refused because the file changed.
enum ConflictChoice { reload, copy }

/// Asks what to do with a refused save; null means Keep editing.
/// [file] is a table with a file of its own, not part of a page.
/// [canCopy] adds Keep both (the screen can open the copy).
Future<ConflictChoice?> showConflictDialog(
  BuildContext context, {
  required bool canCopy,
  bool file = false,
  // Frame: page_changed_dialog
}) => showDialog<ConflictChoice>(
  context: context,
  builder: (context) => AlertDialog(
    title: file
        ? const Text('This table changed on another device')
        : const Text('This page changed on another device'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Your edits here are not saved yet.'),
        const SizedBox(height: kSpace16),
        if (canCopy) ...[
          FilledButton(
            onPressed: () => Navigator.pop(context, ConflictChoice.copy),
            child: const Text('Keep both'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Keep editing'),
          ),
        ] else
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Keep editing'),
          ),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
          onPressed: () => Navigator.pop(context, ConflictChoice.reload),
          child: const Text('Discard my edits'),
        ),
      ],
    ),
  ),
);
