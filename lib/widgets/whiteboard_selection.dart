import 'dart:math' as math;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';

/// The surface of a bar that floats over a board (selection, pen, find): it
/// stands out from a light and a dark board alike.
class BoardBar extends StatelessWidget {
  const BoardBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      elevation: kElevation2,
      color: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusMedium),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: child,
    );
  }
}

/// The outline of a selected card, shape, frame or stroke.
BorderSide boardSelectionSide(BuildContext context) =>
    BorderSide(color: Theme.of(context).colorScheme.primary, width: 2);

/// What is selected on a board: any number of cards, strokes and frames, or
/// one link.
class BoardSelection {
  final cards = <String>{};
  final strokes = <String>{};
  final frames = <String>{};
  String? edge;

  /// Set by a long press, a Shift or Ctrl tap and a drag over empty board:
  /// the bar of the selection then shows even for one card.
  bool bar = false;

  /// "Select more" (phone): a tap adds a card or takes it out.
  bool more = false;

  /// The cards and strokes: what can be grouped, locked and coloured.
  Set<String> get items => {...cards, ...strokes};

  /// Everything selected but the link.
  Set<String> get every => {...cards, ...strokes, ...frames};

  bool get isEmpty => every.isEmpty && edge == null;

  /// The card, when it alone is selected.
  String? get single =>
      cards.length == 1 && every.length == 1 ? cards.first : null;

  bool contains(String id) => cards.contains(id);

  bool get showBar => every.isNotEmpty && (bar || more || every.length > 1);

  void clear() {
    cards.clear();
    strokes.clear();
    frames.clear();
    edge = null;
    bar = false;
    more = false;
  }

  /// Selects [id] and, with [board], the rest of its group.
  void only(String id, [Board? board]) {
    clear();
    cards.add(id);
    if (board != null) expand(board);
  }

  /// Adds or takes out [id] and, with [board], the rest of its group.
  void toggle(String id, [Board? board]) {
    edge = null;
    bar = true;
    if (!cards.contains(id)) {
      cards.add(id);
      if (board != null) expand(board);
    } else {
      final gone = board?.withGroupMembers({id}) ?? {id};
      cards.removeAll(gone);
      strokes.removeAll(gone);
    }
  }

  /// Takes in the whole group of everything selected.
  void expand(Board board) {
    final members = board.withGroupMembers(items);
    cards.addAll([
      for (final c in board.cards)
        if (members.contains(c.id)) c.id,
    ]);
    strokes.addAll([
      for (final s in board.strokes)
        if (members.contains(s.id)) s.id,
    ]);
  }

  /// Selects the stroke [id] alone and, with [board], the rest of its group.
  /// Its bar shows: a stroke has no other way to be changed.
  void onlyStroke(String id, [Board? board]) {
    clear();
    strokes.add(id);
    bar = true;
    if (board != null) expand(board);
  }

  /// Adds or takes out the stroke [id] and, with [board], the rest of its
  /// group.
  void toggleStroke(String id, [Board? board]) {
    edge = null;
    bar = true;
    if (!strokes.contains(id)) {
      strokes.add(id);
      if (board != null) expand(board);
    } else {
      final gone = board?.withGroupMembers({id}) ?? {id};
      cards.removeAll(gone);
      strokes.removeAll(gone);
      if (every.isEmpty) bar = false;
    }
  }

  void all(
    Iterable<String> ids, {
    Iterable<String> strokeIds = const [],
    Iterable<String> frameIds = const [],
  }) {
    edge = null;
    bar = true;
    cards
      ..clear()
      ..addAll(ids);
    strokes
      ..clear()
      ..addAll(strokeIds);
    frames
      ..clear()
      ..addAll(frameIds);
  }

  /// Selects what [ids] names on [board].
  void take(Board board, Set<String> ids) => all(
    [
      for (final c in board.cards)
        if (ids.contains(c.id)) c.id,
    ],
    strokeIds: [
      for (final s in board.strokes)
        if (ids.contains(s.id)) s.id,
    ],
    frameIds: [
      for (final f in board.frames)
        if (ids.contains(f.id)) f.id,
    ],
  );

  void link(String id) {
    clear();
    edge = id;
  }

  /// Forgets what [board] no longer has.
  void prune(Board board) {
    cards.retainAll({for (final card in board.cards) card.id});
    strokes.retainAll({for (final stroke in board.strokes) stroke.id});
    frames.retainAll({for (final frame in board.frames) frame.id});
    if (!board.edges.any((e) => e.id == edge)) edge = null;
    if (every.isEmpty) bar = more = false;
  }
}

/// The box around the points of [stroke]; null when it has none.
Rect? strokeBounds(BoardStroke stroke) {
  if (stroke.points.isEmpty) return null;
  var left = double.infinity, top = double.infinity;
  var right = -double.infinity, bottom = -double.infinity;
  for (final p in stroke.points) {
    left = math.min(left, p.x.toDouble());
    top = math.min(top, p.y.toDouble());
    right = math.max(right, p.x.toDouble());
    bottom = math.max(bottom, p.y.toDouble());
  }
  return Rect.fromLTRB(left, top, right, bottom);
}

/// The topmost stroke of [board] whose line passes within [slack] board units
/// (and half its own width) of [at]; null when there is none.
String? strokeAt(Board board, Offset at, double slack) {
  for (final stroke in board.strokes.reversed) {
    final reach = stroke.width / 2 + slack;
    final box = strokeBounds(stroke);
    if (box == null || !box.inflate(reach).contains(at)) continue;
    final points = [
      for (final p in stroke.points) Offset(p.x.toDouble(), p.y.toDouble()),
    ];
    if (points.length == 1 && (points.single - at).distance <= reach) {
      return stroke.id;
    }
    for (var i = 0; i + 1 < points.length; i++) {
      final a = points[i], line = points[i + 1] - a;
      final length = line.distanceSquared;
      final t = length == 0
          ? 0.0
          : (((at.dx - a.dx) * line.dx + (at.dy - a.dy) * line.dy) / length)
                .clamp(0.0, 1.0);
      if ((a + line * t - at).distance <= reach) return stroke.id;
    }
  }
  return null;
}

/// [board] without the cards [ids] and their links.
Board removeCards(Board board, Set<String> ids) =>
    ids.fold(board, (next, id) => next.removeCard(id));

/// Cards with the links between them, strokes and frames, as copied or
/// duplicated.
class BoardClip {
  BoardClip._(this.cards, this.edges, this.strokes, this.frames, this.text);

  factory BoardClip.of(
    Board board,
    Set<String> ids, {
    String Function(String id)? titleOf,
  }) {
    final cards = [
      for (final card in board.cards)
        if (ids.contains(card.id)) card,
    ];
    final frames = [
      for (final frame in board.frames)
        if (ids.contains(frame.id)) frame,
    ];
    // Never empty: copied pen lines alone must still replace what the system
    // clipboard held, or that older text would be pasted in their place.
    final text = [
      for (final c in cards) titleOf?.call(c.id) ?? c.text ?? c.id,
      for (final f in frames)
        if (f.title.isNotEmpty) f.title,
    ].join('\n');
    return BoardClip._(
      cards,
      [
        for (final edge in board.edges)
          if (ids.contains(edge.from) && ids.contains(edge.to)) edge,
      ],
      [
        for (final stroke in board.strokes)
          if (ids.contains(stroke.id)) stroke,
      ],
      frames,
      text.isNotEmpty
          ? text
          : cards.isEmpty && frames.isEmpty
          ? 'Drawing'
          : 'Whiteboard selection',
    );
  }

  /// What was last copied, on any board of this run.
  static BoardClip? copied;

  final List<BoardCard> cards;
  final List<BoardEdge> edges;
  final List<BoardStroke> strokes;
  final List<BoardFrame> frames;

  /// What goes to the system clipboard, for pasting outside a board: the
  /// titles of the cards and frames, or "Drawing" for pen lines alone.
  final String text;

  bool get isEmpty => cards.isEmpty && strokes.isEmpty && frames.isEmpty;

  /// The top left corner and size of everything together.
  Rect get bounds => [
    for (final c in cards) _rect(c.x, c.y, c.w, c.h),
    for (final f in frames) _rect(f.x, f.y, f.w, f.h),
    for (final s in strokes)
      for (final p in s.points) _rect(p.x, p.y, 0, 0),
  ].reduce((a, b) => a.expandToInclude(b));

  static Rect _rect(num x, num y, num w, num h) =>
      Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble());

  /// [board] with a copy of the clip moved by [by] (on the 8 px grid), and
  /// the new ids. [stamp] makes the new ids unique. Copies of a group make a
  /// group of their own.
  (Board, Set<String>) addTo(Board board, Offset by, String stamp) {
    final dx = (by.dx / 8).round() * 8, dy = (by.dy / 8).round() * 8;
    final ids = <String, String>{};
    final added = <String>{};
    final groups = <String, String>{};
    String? group(String? old) => old == null
        ? null
        : groups.putIfAbsent(old, () => '$stamp-g${groups.length}');
    var next = board;
    for (final card in cards) {
      final id = ids[card.id] = '$stamp-${ids.length}';
      added.add(id);
      next = next.addCard(
        BoardCard.fromJson({
          ...card.toJson(),
          'id': id,
          'x': card.x + dx,
          'y': card.y + dy,
        }).withGroup(group(card.group)),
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
    for (var i = 0; i < strokes.length; i++) {
      final id = '$stamp-s$i';
      added.add(id);
      final points = [
        for (final p in strokes[i].points)
          InkPoint(p.x + dx, p.y + dy, p.pressure),
      ];
      next = next.addStroke(
        strokes[i]
            .withPoints(points, id: id)
            .withGroup(group(strokes[i].group)),
      );
    }
    if (frames.isNotEmpty) {
      final copies = [
        for (var i = 0; i < frames.length; i++)
          BoardFrame.fromJson({
            ...frames[i].toJson(),
            'id': '$stamp-f$i',
            'x': frames[i].x + dx,
            'y': frames[i].y + dy,
          }),
      ];
      added.addAll(copies.map((f) => f.id));
      next = Board.fromJson({
        ...next.toJson(),
        'frames': [for (final f in next.frames.followedBy(copies)) f.toJson()],
      });
    }
    return (next, added);
  }
}

/// The box dragged over empty board.
class BoardMarquee {
  BoardMarquee(this.from, this.kept) : to = from;

  final Offset from;
  Offset to;

  /// Selected before the drag and kept (Shift held, or Select more).
  final Set<String> kept;

  Rect get rect => Rect.fromPoints(from, to);

  /// The cards and pen strokes whose boxes the box touches, and [kept].
  Set<String> pick(Board board) => {
    ...kept,
    for (final s in board.strokes)
      if (strokeBounds(s) case final box?
          when rect.inflate(0.5).overlaps(box.inflate(0.5)))
        s.id,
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

  /// A change asked for later, by an Undo message: it is made on the board as
  /// it is then, also when this view was left meanwhile.
  void changeLater(Board Function(Board now) make);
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
    this.onPressed,
    this.icon,
    this.menu = const [],
    this.colour,
  });

  final String id;
  final String tooltip;

  /// Null shows [tooltip] as a text button.
  final IconData? icon;

  /// In a [menu], null greys the entry.
  final VoidCallback? onPressed;

  /// The entries of a button that opens a menu.
  final List<BoardSelectionAction> menu;

  /// A colour shown beside a menu entry.
  final Color? colour;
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
