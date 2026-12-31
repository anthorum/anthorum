import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

BoardStroke line(String id, {bool locked = false}) => BoardStroke(
  id: id,
  points: const [InkPoint(0, 0, 0.2), InkPoint(100, 0, 0.8)],
  locked: locked,
);

const card = BoardCard(id: 'c', type: 'text', text: 'a');

Board board(List<BoardStroke> strokes) =>
    Board(id: 'b', title: 'B', layout: 'free', cards: [card], strokes: strokes);

List<List<num>> xs(Board b) => [
  for (final s in b.strokes) [for (final p in s.points) p.x],
];

void main() {
  test('strokes, groups and locks survive a round trip', () {
    final text = encodeBoard(
      board([
        const BoardStroke(
          id: 's',
          tool: 'highlighter',
          color: '#ff0',
          width: 12,
          points: [InkPoint(1.5, 2, 0.4)],
          dash: true,
          group: 'g1',
          locked: true,
          extra: {'later': 1},
        ),
      ]).setLocked({'c'}, true),
    );
    final read = parseBoard(text);
    final s = read.strokes.single;
    expect(
      (s.id, s.tool, s.color, s.width, s.dash, s.group, s.locked),
      ('s', 'highlighter', '#ff0', 12, true, 'g1', true),
    );
    expect(s.points.single.toJson(), [1.5, 2, 0.4]);
    expect(s.extra, {'later': 1});
    expect(read.cards.single.locked, isTrue);
    expect(encodeBoard(read), text);
  });

  test('the points of a stroke are on one line, in a small file', () {
    final drawn = Board(
      id: 'b',
      title: 'B',
      layout: 'free',
      cards: [
        for (var i = 0; i < 300; i++)
          BoardCard(id: 'c$i', type: 'text', text: 'card $i', x: i * 8, y: 40),
      ],
      strokes: [
        for (var i = 0; i < 200; i++)
          BoardStroke(
            id: 's$i',
            points: [
              for (var p = 0; p < 60; p++)
                // Whole numbers: with the pen's two decimals this board is
                // about 342 KB.
                InkPoint(1000 + p, 2000 + i, 0.5),
            ],
          ),
      ],
    );
    final text = encodeBoard(drawn);
    expect(text.length, lessThan(300 * 1024));
    expect(
      RegExp(r'^ +"points": \[\[.*\]\],?$', multiLine: true).allMatches(text),
      hasLength(200),
    );
    expect(parseBoard(text).toJson(), drawn.toJson());
    // A file written before, a line for each number, still reads.
    final old = const JsonEncoder.withIndent('  ').convert(drawn.toJson());
    expect(parseBoard(old).toJson(), drawn.toJson());
  });

  test('a board without strokes writes byte-equal', () {
    for (final extra in <Map<String, Object?>>[
      {},
      {'strokes': <Object?>[]},
      {'strokes': 'other'},
    ]) {
      final text = encodeBoard(
        Board(
          id: 'b',
          title: 'B',
          layout: 'free',
          extra: extra,
          cards: const [
            card,
            BoardCard(
              id: 'd',
              type: 'text',
              extra: {'group': 7, 'locked': false},
            ),
          ],
        ),
      );
      expect(encodeBoard(parseBoard(text)), text);
    }
    expect(encodeBoard(board([])), isNot(contains('strokes')));
  });

  test('other board changes keep strokes; erasing all drops the key', () {
    final b = board([line('s')]).moveCard('c', 8, 8);
    expect(b.strokes, hasLength(1));
    expect(b.removeStroke('s').toJson(), isNot(contains('strokes')));
  });

  test('the eraser cuts a part out of a stroke', () {
    final cut = board([line('s'), line('t', locked: true)]).eraseInk(50, 0, 10);
    expect(xs(cut), [
      [0, 40],
      [60, 100],
      [0, 100],
    ]);
    expect([for (final s in cut.strokes) s.id], ['s', 's-2', 't']);
    expect(cut.strokes.first.points.last.pressure, closeTo(0.44, 1e-9));
    expect(cut.removeStroke('t').strokes, hasLength(3));
  });

  test('the eraser at an end, over everything, or beside the line', () {
    final b = board([line('s')]);
    expect(xs(b.eraseInk(0, 0, 10)), [
      [10, 100],
    ]);
    expect(b.eraseInk(50, 0, 200).strokes, isEmpty);
    expect(identical(b.eraseInk(50, 10, 10), b), isTrue);
    expect(identical(b.eraseInk(50, 0, 10, ids: {'x'}), b), isTrue);
  });

  test('the eraser cuts across points and removes a dot', () {
    final b = board([
      const BoardStroke(
        id: 's',
        points: [InkPoint(0, 0), InkPoint(50, 0), InkPoint(100, 0)],
      ),
      const BoardStroke(id: 'dot', points: [InkPoint(50, 0)]),
    ]);
    expect(xs(b.eraseInk(50, 0, 10)), [
      [0, 40],
      [60, 100],
    ]);
  });

  test('thinning keeps corners, ends and pressure changes', () {
    const points = [
      InkPoint(0, 0),
      InkPoint(10, 0.1),
      InkPoint(20, 0),
      InkPoint(20, 10),
      InkPoint(20, 20, 0.9),
      InkPoint(20, 30),
      InkPoint(20, 40),
    ];
    expect(thinPoints(points), [
      for (final i in [0, 2, 3, 4, 5, 6]) points[i],
    ]);
  });

  test('group, merge and ungroup across cards and strokes', () {
    var b = board([line('s'), line('t'), line('u')]).groupItems({'c', 's'});
    expect(b.cards.single.group, 'g1');
    expect(b.withGroupMembers({'s'}), {'s', 'c'});
    b = b.groupItems({'s', 't'});
    expect(b.withGroupMembers({'t'}), {'c', 's', 't'});
    expect(b.strokes.last.group, isNull);
    b = b.ungroupItems({'c'});
    expect(b.cards.single.group, isNull);
    expect(b.strokes.map((s) => s.group), [null, null, null]);
    expect(identical(b.groupItems({'s'}), b), isTrue);
  });

  test('a damaged point, palette, group or lock does not hide the board', () {
    final read = parseBoard('''
{"schema": 2, "id": "b", "title": "Plan", "layout": "free",
 "palette": {"red": 1},
 "cards": [{"id": "c", "type": "text", "group": 7, "locked": "yes"}],
 "strokes": [
  {"id": "s", "points": [[1], [2, 3], "x", [4, "y"], [5, 6, "hard"], null,
    [7, 8, 0.9]], "group": ["g"], "locked": 1, "width": "wide", "tool": 3},
  {"id": "gone", "points": [[1]]},
  {"id": "none", "points": "many"},
  {"id": "t", "points": [[0, 0], [9, 9]]}
 ]}''');
    expect(read.cards.single.id, 'c');
    expect((read.cards.single.group, read.cards.single.locked), (null, false));
    expect(read.palette, isEmpty);
    expect(read.strokes.map((s) => s.id), ['s', 't']);
    final s = read.strokes.first;
    expect(
      [for (final p in s.points) p.toJson()],
      [
        [2, 3, 0.5],
        [5, 6, 0.5],
        [7, 8, 0.9],
      ],
    );
    expect((s.group, s.locked, s.width, s.tool), (null, false, 2, 'pen'));
    expect(() => encodeBoard(read), returnsNormally);
  });

  test('a locked card or stroke is not grouped and keeps its group', () {
    var b = board([line('s'), line('t', locked: true)]);
    // Only one thing is free: no group.
    expect(identical(b.groupItems({'c', 't'}), b), isTrue);
    b = b.groupItems({'c', 's', 't'});
    expect(b.cards.single.group, 'g1');
    expect(b.strokes.map((s) => s.group), ['g1', null]);
    b = b.setLocked({'s'}, true).ungroupItems({'c', 's'});
    expect(b.cards.single.group, isNull);
    expect(b.strokes.first.group, 'g1');
  });
}
