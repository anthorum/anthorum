/// How the card of a board looks: its colour, outline and space for text. The
/// board on screen and its pictures both draw from it.
library;

import 'dart:math' as math;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:material_ui/material_ui.dart';

import 'constants.dart';
import 'whiteboard_selection.dart' show boardSelectionSide;

/// A colour from a board file: `#rrggbb`, else null.
Color? boardHexColor(Object? value) {
  final hex = paletteHex(value);
  return hex == null
      ? null
      : Color(int.parse(hex.substring(1), radix: 16) | 0xFF000000);
}

/// Text without a box: the dates and names beside the bars of a plan.
bool isPlainText(BoardCard card) =>
    card.type == 'text' && card.extra['plain'] == true;

/// Space above and below a card's text: 10, or less on a card that is just
/// high enough for its own lines (20 each, inside the 4 px margin of a box).
double textMargin(BoardCard card) {
  final text = card.ref == null ? card.text : null;
  if (text == null) return 10;
  final lines = '\n'.allMatches(text).length + 1;
  final margin = isPlainText(card) ? 0 : 8;
  return ((card.h - margin - 20 * lines) / 2).clamp(0, 10).toDouble();
}

/// A card's own colour (`#rrggbb`, e.g. a journey step's score) as a light
/// tint of the card surface, so text keeps its contrast in both themes.
Color? cardTint(BuildContext context, BoardCard card) {
  if (isPlainText(card)) return Colors.transparent;
  final hex = card.color;
  if (hex == null || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(hex)) return null;
  final colour = Color(int.parse(hex.substring(1), radix: 16) | 0xFF000000);
  // A palette colour is shown as it is, not as a tint.
  if (card.extra['swatch'] == true) return colour;
  return Color.alphaBlend(
    colour.withValues(alpha: 0.28),
    Theme.of(context).colorScheme.surfaceContainerLow,
  );
}

/// Flowchart outlines: a decision is a diamond, start and end are stadiums.
/// Null keeps the theme's card shape.
ShapeBorder? cardOutline(BuildContext context, BoardCard card) {
  if (isPlainText(card)) return const RoundedRectangleBorder();
  final side = BorderSide(color: Theme.of(context).colorScheme.outline);
  return switch (cardShape(card)) {
    'diamond' => StarBorder.polygon(sides: 4, squash: 1, side: side),
    'stadium' || 'circle' => StadiumBorder(side: side),
    'round' => RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(kRadiusLarge),
      side: side,
    ),
    _ => null,
  };
}

/// The outline [card] is drawn with: the focus person of a family tree has one
/// in the primary colour, and the rest their own or the theme's.
ShapeBorder boardCardShape(BuildContext context, BoardCard card) {
  final theme = Theme.of(context);
  final plain = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(kRadiusMedium),
  );
  if (card.extra['focus'] == true) {
    return plain.copyWith(
      side: BorderSide(color: theme.colorScheme.primary, width: 2),
    );
  }
  return cardOutline(context, card) ?? theme.cardTheme.shape ?? plain;
}

/// The shapes a card can be given by hand; the others come from a diagram.
const boardShapeIds = {'rect', 'ellipse', 'triangle', 'diamond'};

bool isBoardShape(BoardCard card) =>
    card.type == 'text' && boardShapeIds.contains(cardShape(card));

/// Room for the text inside the slanted and curved shapes.
EdgeInsets boardShapePadding(BoardCard card) => cardShape(card) == 'triangle'
    ? EdgeInsets.fromLTRB(card.w * 0.25, card.h * 0.4, card.w * 0.25, kSpace4)
    : EdgeInsets.symmetric(horizontal: card.w * 0.15, vertical: card.h * 0.15);

/// Where [card] is drawn in its place on the board, in board units: all cards
/// but words without a box keep a card's margin.
Rect boardCardBox(BoardCard card) => Rect.fromLTWH(
  card.x.toDouble(),
  card.y.toDouble(),
  card.w.toDouble(),
  card.h.toDouble(),
).deflate(isPlainText(card) ? 0 : kSpace4);

/// The room between that box and the words or the picture in it.
EdgeInsets boardCardPadding(BoardCard card) => switch (card.type) {
  _ when isBoardShape(card) => boardShapePadding(card),
  // A record fills its card edge to edge, like the print.
  'record' => EdgeInsets.zero,
  // Two lines of name and one below fit.
  'person' => const EdgeInsets.symmetric(horizontal: 10, vertical: kSpace8),
  _ => switch (cardShape(card)) {
    // A diamond's label sits in its middle half.
    'diamond' => EdgeInsets.symmetric(
      horizontal: card.w * 0.25,
      vertical: card.h * 0.25,
    ),
    'stadium' || 'circle' => EdgeInsets.symmetric(
      horizontal: card.h * 0.25,
      vertical: math.min(6, textMargin(card)),
    ),
    _ => EdgeInsets.symmetric(
      horizontal: isPlainText(card) ? 0 : 10,
      vertical: textMargin(card),
    ),
  },
};

/// The colour of the words on [card]: a palette colour is shown as it is, so
/// they turn black or white. Null keeps the theme's.
Color? boardWordsColor(BoardCard card) {
  final fill = card.extra['swatch'] == true ? boardHexColor(card.color) : null;
  return fill == null
      ? null
      : fill.computeLuminance() > 0.5
      ? Colors.black
      : Colors.white;
}

/// The ground and the line of a frame.
BoxDecoration boardFrameLook(BoardFrame frame, ColorScheme colors) {
  final colour = boardHexColor(frame.extra['color']);
  return BoxDecoration(
    border: Border.all(color: colour ?? colors.outline),
    color: (colour ?? colors.surfaceContainerHighest).withValues(
      alpha: colour == null ? 0.3 : 0.16,
    ),
  );
}

/// The outline of a selected card: its own shape with the selection's line.
ShapeBorder selectedCardOutline(BuildContext context, BoardCard card) {
  final side = boardSelectionSide(context);
  final shape = cardOutline(context, card);
  return shape is OutlinedBorder
      ? shape.copyWith(side: side)
      : RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusMedium),
          side: side,
        );
}
