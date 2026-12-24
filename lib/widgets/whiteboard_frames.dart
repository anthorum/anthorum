/// Frames as groups (WB.7): which cards are in a frame, and a frame's menu,
/// title and resize handle.
library;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:material_ui/material_ui.dart';

import 'constants.dart';
import 'snack.dart';
import 'whiteboard_selection.dart';

/// The colours a frame can have, stored as `#rrggbb` like a card's.
const frameColours = {
  'Red': '#e57373',
  'Orange': '#ffb74d',
  'Yellow': '#fff176',
  'Green': '#81c784',
  'Blue': '#64b5f6',
  'Purple': '#ba68c8',
};

bool _holds(BoardFrame frame, BoardCard card) {
  final x = card.x + card.w / 2, y = card.y + card.h / 2;
  return x >= frame.x &&
      x <= frame.x + frame.w &&
      y >= frame.y &&
      y <= frame.y + frame.h;
}

/// The cards [frame] carries when it moves: those that joined it, and those
/// lying in it that no frame has yet (boards saved before cards joined). A
/// locked card stays where it is.
Set<String> frameMembers(Board board, BoardFrame frame) {
  final ids = {for (final f in board.frames) f.id};
  return {
    for (final card in board.cards)
      if (!card.locked &&
          (card.frame == frame.id ||
              (!ids.contains(card.frame) && _holds(frame, card))))
        card.id,
  };
}

/// The pen strokes [frame] carries when it moves: those that lie wholly in
/// it. A locked stroke stays where it is.
Set<String> frameStrokes(Board board, BoardFrame frame) {
  final box = Rect.fromLTWH(
    frame.x.toDouble(),
    frame.y.toDouble(),
    frame.w.toDouble(),
    frame.h.toDouble(),
  );
  return {
    for (final stroke in board.strokes)
      if (!stroke.locked)
        if (strokeBounds(stroke) case final bounds?
            when box.contains(bounds.topLeft) &&
                box.contains(bounds.bottomRight))
          stroke.id,
  };
}

/// [now] with the strokes [ids] moved from their places in [from] as far as
/// the frame [frame] has moved since then.
Board moveFrameStrokes(Board now, Board from, String frame, Set<String> ids) {
  if (ids.isEmpty) return now;
  final was = from.frames.where((f) => f.id == frame).firstOrNull;
  final here = now.frames.where((f) => f.id == frame).firstOrNull;
  if (was == null || here == null) return now;
  final dx = here.x - was.x, dy = here.y - was.y;
  num round(num v) => (v * 100).round() / 100;
  final then = {for (final s in from.strokes) s.id: s};
  return now.copyWith(
    strokes: [
      for (final s in now.strokes)
        if (ids.contains(s.id) && then[s.id] != null)
          s.withPoints([
            for (final p in then[s.id]!.points)
              InkPoint(round(p.x + dx), round(p.y + dy), p.pressure),
          ], id: s.id)
        else
          s,
    ],
  );
}

/// [after] with every card that was moved, resized or added since [before], or
/// whose frame was changed, in the topmost frame that holds its middle, or in
/// none. A card moved along with its frame stays in it.
Board joinFrames(Board before, Board after) {
  if (before.frames.isEmpty && after.frames.isEmpty) return after;
  Rect of(num x, num y, num w, num h) =>
      Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble());
  final oldFrames = {
    for (final f in before.frames) f.id: of(f.x, f.y, f.w, f.h),
  };
  final newFrames = {
    for (final f in after.frames) f.id: of(f.x, f.y, f.w, f.h),
  };
  final changed = {
    for (final id in {...oldFrames.keys, ...newFrames.keys})
      if (oldFrames[id] != newFrames[id]) id,
  };
  final oldCards = {for (final c in before.cards) c.id: c};
  var joined = false;
  final cards = <BoardCard>[];
  for (final card in after.cards) {
    final old = oldCards[card.id];
    final rect = of(card.x, card.y, card.w, card.h);
    final was = old == null ? null : of(old.x, old.y, old.w, old.h);
    final from = oldFrames[card.frame], to = newFrames[card.frame];
    final along =
        was != null &&
        from != null &&
        to != null &&
        from.topLeft != to.topLeft &&
        rect.size == was.size &&
        // Sums of drag steps are not exact.
        (rect.topLeft - was.topLeft - (to.topLeft - from.topLeft)).distance <
            0.5;
    final touched =
        rect != was ||
        changed.contains(card.frame) ||
        changed.any(
          (id) => after.frames.any((f) => f.id == id && _holds(f, card)),
        );
    String? frame = card.frame;
    if (touched && !along) {
      frame = after.frames.reversed
          .where((f) => _holds(f, card))
          .firstOrNull
          ?.id;
    }
    if (frame == card.frame) {
      cards.add(card);
    } else {
      joined = true;
      cards.add(BoardCard.fromJson({...card.toJson(), 'frame': frame}));
    }
  }
  return joined ? after.copyWith(cards: cards) : after;
}

Board _withFrames(Board board, List<BoardFrame> frames) => Board.fromJson({
  ...board.toJson(),
  'frames': [for (final f in frames) f.toJson()],
});

/// [board] with the frame [id] changed; a null [colour] is left as it is and
/// an empty one takes the colour away.
Board editFrame(
  Board board,
  String id, {
  String? title,
  String? colour,
  num? w,
  num? h,
}) => _withFrames(board, [
  for (final f in board.frames)
    if (f.id != id)
      f
    else
      BoardFrame.fromJson({
        ...f.toJson()..removeWhere((k, _) => k == 'color' && colour == ''),
        'title': ?title,
        if (colour != null && colour.isNotEmpty) 'color': colour,
        'w': ?w,
        'h': ?h,
      }),
]);

/// [board] without the frame [id]. Its cards stay where they are.
Board removeFrame(Board board, String id) => joinFrames(
  board,
  _withFrames(board, [
    for (final f in board.frames)
      if (f.id != id) f,
  ]),
);

/// [now] with the removed [frame] back and the cards that were its own in it.
Board _restoreFrame(Board now, Board before, BoardFrame frame) {
  if (now.frames.any((f) => f.id == frame.id)) return now;
  final was = {for (final c in before.cards) c.id: c.frame};
  return Board.fromJson({
    ...now.toJson(),
    'frames': [for (final f in now.frames) f.toJson(), frame.toJson()],
    'cards': [
      for (final c in now.cards)
        {...c.toJson(), if (was[c.id] == frame.id) 'frame': frame.id},
    ],
  });
}

Color? _colourOf(BoardFrame frame) {
  final hex = frame.extra['color'];
  if (hex is! String || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(hex)) {
    return null;
  }
  return Color(int.parse(hex.substring(1), radix: 16) | 0xFF000000);
}

/// One frame on the board. Its title drags it (with its cards) and, tapped,
/// opens its menu; the corner handle resizes it.
class BoardFrameView extends StatelessWidget {
  const BoardFrameView({
    super.key,
    required this.frame,
    this.selected = false,
    required this.board,
    required this.change,
    required this.rename,
    required this.scale,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onResizeStart,
    required this.onResize,
    required this.onResizeEnd,
  });

  final BoardFrame frame;
  final bool selected;

  /// The board as it is now.
  final Board Function() board;

  /// Writes a changed board, as one step to undo.
  final void Function(Board next) change;

  /// Asks for a new title; null when cancelled.
  final Future<String?> Function(String title) rename;
  final double Function() scale;
  final VoidCallback onDragStart;
  final void Function(Offset delta) onDragUpdate;
  final VoidCallback onDragEnd;
  final VoidCallback onResizeStart;
  final void Function(num w, num h) onResize;
  final VoidCallback onResizeEnd;

  Future<String?> _pick(
    BuildContext context,
    Offset at,
    List<PopupMenuEntry<String>> items,
  ) {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    return showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        at & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: items,
    );
  }

  /// Opens the menu under the title [context] draws, which stays readable.
  Future<void> _menu(BuildContext context) async {
    final title = context.findRenderObject()! as RenderBox;
    final at = title.localToGlobal(title.size.bottomLeft(Offset.zero));
    final choice = await _pick(context, at, const [
      PopupMenuItem(value: 'rename', child: Text('Rename frame')),
      PopupMenuItem(value: 'colour', child: Text('Frame colour')),
      PopupMenuItem(value: 'delete', child: Text('Delete frame')),
    ]);
    if (choice == null || !context.mounted) return;
    switch (choice) {
      case 'rename':
        final title = await rename(frame.title);
        if (title != null && context.mounted) {
          change(editFrame(board(), frame.id, title: title));
        }
      case 'colour':
        final current = frame.extra['color'];
        final colour = await _pick(context, at, [
          CheckedPopupMenuItem(
            value: '',
            checked: current == null,
            child: const Text('No colour'),
          ),
          for (final MapEntry(key: name, value: hex) in frameColours.entries)
            CheckedPopupMenuItem(
              value: hex,
              checked: current == hex,
              child: Text(name),
            ),
        ]);
        if (colour != null && context.mounted) {
          change(editFrame(board(), frame.id, colour: colour));
        }
      default:
        final before = board();
        change(removeFrame(before, frame.id));
        // Asked for now: this frame's context goes with the next build.
        showUndoSnack(context, 'Removed frame', () {
          change(_restoreFrame(board(), before, frame));
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colour = _colourOf(frame);
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: colour ?? scheme.outline),
        color: (colour ?? scheme.surfaceContainerHighest).withValues(
          alpha: colour == null ? 0.3 : 0.16,
        ),
      ),
      // Over the frame's own line, so nothing in it moves.
      foregroundDecoration: selected
          ? BoxDecoration(
              border: Border.fromBorderSide(boardSelectionSide(context)),
            )
          : null,
      child: Stack(
        children: [
          Align(
            alignment: Alignment.topLeft,
            child: Semantics(
              button: true,
              label: 'Frame ${frame.title}',
              child: Builder(
                builder: (title) => GestureDetector(
                  key: ValueKey('frame-${frame.id}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _menu(title),
                  onPanStart: (_) => onDragStart(),
                  onPanUpdate: (d) => onDragUpdate(d.delta / scale()),
                  onPanEnd: (_) => onDragEnd(),
                  child: Padding(
                    padding: const EdgeInsets.all(kSpace8),
                    child: Text(frame.title),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            right: 0,
            bottom: 0,
            child: Semantics(
              label: 'Resize frame ${frame.title}',
              child: GestureDetector(
                key: ValueKey('resize-frame-${frame.id}'),
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => onResizeStart(),
                onPanUpdate: (d) {
                  final delta = d.delta / scale();
                  onResize(
                    (frame.w + delta.dx).clamp(160, 8000),
                    (frame.h + delta.dy).clamp(96, 8000),
                  );
                },
                onPanEnd: (_) => onResizeEnd(),
                child: const Padding(
                  padding: EdgeInsets.all(kSpace4),
                  child: Icon(Icons.drag_handle, size: kIconSmall),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
