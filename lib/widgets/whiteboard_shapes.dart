/// Shapes of a whiteboard (WB.6): rectangle, ellipse, triangle and diamond
/// with text inside. A shape is a text card with `shape` in its extra, so it
/// moves, links, copies and undoes like any card. Its outline is `stroke`
/// (`#rrggbb`) and `strokeWidth` (0 is none).
library;

import 'dart:math' as math;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:material_ui/material_ui.dart';

import 'constants.dart';
import 'ds/app_sheet.dart';
import 'whiteboard_selection.dart';
import 'whiteboard_selection_bar.dart';

const boardShapes = [
  ('rect', 'Rectangle', Icons.rectangle_outlined),
  ('ellipse', 'Ellipse', Icons.circle_outlined),
  ('triangle', 'Triangle', Icons.change_history),
  ('diamond', 'Diamond', Icons.crop_square),
];

bool isBoardShape(BoardCard card) {
  final shape = cardShape(card);
  return card.type == 'text' && boardShapes.any((s) => s.$1 == shape);
}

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

/// Room for the text inside the slanted and curved shapes.
EdgeInsets boardShapePadding(BoardCard card) => cardShape(card) == 'triangle'
    ? EdgeInsets.fromLTRB(card.w * 0.25, card.h * 0.4, card.w * 0.25, kSpace4)
    : EdgeInsets.symmetric(horizontal: card.w * 0.15, vertical: card.h * 0.15);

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
    canvas.drawPath(path, Paint()..color = fill);
    if (width > 0) {
      canvas.drawPath(
        path,
        Paint()
          ..color = stroke
          ..style = PaintingStyle.stroke
          ..strokeWidth = width,
      );
    }
  }

  @override
  bool shouldRepaint(_ShapePainter old) =>
      old.shape != shape ||
      old.fill != fill ||
      old.stroke != stroke ||
      old.width != width ||
      old.box != box;
}

Color? _colour(Object? hex) =>
    hex is String && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(hex)
    ? Color(int.parse(hex.substring(1), radix: 16) | 0xFF000000)
    : null;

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
    final width = card.extra['strokeWidth'];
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
              : _colour(card.extra['stroke']) ?? scheme.outline,
          selected
              ? mark.width
              : width is num
              ? width.toDouble()
              : 1,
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
            BoardCard.fromJson({...c.toJson()..remove(key), key: ?value})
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
    onPressed: () => host.change(outlineShapes(host.board, ids, key, value)),
  );
  return [
    BoardSelectionAction(
      id: 'outline',
      tooltip: 'Outline',
      icon: Icons.border_style,
      menu: [
        entry('default', 'Plain outline', 'stroke', null),
        for (final (id, label, hex) in boardColours)
          entry(id, '$label outline', 'stroke', hex, _colour(hex)),
        entry('none', 'No outline', 'strokeWidth', 0),
        entry('thin', 'Thin outline', 'strokeWidth', null),
        entry('thick', 'Thick outline', 'strokeWidth', 4),
      ],
    ),
  ];
}
