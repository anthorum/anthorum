// Surface: whiteboard
/// Shapes of a whiteboard (WB.6): rectangle, ellipse, triangle and diamond
/// with text inside. A shape is a text card with `shape` in its extra, so it
/// moves, links, copies and undoes like any card. Its outline is `stroke`
/// (`#rrggbb`) and `strokeWidth` (0 is none).
library;

import 'dart:math' as math;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'whiteboard_card_look.dart';
import 'whiteboard_selection.dart';
import 'whiteboard_items.dart';

const boardShapes = [
  ('rect', 'Rectangle', Icons.rectangle_outlined),
  ('ellipse', 'Ellipse', Icons.circle_outlined),
  ('triangle', 'Triangle', Icons.change_history),
  ('diamond', 'Diamond', Icons.crop_square),
];

/// Picks a shape, asks for its text and gives the new card, or null when
/// either was cancelled. It lies in the middle of [centre].
Future<BoardCard?> pickBoardShape(
  BuildContext context, {
  required String id,
  required Offset centre,
  required Future<String?> Function() text,
}) async {
  final shape = await showAppSheet<String>(
    context,
    builder: (_) => const BoardShapeSheet(),
  );
  if (shape == null || !context.mounted) return null;
  final value = await text();
  if (value == null) return null;
  return BoardCard(
    id: id,
    type: 'text',
    text: value,
    x: centre.dx - 100,
    y: centre.dy - 72,
    w: 200,
    h: 144,
    extra: {'shape': shape},
  );
}

// Frame: whiteboard_shapes
class BoardShapeSheet extends StatelessWidget {
  const BoardShapeSheet({super.key});

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'Add a shape',
    children: [
      for (final (id, label, icon) in boardShapes)
        ListTile(
          key: ValueKey('board-shape-$id'),
          // The icon set's diamond is a gem; a square on its corner is the shape.
          leading: id == 'diamond'
              ? Transform.rotate(angle: math.pi / 4, child: Icon(icon))
              : Icon(icon),
          title: Text(label),
          onTap: () => Navigator.pop(context, id),
        ),
    ],
  );
}

/// The outline of [shape] in [r], as the board and its picture draw it.
Path boardShapePath(String shape, Rect r) => switch (shape) {
  'ellipse' => Path()..addOval(r),
  'triangle' =>
    Path()..addPolygon([r.topCenter, r.bottomRight, r.bottomLeft], true),
  'diamond' =>
    Path()..addPolygon([
      r.topCenter,
      r.centerRight,
      r.bottomCenter,
      r.centerLeft,
    ], true),
  _ => Path()..addRect(r),
};

/// Draws the ground and the line of a shape, on the board and in its picture.
void paintBoardShape(
  Canvas canvas,
  Path path,
  Color fill,
  Color stroke,
  double width,
) {
  canvas.drawPath(path, Paint()..color = fill);
  if (width <= 0) return;
  canvas.drawPath(
    path,
    Paint()
      ..color = stroke
      ..style = PaintingStyle.stroke
      ..strokeWidth = width,
  );
}

/// The width of a shape's line: `strokeWidth`, 0 is none.
double boardShapeLine(BoardCard card) => switch (card.extra['strokeWidth']) {
  final num width => width.toDouble(),
  _ => 1,
};

class _ShapePainter extends CustomPainter {
  _ShapePainter(this.shape, this.fill, this.stroke, this.width, this.box);

  final String shape;
  final Color fill, stroke;
  final double width;

  /// Set on a selected shape that leaves its corners empty: its box is drawn,
  /// so the resize handle sits on a corner one can see.
  final Color? box;

  @override
  void paint(Canvas canvas, Size size) {
    final path = boardShapePath(shape, Offset.zero & size);
    if (box case final box?) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..color = box
          ..style = PaintingStyle.stroke,
      );
    }
    paintBoardShape(canvas, path, fill, stroke, width);
  }

  @override
  bool shouldRepaint(_ShapePainter old) =>
      old.shape != shape ||
      old.fill != fill ||
      old.stroke != stroke ||
      old.width != width ||
      old.box != box;
}

/// The body of a shape's card. It is painted, not clipped, so the corner
/// handles outside an ellipse or triangle still take the pointer.
class BoardShapeView extends StatelessWidget {
  const BoardShapeView({
    super.key,
    required this.card,
    required this.fill,
    required this.child,
    this.selected = false,
  });

  final BoardCard card;

  /// Draws the outline in the selection's colour.
  final bool selected;

  /// The card's tint or the selection colour; null is the plain surface.
  final Color? fill;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mark = boardSelectionSide(context);
    return Padding(
      // A card's own margin, so arrows and handles sit as on other cards.
      padding: const EdgeInsets.all(kSpace4),
      child: CustomPaint(
        key: ValueKey('shape-${card.id}'),
        painter: _ShapePainter(
          cardShape(card)!,
          fill ?? scheme.surfaceContainerLow,
          selected
              ? mark.color
              : boardHexColor(card.extra['stroke']) ?? scheme.outline,
          selected ? mark.width : boardShapeLine(card),
          selected && cardShape(card) == 'diamond' ? scheme.outline : null,
        ),
        child: child,
      ),
    );
  }
}

/// [board] with [key] of the outline set on the shapes among [ids]; null
/// takes it away.
Board outlineShapes(Board board, Set<String> ids, String key, Object? value) =>
    board.copyWith(
      cards: [
        for (final c in board.cards)
          if (ids.contains(c.id) && !c.locked && isBoardShape(c))
            BoardCard.fromJson({
              ...c.toJson()..removeWhere(
                (k, v) =>
                    k == key ||
                    // A colour is for a line that is seen.
                    key == 'stroke' && k == 'strokeWidth' && v == 0,
              ),
              key: ?value,
            })
          else
            c,
      ],
    );

/// The outline menu of the selection bar; empty without a shape selected.
List<BoardSelectionAction> boardShapeActions(BoardSelectionHost host) {
  final ids = {...host.selection.cards};
  if (!host.board.cards.any((c) => ids.contains(c.id) && isBoardShape(c))) {
    return const [];
  }
  final free = host.board.cards.any(
    (c) => ids.contains(c.id) && isBoardShape(c) && !c.locked,
  );
  BoardSelectionAction entry(
    String id,
    String label,
    String key,
    Object? value, [
    Color? colour,
  ]) => BoardSelectionAction(
    id: 'outline-$id',
    tooltip: label,
    colour: colour,
    onPressed: !free
        ? null
        : () => host.change(outlineShapes(host.board, ids, key, value)),
  );
  return [
    BoardSelectionAction(
      id: 'outline',
      tooltip: 'Outline',
      icon: Icons.border_style,
      menu: [
        entry('default', 'Plain outline', 'stroke', null),
        for (final (id, label, hex) in boardColours)
          entry(id, '$label outline', 'stroke', hex, boardHexColor(hex)),
        entry('none', 'No outline', 'strokeWidth', 0),
        entry('thin', 'Thin outline', 'strokeWidth', null),
        entry('thick', 'Thick outline', 'strokeWidth', 4),
      ],
    ),
  ];
}
