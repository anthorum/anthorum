import 'dart:math' as math;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:material_ui/material_ui.dart';

import 'app_icons.dart';
import 'constants.dart';

/// What is selected on a board: any number of cards, or one link.
class BoardSelection {
  final cards = <String>{};
  String? edge;

  /// Set by a long press, a Shift or Ctrl tap and a drag over empty board:
  /// the bar of the selection then shows even for one card.
  bool bar = false;

  /// "Select more" (phone): a tap adds a card or takes it out.
  bool more = false;

  bool get isEmpty => cards.isEmpty && edge == null;

  /// The card, when exactly one is selected.
  String? get single => cards.length == 1 ? cards.first : null;

  bool contains(String id) => cards.contains(id);

  bool get showBar => cards.isNotEmpty && (bar || more || cards.length > 1);

  void clear() {
    cards.clear();
    edge = null;
    bar = false;
    more = false;
  }

  void only(String id) {
    clear();
    cards.add(id);
  }

  void toggle(String id) {
    edge = null;
    bar = true;
    if (!cards.remove(id)) cards.add(id);
  }

  void all(Iterable<String> ids) {
    edge = null;
    bar = true;
    cards
      ..clear()
      ..addAll(ids);
  }

  void link(String id) {
    clear();
    edge = id;
  }

  /// Forgets what [board] no longer has.
  void prune(Board board) {
    cards.retainAll({for (final card in board.cards) card.id});
    if (!board.edges.any((e) => e.id == edge)) edge = null;
    if (cards.isEmpty) bar = more = false;
  }
}

/// [board] without the cards [ids] and their links.
Board removeCards(Board board, Set<String> ids) =>
    ids.fold(board, (next, id) => next.removeCard(id));

/// Cards with the links between them, as copied or duplicated.
class BoardClip {
  BoardClip._(this.cards, this.edges, this.text);

  factory BoardClip.of(
    Board board,
    Set<String> ids, {
    String Function(String id)? titleOf,
  }) {
    final cards = [
      for (final card in board.cards)
        if (ids.contains(card.id)) card,
    ];
    return BoardClip._(
      cards,
      [
        for (final edge in board.edges)
          if (ids.contains(edge.from) && ids.contains(edge.to)) edge,
      ],
      cards.map((c) => titleOf?.call(c.id) ?? c.text ?? c.id).join('\n'),
    );
  }

  /// What was last copied, on any board of this run.
  static BoardClip? copied;

  final List<BoardCard> cards;
  final List<BoardEdge> edges;

  /// What goes to the system clipboard, for pasting outside a board.
  final String text;

  /// The top left corner and size of the cards together.
  Rect get bounds => cards
      .map(
        (c) => Rect.fromLTWH(
          c.x.toDouble(),
          c.y.toDouble(),
          c.w.toDouble(),
          c.h.toDouble(),
        ),
      )
      .reduce((a, b) => a.expandToInclude(b));

  /// [board] with a copy of the clip moved by [by] (on the 8 px grid), and
  /// the ids of the new cards. [stamp] makes the new ids unique.
  (Board, Set<String>) addTo(Board board, Offset by, String stamp) {
    final dx = (by.dx / 8).round() * 8, dy = (by.dy / 8).round() * 8;
    final ids = <String, String>{};
    var next = board;
    for (final card in cards) {
      final id = ids[card.id] = '$stamp-${ids.length}';
      next = next.addCard(
        BoardCard.fromJson({
          ...card.toJson(),
          'id': id,
          'x': card.x + dx,
          'y': card.y + dy,
        }),
      );
    }
    for (var i = 0; i < edges.length; i++) {
      next = next.addEdge(
        BoardEdge.fromJson({
          ...edges[i].toJson(),
          'id': '$stamp-e$i',
          'from': ids[edges[i].from],
          'to': ids[edges[i].to],
        }),
      );
    }
    return (next, ids.values.toSet());
  }
}

/// The box dragged over empty board.
class BoardMarquee {
  BoardMarquee(this.from, this.kept) : to = from;

  final Offset from;
  Offset to;

  /// Selected before the drag and kept (Shift or Ctrl held).
  final Set<String> kept;

  Rect get rect => Rect.fromPoints(from, to);

  Set<String> pick(Board board) => {
    ...kept,
    for (final c in board.cards)
      if (rect.overlaps(
        Rect.fromLTWH(
          c.x.toDouble(),
          c.y.toDouble(),
          math.max(1, c.w.toDouble()),
          math.max(1, c.h.toDouble()),
        ),
      ))
        c.id,
  };
}

/// What a button of the selection bar may use.
abstract interface class BoardSelectionHost {
  Board get board;
  BoardSelection get selection;

  /// Writes a changed board: saved, and one step to undo.
  void change(Board next);
  void selectAll();
  void toggleSelectMore();
  void duplicateSelected();
  void copySelected();
  void delete();
}

class BoardSelectionAction {
  const BoardSelectionAction({
    required this.id,
    required this.tooltip,
    required this.onPressed,
    this.icon,
  });

  final String id;
  final String tooltip;

  /// Null shows [tooltip] as a text button.
  final IconData? icon;
  final VoidCallback onPressed;
}

/// The one list of what can be done to a selection: later tools add their
/// button here.
List<BoardSelectionAction> boardSelectionActions(BoardSelectionHost host) => [
  BoardSelectionAction(
    id: 'more',
    tooltip: host.selection.more ? 'Done' : 'Select more',
    onPressed: host.toggleSelectMore,
  ),
  BoardSelectionAction(
    id: 'all',
    tooltip: 'Select all',
    icon: Icons.select_all,
    onPressed: host.selectAll,
  ),
  BoardSelectionAction(
    id: 'duplicate',
    tooltip: 'Duplicate selection',
    icon: Icons.library_add_outlined,
    onPressed: host.duplicateSelected,
  ),
  BoardSelectionAction(
    id: 'copy',
    tooltip: 'Copy selection',
    icon: Icons.content_copy,
    onPressed: host.copySelected,
  ),
  BoardSelectionAction(
    id: 'delete',
    tooltip: 'Delete selection',
    icon: AppIcons.delete,
    onPressed: host.delete,
  ),
];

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
        child: Card(
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final action in boardSelectionActions(host))
                if (action.icon case final icon?)
                  IconButton(
                    key: ValueKey('selection-${action.id}'),
                    tooltip: action.tooltip,
                    onPressed: action.onPressed,
                    icon: Icon(icon),
                  )
                else
                  TextButton(
                    key: ValueKey('selection-${action.id}'),
                    onPressed: action.onPressed,
                    child: Text(action.tooltip),
                  ),
            ],
          ),
        ),
      ),
    ),
  );
}
