// Surface: whiteboard
/// Find and view a board (WB.8): Fit to screen, Zoom to selection and Find.
library;

import 'dart:math' as math;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_search_field.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'whiteboard_selection.dart';

/// The menu entries of finding and sharing; their values start with `view:`.
List<PopupMenuEntry<String>> boardViewItems({
  required bool hasItems,
  required bool hasSelection,
}) => [
  const PopupMenuItem(value: 'view:find', child: Text('Find on whiteboard')),
  PopupMenuItem(
    value: 'view:fit',
    enabled: hasItems,
    child: const Text('Fit to screen'),
  ),
  PopupMenuItem(
    value: 'view:zoom',
    enabled: hasSelection,
    child: const Text('Zoom to selection'),
  ),
  PopupMenuItem(
    value: 'view:picture',
    enabled: hasItems,
    child: const Text('Export as picture'),
  ),
];

/// The box around the cards, frames and strokes [ids] of [board], or around
/// everything; null when there is nothing.
Rect? boardBounds(Board board, [Set<String>? ids]) {
  final wanted =
      ids ??
      {
        for (final c in board.cards) c.id,
        for (final f in board.frames) f.id,
        for (final s in board.strokes) s.id,
      };
  final clip = BoardClip.of(board, wanted);
  if (clip.cards.isEmpty &&
      clip.frames.isEmpty &&
      clip.strokes.every((s) => s.points.isEmpty)) {
    return null;
  }
  return clip.bounds;
}

/// The box around each group that has a selected card or stroke, by group id:
/// drawn as one outline, so a group shows as one thing.
Map<String, Rect> selectedGroupBoxes(Board board, BoardSelection selection) {
  final groups = {
    for (final c in board.cards)
      if (selection.cards.contains(c.id)) ?c.group,
    for (final s in board.strokes)
      if (selection.strokes.contains(s.id)) ?s.group,
  };
  return {
    for (final group in groups)
      group: ?boardBounds(board, {
        for (final c in board.cards)
          if (c.group == group) c.id,
        for (final s in board.strokes)
          if (s.group == group) s.id,
      }),
  };
}

/// The view that shows [bounds] (board units) in the middle of [view].
Matrix4 boardViewOf(
  Rect bounds,
  Size view, {
  required double origin,
  double maxZoom = 1,
}) {
  final zoom = math
      .min(
        (view.width - 2 * kSpace16) / math.max(1, bounds.width),
        (view.height - 2 * kSpace16) / math.max(1, bounds.height),
      )
      .clamp(0.1, maxZoom)
      .toDouble();
  final centre = bounds.center + Offset(origin, origin);
  return Matrix4.identity()
    ..translateByDouble(
      view.width / 2 - centre.dx * zoom,
      view.height / 2 - centre.dy * zoom,
      0,
      1,
    )
    ..scaleByDouble(zoom, zoom, zoom, 1);
}

/// The ids of the cards whose text or title has [query], in reading order.
List<String> findCards(
  Board board,
  String query,
  String Function(String id) titleOf,
) {
  final words = query.trim().toLowerCase();
  if (words.isEmpty) return const [];
  final found = [
    for (final card in board.cards)
      if (card.type != 'point' &&
          card.extra['role'] != 'year' &&
          '${titleOf(card.id)}\n${card.text ?? ''}'.toLowerCase().contains(
            words,
          ))
        card,
  ]..sort((a, b) => a.y != b.y ? a.y.compareTo(b.y) : a.x.compareTo(b.x));
  return [for (final card in found) card.id];
}

/// The search field over the board; [onShow] brings a found card into view.
class BoardFindBar extends StatefulWidget {
  const BoardFindBar({
    super.key,
    required this.board,
    required this.titleOf,
    required this.onShow,
    required this.onClose,
  });

  final Board board;
  final String Function(String id) titleOf;
  final ValueChanged<String> onShow;
  final VoidCallback onClose;

  @override
  State<BoardFindBar> createState() => _BoardFindBarState();
}

class _BoardFindBarState extends State<BoardFindBar> {
  final text = TextEditingController();
  final focus = FocusNode();
  int at = 0;

  List<String> get found => findCards(widget.board, text.text, widget.titleOf);

  void step(int by) {
    final ids = found;
    if (ids.isEmpty) return;
    setState(() => at = (at + by) % ids.length);
    widget.onShow(ids[at]);
  }

  @override
  void dispose() {
    text.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ids = found;
    return Align(
      alignment: Alignment.topCenter,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
        },
        child: BoardBar(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: kPickerPopoverWidth),
            child: Padding(
              padding: const EdgeInsets.only(left: kSpace12),
              child: Row(
                children: [
                  Expanded(
                    child: HintName(
                      controller: text,
                      hint: 'Find on whiteboard',
                      child: TextField(
                        key: const Key('board-find-field'),
                        controller: text,
                        focusNode: focus,
                        autofocus: true,
                        decoration: const InputDecoration(
                          hintText: 'Find on whiteboard',
                          border: InputBorder.none,
                          isDense: true,
                        ),
                        onChanged: (_) {
                          setState(() => at = 0);
                          if (found.firstOrNull case final id?) {
                            widget.onShow(id);
                          }
                        },
                        onSubmitted: (_) {
                          step(1);
                          focus.requestFocus();
                        },
                      ),
                    ),
                  ),
                  if (text.text.trim().isNotEmpty)
                    Text(
                      ids.isEmpty
                          ? 'None'
                          : '${at % ids.length + 1} of ${ids.length}',
                    ),
                  IconButton(
                    tooltip: 'Previous match',
                    onPressed: ids.isEmpty ? null : () => step(-1),
                    icon: const Icon(Icons.keyboard_arrow_up),
                  ),
                  IconButton(
                    tooltip: 'Next match',
                    onPressed: ids.isEmpty ? null : () => step(1),
                    icon: const Icon(Icons.keyboard_arrow_down),
                  ),
                  IconButton(
                    tooltip: 'Close find',
                    onPressed: widget.onClose,
                    icon: const Icon(AppIcons.close),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
