import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  const five = ['backlog', 'todo', 'doing', 'review', 'done'];

  test('a new board defaults to five columns (W67.A2-6)', () {
    expect(const BoardColumns().values, five);
    expect(const Board(id: 'b', title: 'B').columns.values, five);
  });

  test('a saved board keeps its own columns', () {
    final board = Board.fromJson({
      'id': 'b',
      'title': 'B',
      'columns': {
        'field': 'status',
        'values': ['todo', 'doing', 'done'],
      },
    });
    expect(board.columns.values, ['todo', 'doing', 'done']);
    final custom = Board.fromJson({
      'id': 'c',
      'title': 'C',
      'columns': {
        'values': ['todo', 'blocked', 'done'],
      },
    });
    expect(custom.columns.values, ['todo', 'blocked', 'done']);
  });

  test('a board file with no columns key keeps the three legacy columns', () {
    expect(Board.fromJson({'id': 'x', 'title': 'X'}).columns.values, [
      'todo',
      'doing',
      'done',
    ]);
    expect(
      Board.fromJson({
        'id': 'x',
        'title': 'X',
        'columns': {'field': 'status'},
      }).columns.values,
      ['todo', 'doing', 'done'],
    );
  });

  test('a new board survives a JSON round trip with its five columns', () {
    final json = const Board(id: 'b', title: 'B').toJson();
    expect(Board.fromJson(json).columns.values, five);
  });

  test('column labels are human', () {
    expect(
      {for (final id in five) id: boardColumnLabel(id)},
      {
        'backlog': 'Backlog',
        'todo': 'Todo',
        'doing': 'In progress',
        'review': 'Review',
        'done': 'Done',
      },
    );
    expect(boardColumnLabel('blocked'), 'Blocked');
  });
}
