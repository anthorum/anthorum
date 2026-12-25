/// How the card of a board looks: its colour, outline and space for text. The
/// board on screen and its pictures both draw from it.
library;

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
