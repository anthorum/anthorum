import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'whiteboard_card_look.dart' show boardHexColor;
import 'whiteboard_items.dart';
import 'whiteboard_pictures.dart';
import 'whiteboard_selection.dart';
import 'whiteboard_shapes.dart';

export 'whiteboard_items.dart';

/// Below this width the bar keeps one menu for each kind of action, so it
/// stays one row.
const _wideBar = 720.0;

/// The menus that arrange, group, order, lock and colour the selection.
List<BoardSelectionAction> boardArrangeActions(
  BoardSelectionHost host, {
  required bool wide,
}) {
  final board = host.board;
  final cards = {...host.selection.cards};
  final items = host.selection.items;
  if (items.isEmpty) return const [];
  // Locked ones stay as they are: an entry that would change none is grey.
  final free = board.cards
      .where((c) => cards.contains(c.id) && !c.locked)
      .length;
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
      entry(
        'align-${side.name}',
        label,
        () => board.alignCards(cards, side),
        enabled: free > 1,
      ),
  ];
  final distribute = [
    entry(
      'distribute-across',
      'Distribute across',
      () => board.distributeCards(cards),
      enabled: free > 2,
    ),
    entry(
      'distribute-down',
      'Distribute down',
      () => board.distributeCards(cards, down: true),
      enabled: free > 2,
    ),
  ];
  final size = [
    entry(
      'same-width',
      'Same width',
      () => board.sameSizeCards(cards, height: false),
      enabled: free > 1,
    ),
    entry(
      'same-height',
      'Same height',
      () => board.sameSizeCards(cards, width: false),
      enabled: free > 1,
    ),
    entry(
      'same-size',
      'Same width and height',
      () => board.sameSizeCards(cards),
      enabled: free > 1,
    ),
  ];
  final tidy = entry(
    'tidy',
    'Tidy',
    () => board.tidyCards(cards),
    enabled: free > 1,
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
    entry(
      'front',
      'Bring to front',
      () => board.bringToFront(cards),
      enabled: free > 0,
    ),
    entry(
      'back',
      'Send to back',
      () => board.sendToBack(cards),
      enabled: free > 0,
    ),
  ];
  // Only what changes something: both when some items are locked, some not.
  final locked = lockedBoardItems(board, items).length;
  final unlocked = locked < items.length;
  final lock = [
    if (unlocked) entry('lock-on', 'Lock', () => board.setLocked(items, true)),
    if (locked > 0)
      entry('lock-off', 'Unlock', () => board.setLocked(items, false)),
  ];
  final colour = menu('colour', 'Colour', Icons.palette_outlined, [
    entry(
      'colour-none',
      'No colour',
      () => colourBoardItems(board, items, null),
      enabled: unlocked,
    ),
    for (final (id, label, hex) in boardColours)
      entry(
        'colour-$id',
        label,
        () => colourBoardItems(board, items, hex),
        enabled: unlocked,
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
