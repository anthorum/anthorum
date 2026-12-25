import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  test('one wrong-typed value does not make the board unreadable', () {
    final board = parseBoard(
      jsonEncode({
        'schema': 'two',
        'id': 'b',
        'title': 7,
        'layout': 'columns',
        'scope': {'entity': 5},
        'columns': {
          'field': 1,
          'values': ['todo', 2],
          'showCancelled': 'no',
        },
        'order': {
          'todo': ['a', 3, 'b'],
          'done': 'x',
        },
        'cards': [
          1,
          {'id': 'a', 'type': 'text'},
        ],
        'frames': 'none',
        'edges': [
          null,
          {'id': 'e', 'from': 'a', 'to': 'b', 'label': 4},
        ],
        'viewport': {'x': '1', 'y': 2, 'zoom': true},
      }),
    );
    expect(board.title, '');
    expect(board.scopeEntity, isNull);
    expect(board.toJson()['scope'], {'entity': 5});
    expect(board.columns.field, 'status');
    expect(board.columns.values, ['todo']);
    expect(board.columns.showCancelled, isFalse);
    expect(board.order, {
      'todo': ['a', 'b'],
      'done': <String>[],
    });
    expect(board.cards.single.id, 'a');
    expect(board.frames, isEmpty);
    expect(board.edges.single.label, '');
    final view = board.viewport;
    expect((view.x, view.y, view.zoom), (0, 2, 1));
    // The good entries are written back.
    expect(parseBoard(encodeBoard(board)).cards.single.id, 'a');
  });
}
