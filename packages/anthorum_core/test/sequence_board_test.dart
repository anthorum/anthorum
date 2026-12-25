import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/src/diagram/sequence_board.dart';

void main() {
  test('places participants, messages and lifelines in order', () {
    final board = sequenceBoard(
      ['A', 'B'],
      [
        (from: 'A', to: 'B', text: 'hi', reply: false),
        (from: 'B', to: 'A', text: 'ok', reply: true),
      ],
      id: 'conversation',
      title: 'Conversation',
    );

    expect(
      [board.id, board.title, board.layout],
      ['conversation', 'Conversation', 'free'],
    );
    expect(board.cards.map((card) => card.toJson()).toList(), [
      const BoardCard(
        id: 'A',
        type: 'note',
        text: 'A',
        x: 0,
        y: 0,
        w: 160,
        h: 48,
      ).toJson(),
      const BoardCard(
        id: 'B',
        type: 'note',
        text: 'B',
        x: 220,
        y: 0,
        w: 160,
        h: 48,
      ).toJson(),
      const BoardCard(
        id: 'm0a',
        type: 'point',
        x: 80,
        y: 88,
        w: 0,
        h: 0,
      ).toJson(),
      const BoardCard(
        id: 'm0b',
        type: 'point',
        x: 300,
        y: 88,
        w: 0,
        h: 0,
      ).toJson(),
      const BoardCard(
        id: 'm1a',
        type: 'point',
        x: 300,
        y: 138,
        w: 0,
        h: 0,
      ).toJson(),
      const BoardCard(
        id: 'm1b',
        type: 'point',
        x: 80,
        y: 138,
        w: 0,
        h: 0,
      ).toJson(),
    ]);
    expect(board.edges.map((edge) => edge.toJson()).toList(), [
      const BoardEdge(
        id: 'm0',
        from: 'm0a',
        to: 'm0b',
        label: 'hi',
        extra: {'head': 'arrow', 'style': 'solid'},
      ).toJson(),
      const BoardEdge(
        id: 'm1',
        from: 'm1a',
        to: 'm1b',
        label: 'ok',
        extra: {'head': 'open', 'style': 'dashed'},
      ).toJson(),
      const BoardEdge(
        id: 'l:A:0',
        from: 'A',
        to: 'm0a',
        extra: {'head': 'none', 'style': 'dashed'},
      ).toJson(),
      const BoardEdge(
        id: 'l:A:1',
        from: 'm0a',
        to: 'm1b',
        extra: {'head': 'none', 'style': 'dashed'},
      ).toJson(),
      const BoardEdge(
        id: 'l:B:0',
        from: 'B',
        to: 'm0b',
        extra: {'head': 'none', 'style': 'dashed'},
      ).toJson(),
      const BoardEdge(
        id: 'l:B:1',
        from: 'm0b',
        to: 'm1a',
        extra: {'head': 'none', 'style': 'dashed'},
      ).toJson(),
    ]);
  });

  test('adds message endpoints in first appearance order', () {
    final board = sequenceBoard([], [
      (from: 'C', to: 'D', text: 'hello', reply: false),
    ]);
    expect(board.cards.map((card) => card.id), ['C', 'D', 'm0a', 'm0b']);
    expect(board.cards.map((card) => card.x), [0, 220, 80, 300]);
    expect(
      [board.id, board.title, board.layout],
      ['sequence', 'Sequence', 'free'],
    );
  });

  test('with no messages contains only participants', () {
    final board = sequenceBoard(['A', 'B'], []);
    expect(board.cards.map((card) => card.id), ['A', 'B']);
    expect(board.edges, isEmpty);
  });

  test(
    'self message has coincident points and chains both on the lifeline',
    () {
      final board = sequenceBoard(
        ['A'],
        [(from: 'A', to: 'A', text: 'self', reply: false)],
      );
      expect(board.cards.map((card) => [card.id, card.x, card.y]), [
        ['A', 0, 0],
        ['m0a', 80, 88],
        ['m0b', 80, 88],
      ]);
      expect(board.edges.map((edge) => edge.toJson()).toList(), [
        const BoardEdge(
          id: 'm0',
          from: 'm0a',
          to: 'm0b',
          label: 'self',
          extra: {'head': 'arrow', 'style': 'solid'},
        ).toJson(),
        const BoardEdge(
          id: 'l:A:0',
          from: 'A',
          to: 'm0a',
          extra: {'head': 'none', 'style': 'dashed'},
        ).toJson(),
        const BoardEdge(
          id: 'l:A:1',
          from: 'm0a',
          to: 'm0b',
          extra: {'head': 'none', 'style': 'dashed'},
        ).toJson(),
      ]);
    },
  );

  test('board JSON round trips', () {
    final board = sequenceBoard(
      ['A', 'B'],
      [
        (from: 'A', to: 'B', text: 'hi', reply: false),
        (from: 'B', to: 'A', text: 'ok', reply: true),
      ],
    );
    expect(Board.fromJson(board.toJson()).toJson(), board.toJson());
  });
}
