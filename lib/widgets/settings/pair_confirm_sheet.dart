import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';

// Frame: pair_confirm_sheet
/// Asks before a scanned or pasted code pairs this vault with another
/// device's: names both vaults and warns when they look like different ones,
/// since pairing makes them one (2026-12-17: a phone joined the Mac's main
/// vault when the owner meant a new empty one). Pops true to pair.
class PairConfirmSheet extends StatelessWidget {
  const PairConfirmSheet({
    super.key,
    required this.theirVault,
    required this.myVault,
    this.theirNotes,
    this.myNotes,
  });

  /// The vault on the device that showed the code.
  final String theirVault;
  final int? theirNotes;

  /// The vault open here, which the pairing joins.
  final String myVault;
  final int? myNotes;

  /// Two vaults with different names that both have notes: pairing would mix
  /// two collections.
  bool get mixes =>
      theirVault.trim().toLowerCase() != myVault.trim().toLowerCase() &&
      (myNotes ?? 1) > 0 &&
      (theirNotes ?? 1) > 0;

  static String _notes(int? count) => switch (count) {
    null => '',
    1 => ' (1 page)',
    _ => ' ($count pages)',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppSheet(
      title: 'Join $theirVault?',
      subtitle: switch (theirNotes) {
        null => 'On the other device',
        1 => 'On the other device · 1 page',
        final count => 'On the other device · $count pages',
      },
      children: [
        Text(
          myNotes == 0
              ? 'This device\'s vault $myVault is empty. The pages of '
                    '$theirVault will come here and both stay in sync.'
              : 'This device\'s vault $myVault${_notes(myNotes)} and '
                    '$theirVault will become one: every page goes both ways.',
          style: theme.textTheme.bodyMedium,
        ),
        if (mixes) ...[
          const SizedBox(height: kSpace12),
          Text(
            '$myVault already has pages and another name. To keep them apart, '
            'cancel, make a new empty vault here and scan again from it.',
            key: const ValueKey('pair-mix-warning'),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
        const SizedBox(height: kSpace16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            const SizedBox(width: kSpace8),
            Flexible(
              child: FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(
                  'Join $theirVault',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
