/// The Family tree extension: the family of a person on a whiteboard, as a
/// table and as life lines. Who belongs to a family and where each card stands
/// is in anthorum_core (`diagram/family_*.dart`).
library;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/extension.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:material_ui/material_ui.dart';

import 'src/family_drawing.dart';
import 'src/family_trees.dart';

class FamilyTreeExtension extends AppExtension {
  const FamilyTreeExtension();

  @override
  String get id => 'family';

  @override
  BoardKind get boardKind => const FamilyBoards();

  /// Two taps to the tree from anywhere (persona F-004).
  @override
  List<ExtensionEntry> get more => const [
    ExtensionEntry(Surface.moreFamilyTree, AppIcons.family, _openLatest),
  ];

  @override
  List<ExtensionLine> pageActions(VaultIndex index, NoteRef note) => [
    if (note.kind == 'person')
      ExtensionLine(
        Surface.entityFamilyTree,
        'entity-family-tree',
        (host) => _open(
          host,
          'draw the family tree',
          () => createFamilyTreeBoard(host.markedStorage, index.notes, note),
        ),
      ),
  ];
}

Future<void> _openLatest(ExtensionHost host) async {
  if (!host.notesReady) {
    showSnack(
      host.context,
      'Your pages are still loading. Try again in a moment.',
    );
    return;
  }
  await _open(
    host,
    'open the family tree',
    () => openFamilyTreeBoard(host.markedStorage, host.notes),
  );
}

Future<void> _open(
  ExtensionHost host,
  String doing,
  Future<Board?> Function() tree,
) async {
  try {
    final board = await tree();
    if (!host.context.mounted) return;
    if (board != null) return host.openBoard(board);
    showSnack(
      host.context,
      'No family tree yet: open a person and add their parents or spouse.',
    );
  } catch (error, stack) {
    if (!host.context.mounted) return;
    showError(ScaffoldMessenger.of(host.context), doing, error, stack: stack);
  }
}
