// Feature: vaults
// Surface: moreShare
/// The sheet of one person of a box: their right. It only asks; the caller
/// writes the choice.
library;

import 'package:anthorum_core/anthorum_core.dart' show GroupRole, GroupSpace;
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';

/// What a person of a box may do, as the screens say it. The record keeps
/// [comment] as a reader with a mark, so it is more than [GroupRole].
enum BoxRight {
  edit('Can edit', GroupRole.edit),
  comment('Can comment', GroupRole.read),
  read('Reads only', GroupRole.read),
  owner('Owner', GroupRole.owner);

  const BoxRight(this.words, this.role);

  final String words;

  /// What the record says.
  final GroupRole role;

  IconData get icon => switch (this) {
    edit => AppIcons.edit,
    comment => Icons.comment_outlined,
    read => Icons.visibility_outlined,
    owner => Icons.person_outline,
  };

  /// The right of member [id] of [space] now.
  static BoxRight of(GroupSpace space, String id) => space.ownerId == id
      ? owner
      : space.commentsOnly(id)
      ? comment
      : space.readsOnly(id)
      ? read
      : edit;
}

// Frame: person_sheet
class PersonSheet extends StatelessWidget {
  const PersonSheet({
    super.key,
    required this.name,
    required this.right,
    required this.mine,
    this.rolesOn = true,
  });

  final String name;

  /// What they may do now.
  final BoxRight right;

  /// Whether the box is mine: only its owner changes a right.
  final bool mine;

  /// False while someone's app is too old to know rights.
  final bool rolesOn;

  @override
  Widget build(BuildContext context) => AppSheet(
    title: name,
    subtitle: !mine
        ? 'Only the owner of this box can change this'
        : right != BoxRight.owner && !rolesOn
        ? 'Rights do not count yet: someone’s app is too old'
        : null,
    children: [
      if (right == BoxRight.owner)
        AppTile(
          icon: right.icon,
          title: right.words,
          enabled: mine,
          selected: true,
          trailing: const Icon(Icons.check),
        )
      else
        for (final choice in BoxRight.values)
          if (choice != BoxRight.owner)
            AppTile(
              icon: choice.icon,
              title: choice.words,
              enabled: mine && rolesOn,
              selected: choice == right,
              trailing: choice == right ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(context, choice),
            ),
    ],
  );
}
