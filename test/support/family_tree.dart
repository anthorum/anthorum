import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_family_tree/anthorum_family_tree.dart';
import 'package:anthorum_ui/extension.dart';
import 'package:material_ui/material_ui.dart';

/// The app as the family tree extension sees it, with a vault that is open.
class FamilyTestHost implements ExtensionHost {
  FamilyTestHost(
    this.context,
    this.storage,
    this.index, {
    this.opened,
    this.onOpenPath,
  });

  @override
  final BuildContext context;
  @override
  final VaultStorage storage;
  final VaultIndex index;
  final ValueChanged<String>? onOpenPath;

  /// Gets the board instead of a page that shows it.
  final ValueChanged<Board>? opened;

  @override
  VaultStorage get markedStorage => storage;
  @override
  Iterable<NoteRef> get notes => index.notes;
  @override
  bool get notesReady => true;

  @override
  void openBoard(Board board) => opened != null
      ? opened!(board)
      : Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => Whiteboard(
              board: board,
              storage: storage,
              index: index,
              onOpenPath: onOpenPath,
            ),
          ),
        );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The rows of the extension in the menu of [note], as the app gives them to
/// `EntityHeader`.
List<(ExtensionLine, VoidCallback)> familyActions(
  FamilyTestHost host,
  NoteRef note,
) => [
  for (final line in const FamilyTreeExtension().pageActions(host.index, note))
    (line, () => line.open(host)),
];
