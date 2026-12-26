/// Changes to the chosen cards, frames, lines and strokes of a board. Nothing
/// here draws.
library;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/painting.dart';

import 'whiteboard_selection.dart';

/// The colours offered for cards and strokes, as written in the board file.
const boardColours = [
  ('red', 'Red', '#e53935'),
  ('orange', 'Orange', '#fb8c00'),
  ('yellow', 'Yellow', '#fdd835'),
  ('green', 'Green', '#43a047'),
  ('blue', 'Blue', '#1e88e5'),
  ('purple', 'Purple', '#8e24aa'),
];

/// [now] with the selected things at their places in [from] moved [by]. Cards
/// snap to the 8 px grid; strokes and frames move by whole grid steps. A locked
/// thing stays.
Board moveBoardItems(
  Board now,
  Board from,
  BoardSelection selection,
  Offset by,
) {
  var next = now;
  for (final c in from.cards) {
    if (selection.cards.contains(c.id) && !c.locked) {
      next = next.moveCard(c.id, c.x + by.dx, c.y + by.dy);
    }
  }
  final dx = (by.dx / 8).round() * 8, dy = (by.dy / 8).round() * 8;
  if (selection.strokes.isNotEmpty) {
    final then = {for (final s in from.strokes) s.id: s};
    next = next.copyWith(
      strokes: [
        for (final s in next.strokes)
          if (selection.strokes.contains(s.id) &&
              !s.locked &&
              then[s.id] != null)
            s.withPoints([
              for (final p in then[s.id]!.points)
                InkPoint(p.x + dx, p.y + dy, p.pressure),
            ], id: s.id)
          else
            s,
      ],
    );
  }
  if (selection.frames.isNotEmpty) {
    final then = {for (final f in from.frames) f.id: f};
    next = Board.fromJson({
      ...next.toJson(),
      'frames': [
        for (final f in next.frames)
          if (selection.frames.contains(f.id) && then[f.id] != null)
            f.moveTo(then[f.id]!.x + dx, then[f.id]!.y + dy).toJson()
          else
            f.toJson(),
      ],
    });
  }
  return next;
}

/// The locked cards and strokes among [ids].
Set<String> lockedBoardItems(Board board, Set<String> ids) => {
  for (final c in board.cards)
    if (c.locked && ids.contains(c.id)) c.id,
  for (final s in board.strokes)
    if (s.locked && ids.contains(s.id)) s.id,
};

/// [board] without the cards (and their links), strokes and frames [ids]. A
/// locked card or stroke stays.
Board removeBoardItems(Board board, Set<String> ids) {
  ids = ids.difference(lockedBoardItems(board, ids));
  var next = removeCards(board, ids);
  if (next.strokes.any((s) => ids.contains(s.id))) {
    next = next.copyWith(
      strokes: [
        for (final s in next.strokes)
          if (!ids.contains(s.id)) s,
      ],
    );
  }
  if (next.frames.any((f) => ids.contains(f.id))) {
    next = Board.fromJson({
      ...next.toJson(),
      'frames': [
        for (final f in next.frames)
          if (!ids.contains(f.id)) f.toJson(),
      ],
    });
  }
  return next;
}

/// What puts the frames and strokes among [ids] of [before] back into [now],
/// as parts of the board's JSON.
Map<String, Object?> restoredBoardItems(
  Board now,
  Board before,
  Set<String> ids,
) {
  final frames = {for (final f in now.frames) f.id};
  final strokes = {for (final s in now.strokes) s.id};
  final lostFrames = before.frames.where(
    (f) => ids.contains(f.id) && !frames.contains(f.id),
  );
  final lostStrokes = before.strokes.where(
    (s) => ids.contains(s.id) && !strokes.contains(s.id),
  );
  return {
    if (lostFrames.isNotEmpty)
      'frames': [for (final f in now.frames.followedBy(lostFrames)) f.toJson()],
    if (lostStrokes.isNotEmpty)
      'strokes': [
        for (final s in now.strokes.followedBy(lostStrokes)) s.toJson(),
      ],
  };
}

/// [board] with the cards and strokes [ids] in [colour]; null clears it. A
/// locked card or stroke keeps its colour.
Board colourBoardItems(Board board, Set<String> ids, String? colour) {
  ids = ids.difference(lockedBoardItems(board, ids));
  if (ids.isEmpty) return board;
  BoardStroke paint(BoardStroke stroke) {
    final json = stroke.toJson()..remove('color');
    if (colour != null) json['color'] = colour;
    return BoardStroke.fromJson(json);
  }

  return board.copyWith(
    cards: [
      for (final c in board.cards)
        if (ids.contains(c.id))
          BoardCard.fromJson({...c.toJson(), 'color': colour})
        else
          c,
    ],
    strokes: [
      for (final s in board.strokes)
        if (ids.contains(s.id)) paint(s) else s,
    ],
  );
}
