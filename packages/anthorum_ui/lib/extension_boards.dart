import 'package:anthorum_core/anthorum_core.dart';
import 'package:material_ui/material_ui.dart';

/// A kind of whiteboard that an extension draws from the pages of the vault.
/// In a build without that extension the saved board opens as a plain one.
abstract class BoardKind {
  const BoardKind();

  /// Whether [board] is of this kind.
  bool draws(Board board);

  /// [board] with what the pages say on its cards and lines; never saved.
  Board decorated(Board board, VaultIndex index);

  /// [host]'s board is open. The whiteboard disposes what it gets.
  BoardDrawing start(BoardHost host);

  /// The mark before the name on the card of a person, for a square, and its
  /// words for a screen reader.
  ({CustomPainter painter, String label})? mark(
    BoardCard card,
    ColorScheme colors,
  ) => null;

  /// Drawn over [card], in the size of the whole card.
  CustomPainter? frame(BoardCard card, ColorScheme colors) => null;

  /// The label of [edge] at [middle] of its line, which runs from [from] to
  /// [to]. Gives what draws it, for after every line; null for a plain label.
  VoidCallback? edgeLabel(
    Canvas canvas,
    BoardEdge edge, {
    required TextStyle style,
    required Offset middle,
    required Offset from,
    required Offset to,
    required ColorScheme colors,
  }) => null;
}

/// One open board of a [BoardKind]. The cards are the saved board, or drawn
/// in another way that is not saved ([asSaved]).
abstract class BoardDrawing {
  /// The board on screen is the saved one: a change of it is kept.
  bool get asSaved;

  /// [board] with what the pages say on its cards and lines; never saved.
  Board decorated(Board board);

  /// The control row under the app bar, 48 high.
  Widget toolbar();

  /// Shown in the place of the board; null shows the board.
  Widget? page();

  /// The cards that a fitted view must show; null for all.
  Set<String>? get only;

  /// The card in the middle of a view that can't show every card.
  String? get focus;

  /// The whole board is too big to read: shows a part of it that is not.
  /// False when there is none.
  bool showReadablePart();

  /// A long press on the card of the person [id].
  void cardMenu(String id, Offset at);

  /// Said when a person adds a picture, a text or a link: this kind of board
  /// takes none.
  String get takesNone;

  /// What is drawn behind the lines, on the canvas whose zero is at [origin]
  /// and of which [view] is on screen, and what stays in place above it.
  ({Widget? behind, Widget? above}) scale(
    TransformationController transform,
    Rect view,
    double origin,
  );

  void dispose();
}

/// What the whiteboard gives a [BoardDrawing].
abstract interface class BoardHost {
  BuildContext get context;

  /// The board as it was opened.
  Board get openedBoard;

  /// The board on screen.
  Board get board;

  /// The board that is saved, also while a view of it is drawn.
  Board get savedBoard;

  VaultStorage get storage;

  /// The pages, as they are now.
  Iterable<NoteRef> get notes;

  /// Settings of this device.
  Map<String, String> get prefs;
  void keepPrefs(Map<String, String> prefs);

  /// Draws the board that [next] gives in the place of the one on screen, and
  /// brings it into view.
  void show(Board Function() next);

  /// Runs [change] and draws the whiteboard again.
  void redraw(VoidCallback change);

  /// The path of a person's picture, also of one added on this board.
  String? pictureOf(NoteRef person);

  /// The round picture at [path] of the person [id].
  Widget portrait(String id, String? path, {double radius});

  /// Asks for a picture of a person; null when that can't be done here.
  Future<void> Function(NoteRef person)? get askPicture;

  /// Leaves the board once it is saved, and opens a page; null when that can't
  /// be done here.
  ValueChanged<String>? get openPath;

  /// Opens the page of the card [id].
  void openCardOf(String id);
}
