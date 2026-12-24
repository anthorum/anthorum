import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart';

/// Undo and redo of what is on a board: cards, frames, links and
/// pen strokes. The view (pan and zoom) and the title are not part of it.
class BoardHistory {
  static const _limit = 100;

  final _past = <Board>[];
  final _future = <Board>[];
  Board? _start;

  bool get canUndo => _past.isNotEmpty;
  bool get canRedo => _future.isNotEmpty;

  /// Keeps [before] as a step when [after] has other content.
  void push(Board before, Board after) {
    if (_content(before) == _content(after)) return;
    _past.add(before);
    if (_past.length > _limit) _past.removeAt(0);
    _future.clear();
  }

  /// A drag changes the board many times and is one step: [start] when it
  /// begins, [end] when the finger or button lifts.
  void start(Board board) => _start = board;

  void end(Board board) {
    final before = _start;
    _start = null;
    if (before != null) push(before, board);
  }

  /// [now] as it was one step back, or null when there is none.
  Board? undo(Board now) => _step(_past, _future, now);

  Board? redo(Board now) => _step(_future, _past, now);

  void clear() {
    _past.clear();
    _future.clear();
    _start = null;
  }

  Board? _step(List<Board> from, List<Board> to, Board now) {
    if (from.isEmpty) return null;
    final then = from.removeLast().toJson();
    to.add(now);
    final json = {
      ...now.toJson(),
      'schema': then['schema'],
      for (final part in _parts) part: then[part] ?? const [],
    };
    // A board that had no palette gets no `palette` key back.
    then[_palette] == null
        ? json.remove(_palette)
        : json[_palette] = then[_palette];
    return Board.fromJson(json);
  }

  static const _parts = ['cards', 'frames', 'edges', 'strokes'];
  static const _palette = 'palette';

  static String _content(Board board) {
    final json = board.toJson();
    return jsonEncode([
      for (final part in [..._parts, _palette]) json[part],
    ]);
  }
}
