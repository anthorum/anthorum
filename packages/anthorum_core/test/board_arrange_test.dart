import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

BoardCard card(String id, num x, num y, num w, num h, {bool locked = false}) =>
    BoardCard(id: id, type: 'text', x: x, y: y, w: w, h: h, locked: locked);

// Three boxes of different sizes and a locked one far outside them.
final board = Board(
  id: 'b',
  title: 'B',
  layout: 'free',
  cards: [
    card('a', 0, 0, 100, 40),
    card('l', -500, -500, 900, 900, locked: true),
    card('b', 130, 100, 60, 80),
    card('c', 400, 300, 200, 120),
  ],
);
const all = {'a', 'b', 'c', 'l'};

Map<String, List<num>> boxes(Board b) => {
  for (final c in b.cards)
    if (c.id != 'l') c.id: [c.x, c.y, c.w, c.h],
};

void expectLocked(Board b) {
  final l = b.cards.singleWhere((c) => c.id == 'l');
  expect([l.x, l.y, l.w, l.h], [-500, -500, 900, 900]);
}

void main() {
  void check(Board result, Map<String, List<num>> expected) {
    expect(boxes(result), expected);
    expectLocked(result);
  }

  test('align', () {
    List<num> at(BoardAlign align, {required bool across}) {
      final result = board.alignCards(all, align);
      expectLocked(result);
      return [
        for (final id in ['a', 'b', 'c']) boxes(result)[id]![across ? 0 : 1],
      ];
    }

    expect(at(BoardAlign.left, across: true), [0, 0, 0]);
    expect(at(BoardAlign.centre, across: true), [250, 270, 200]);
    expect(at(BoardAlign.right, across: true), [500, 540, 400]);
    expect(at(BoardAlign.top, across: false), [0, 0, 0]);
    expect(at(BoardAlign.middle, across: false), [190, 170, 150]);
    expect(at(BoardAlign.bottom, across: false), [380, 340, 300]);
  });

  test('distribute across and down', () {
    // Gaps: (600 - 360) / 2 = 120 across, (420 - 240) / 2 = 90 down.
    check(board.distributeCards(all), {
      'a': [0, 0, 100, 40],
      'b': [220, 100, 60, 80],
      'c': [400, 300, 200, 120],
    });
    check(board.distributeCards(all, down: true), {
      'a': [0, 0, 100, 40],
      'b': [130, 130, 60, 80],
      'c': [400, 300, 200, 120],
    });
  });

  test('same width, height, size', () {
    check(board.sameSizeCards(all, height: false), {
      'a': [0, 0, 200, 40],
      'b': [130, 100, 200, 80],
      'c': [400, 300, 200, 120],
    });
    check(board.sameSizeCards(all, width: false), {
      'a': [0, 0, 100, 120],
      'b': [130, 100, 60, 120],
      'c': [400, 300, 200, 120],
    });
    check(board.sameSizeCards(all), {
      'a': [0, 0, 200, 120],
      'b': [130, 100, 200, 120],
      'c': [400, 300, 200, 120],
    });
  });

  test('tidy into rows', () {
    check(board.tidyCards(all), {
      'a': [0, 0, 100, 40],
      'b': [116, 0, 60, 80],
      'c': [0, 96, 200, 120],
    });
  });

  test('stack across and down', () {
    check(board.stackCards(all), {
      'a': [0, 0, 100, 40],
      'b': [116, 100, 60, 80],
      'c': [192, 300, 200, 120],
    });
    check(board.stackCards(all, down: true), {
      'a': [0, 0, 100, 40],
      'b': [130, 56, 60, 80],
      'c': [400, 152, 200, 120],
    });
  });

  test('front and back', () {
    List<String> ids(Board b) => [for (final c in b.cards) c.id];

    final front = board.bringToFront({'a', 'b', 'l'});
    expect(ids(front), ['l', 'c', 'a', 'b']);
    expectLocked(front);
    final back = board.sendToBack({'b', 'c', 'l'});
    expect(ids(back), ['b', 'c', 'a', 'l']);
    expectLocked(back);
  });

  test('arranging keeps pen strokes and unknown keys', () {
    final drawn = Board.fromJson({...board.toJson(), 'made-by': 'a newer app'})
        .addStroke(
          const BoardStroke(id: 's', points: [InkPoint(0, 0), InkPoint(9, 9)]),
        );
    final results = {
      'align': drawn.alignCards(all, BoardAlign.left),
      'distribute': drawn.distributeCards(all),
      'same size': drawn.sameSizeCards(all),
      'tidy': drawn.tidyCards(all),
      'stack': drawn.stackCards(all),
      'front': drawn.bringToFront({'a'}),
      'back': drawn.sendToBack({'c'}),
    };
    for (final MapEntry(:key, :value) in results.entries) {
      expect(value.strokes, hasLength(1), reason: key);
      expect(value.toJson()['made-by'], 'a newer app', reason: key);
    }
  });
}
