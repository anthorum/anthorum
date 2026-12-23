import 'package:material_ui/material_ui.dart';

import '../widgets/constants.dart';

/// What the user chose after a save was refused because the file changed.
enum ConflictChoice { reload, copy }

/// Asks what to do with a refused save; null means Keep editing.
/// [canCopy] adds Keep both (the screen can open the copy).
Future<ConflictChoice?> showConflictDialog(
  BuildContext context, {
  required bool canCopy,
}) => showDialog<ConflictChoice>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('This page changed on another device'),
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
