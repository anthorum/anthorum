// Feature: vaults
// Surface: moreShare
/// The sheet of one person of a box: their right. It only asks; the caller
/// writes the choice.
library;

import 'package:anthorum_core/anthorum_core.dart' show GroupRole;
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';

/// What each right is called. A third one is one more line here.
const _rights = {GroupRole.edit: 'Can edit', GroupRole.read: 'Reads'};

// Frame: person_sheet
class PersonSheet extends StatelessWidget {
  const PersonSheet({
    super.key,
    required this.name,
    required this.role,
    required this.mine,
    this.rolesOn = true,
  });

  final String name;

  /// What they may do now.
  final GroupRole role;

  /// Whether the box is mine: only its owner changes a right.
  final bool mine;

  /// False while someone's app is too old to know rights.
  final bool rolesOn;

  @override
  Widget build(BuildContext context) => AppSheet(
    title: name,
    subtitle: !mine
        ? 'Only the owner of this box can change this'
        : role != GroupRole.owner && !rolesOn
        ? 'Rights do not count yet: someone’s app is too old'
        : null,
    children: [
      if (role == GroupRole.owner)
        AppTile(
          icon: Icons.person_outline,
          title: 'Owner',
          enabled: mine,
          selected: true,
          trailing: const Icon(Icons.check),
        )
      else
        for (final MapEntry(key: right, value: words) in _rights.entries)
          AppTile(
            icon: right == GroupRole.edit
                ? AppIcons.edit
                : Icons.visibility_outlined,
            title: words,
            enabled: mine && rolesOn,
            selected: right == role,
            trailing: right == role ? const Icon(Icons.check) : null,
            onTap: () => Navigator.pop(context, right),
          ),
    ],
  );
}
