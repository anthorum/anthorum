/// The kinds of whiteboard that extensions of this build draw.
library;

import 'package:anthorum_core/anthorum_core.dart' show Board, BoardCard;
import 'package:anthorum_ui/extension_boards.dart';

import 'package:flutter/widgets.dart' show CustomPainter;
import 'package:material_ui/material_ui.dart' show ColorScheme;

import 'extensions.dart';

final List<BoardKind> boardKinds = [
  for (final extension in appExtensions) ?extension.boardKind,
];

/// The kind of [board], or null for a plain one.
BoardKind? boardKindOf(Board board) =>
    boardKinds.where((kind) => kind.draws(board)).firstOrNull;

/// The side of the square that [boardMark] is drawn in.
const kBoardMark = 10.0;

/// See [BoardKind.mark].
({CustomPainter painter, String label})? boardMark(
  BoardCard card,
  ColorScheme colors,
) => boardKinds.map((kind) => kind.mark(card, colors)).nonNulls.firstOrNull;

/// See [BoardKind.frame].
CustomPainter? boardFrame(BoardCard card, ColorScheme colors) =>
    boardKinds.map((kind) => kind.frame(card, colors)).nonNulls.firstOrNull;
