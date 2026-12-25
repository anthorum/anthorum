import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'app_icons.dart';
import 'constants.dart';
import 'whiteboard_card_look.dart' show boardHexColor;
import 'whiteboard_pictures.dart';
import 'whiteboard_selection.dart';
import 'whiteboard_shapes.dart';

/// Below this width the bar keeps one menu for each kind of action, so it
/// stays one row.
const _wideBar = 720.0;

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

/// The menus that arrange, group, order, lock and colour the selection.
List<BoardSelectionAction> boardArrangeActions(
  BoardSelectionHost host, {
  required bool wide,
}) {
  final board = host.board;
  final cards = {...host.selection.cards};
  final items = host.selection.items;
  if (items.isEmpty) return const [];
  BoardSelectionAction entry(
    String id,
    String label,
    Board Function() next, {
    bool enabled = true,
    IconData? icon,
    Color? colour,
  }) => BoardSelectionAction(
    id: id,
    tooltip: label,
    icon: icon,
    colour: colour,
    onPressed: enabled ? () => host.change(next()) : null,
  );
  BoardSelectionAction menu(
    String id,
    String label,
    IconData icon,
    List<BoardSelectionAction> entries,
  ) => BoardSelectionAction(id: id, tooltip: label, icon: icon, menu: entries);
  final align = [
    for (final (side, label) in const [
      (BoardAlign.left, 'Align left'),
      (BoardAlign.centre, 'Align centre'),
      (BoardAlign.right, 'Align right'),
      (BoardAlign.top, 'Align top'),
      (BoardAlign.middle, 'Align middle'),
      (BoardAlign.bottom, 'Align bottom'),
    ])
      entry('align-${side.name}', label, () => board.alignCards(cards, side)),
  ];
  final distribute = [
    entry(
      'distribute-across',
      'Distribute across',
      () => board.distributeCards(cards),
      enabled: cards.length > 2,
    ),
    entry(
      'distribute-down',
      'Distribute down',
      () => board.distributeCards(cards, down: true),
      enabled: cards.length > 2,
    ),
  ];
  final size = [
    entry(
      'same-width',
      'Same width',
      () => board.sameSizeCards(cards, height: false),
    ),
    entry(
      'same-height',
      'Same height',
      () => board.sameSizeCards(cards, width: false),
    ),
    entry(
      'same-size',
      'Same width and height',
      () => board.sameSizeCards(cards),
    ),
  ];
  final tidy = entry(
    'tidy',
    'Tidy',
    () => board.tidyCards(cards),
    icon: Icons.auto_awesome_mosaic_outlined,
  );
  final grouped =
      board.cards.any((c) => items.contains(c.id) && c.group != null) ||
      board.strokes.any((s) => items.contains(s.id) && s.group != null);
  final group = [
    if (items.length > 1) ...[
      entry('group-make', 'Group', () => board.groupItems(items)),
      entry(
        'ungroup',
        'Ungroup',
        () => board.ungroupItems(items),
        enabled: grouped,
      ),
    ],
  ];
  final order = [
    entry('front', 'Bring to front', () => board.bringToFront(cards)),
    entry('back', 'Send to back', () => board.sendToBack(cards)),
  ];
  final lock = [
    entry('lock-on', 'Lock', () => board.setLocked(items, true)),
    entry('lock-off', 'Unlock', () => board.setLocked(items, false)),
  ];
  final colour = menu('colour', 'Colour', Icons.palette_outlined, [
    entry(
      'colour-none',
      'No colour',
      () => colourBoardItems(board, items, null),
    ),
    for (final (id, label, hex) in boardColours)
      entry(
        'colour-$id',
        label,
        () => colourBoardItems(board, items, hex),
        colour: boardHexColor(hex),
      ),
  ]);
  final many = cards.length > 1;
  final by = boardArrangeByActions(host);
  if (!wide) {
    return [
      if (many)
        menu('arrange', 'Arrange', Icons.align_horizontal_left, [
          ...align,
          ...distribute,
          ...size,
          tidy,
          ...by,
        ]),
      menu('layers', 'Group, order and lock', Icons.layers_outlined, [
        ...group,
        ...order,
        ...lock,
      ]),
      colour,
    ];
  }
  return [
    if (many) ...[
      menu('align', 'Align', Icons.align_horizontal_left, align),
      menu('distribute', 'Distribute', Icons.horizontal_distribute, distribute),
      menu('size', 'Same size', Icons.aspect_ratio, size),
      menu('tidy-menu', 'Tidy', Icons.auto_awesome_mosaic_outlined, [
        tidy,
        ...by,
      ]),
    ],
    if (group.isNotEmpty)
      menu('group', 'Group and ungroup', Icons.layers_outlined, group),
    menu('order', 'Front and back', Icons.flip_to_front, order),
    menu('lock', 'Lock and unlock', Icons.lock_outline, lock),
    colour,
  ];
}

/// The one bar of a selection, in one row.
class BoardSelectionBar extends StatelessWidget {
  const BoardSelectionBar({super.key, required this.host});

  final BoardSelectionHost host;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: Padding(
      padding: const EdgeInsets.all(kSpace8),
      // A tap on the bar itself is not a tap on the empty board.
      child: GestureDetector(
        onTap: () {},
        excludeFromSemantics: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= _wideBar;
            final [more, ...edit] = boardSelectionActions(host);
            return BoardBar(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _button(more),
                  if (wide) ...edit.map(_button),
                  ...boardArrangeActions(host, wide: wide).map(_button),
                  ...boardPictureActions(host, context).map(_button),
                  ...boardShapeActions(host).map(_button),
                  if (!wide)
                    _button(
                      BoardSelectionAction(
                        id: 'edit',
                        tooltip: 'Selection actions',
                        icon: AppIcons.overflow,
                        menu: edit,
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    ),
  );

  Widget _button(BoardSelectionAction action) {
    final key = ValueKey('selection-${action.id}');
    final icon = action.icon;
    if (icon == null) {
      // Large text shortens the words rather than pushing menus off the bar.
      return Flexible(
        child: TextButton(
          key: key,
          onPressed: action.onPressed,
          child: Text(
            action.tooltip,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
    }
    if (action.menu.isEmpty) {
      return IconButton(
        key: key,
        tooltip: action.tooltip,
        onPressed: action.onPressed,
        icon: Icon(icon),
      );
    }
    return PopupMenuButton<BoardSelectionAction>(
      key: key,
      tooltip: action.tooltip,
      icon: Icon(icon),
      // Below its button, which stays in sight.
      position: PopupMenuPosition.under,
      onSelected: (entry) => entry.onPressed?.call(),
      itemBuilder: (_) => [
        for (final entry in action.menu)
          PopupMenuItem(
            key: ValueKey('selection-${entry.id}'),
            value: entry,
            enabled: entry.onPressed != null,
            child: entry.colour == null
                ? Text(entry.tooltip)
                : Row(
                    children: [
                      Icon(Icons.circle, color: entry.colour),
                      const SizedBox(width: kSpace8),
                      Text(entry.tooltip),
                    ],
                  ),
          ),
      ],
    );
  }
}

/// A drag that draws the selection box, taken only when [wanted] says so as
/// the button or finger goes down; otherwise the drag moves the board. It is
/// given where the pointer is, so a drag can also start on a selected stroke.
class BoardBoxGesture extends StatelessWidget {
  const BoardBoxGesture({
    super.key,
    required this.wanted,
    required this.onDown,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.child,
  });

  final bool Function(Offset at) wanted;
  final ValueChanged<Offset> onDown;
  final VoidCallback onStart;
  final ValueChanged<Offset> onUpdate;
  final VoidCallback onEnd;
  final Widget child;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    behavior: HitTestBehavior.opaque,
    excludeFromSemantics: true,
    gestures: {
      _BoxRecognizer: GestureRecognizerFactoryWithHandlers<_BoxRecognizer>(
        _BoxRecognizer.new,
        (recognizer) => recognizer
          ..wanted = wanted
          ..onDown = ((d) => onDown(d.localPosition))
          ..onStart = ((_) => onStart())
          ..onUpdate = ((d) => onUpdate(d.localPosition))
          ..onEnd = ((_) => onEnd()),
      ),
    },
    child: child,
  );
}

class _BoxRecognizer extends PanGestureRecognizer {
  late bool Function(Offset at) wanted;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      event is PointerDownEvent &&
      wanted(event.localPosition) &&
      super.isPointerAllowed(event);

  @override
  bool isPointerPanZoomAllowed(PointerPanZoomStartEvent event) => false;
}
