import 'package:test/test.dart';
import 'package:tylog_core/tylog_core.dart';

void main() {
  final people = <FamilyPerson>[
    (id: 'a', parents: <String>[], spouse: 'b'),
    (id: 'b', parents: <String>[], spouse: null),
    (id: 'c', parents: <String>['a', 'b'], spouse: null),
    (id: 'd', parents: <String>['a', 'b'], spouse: null),
  ];

  BoardCard card(Board board, String id) => board.cards.singleWhere((c) => c.id == id);
  Offset centre(BoardCard c) => Offset(c.x + c.w / 2, c.y + c.h / 2);

  test('person cards, then connector points', () {
    final board = familyBoard(
      people,
      titleOf: (id) => throw StateError('titleOf must not be called: $id'),
      bodyOf: (id) => throw StateError('bodyOf must not be called: $id'),
    );
    expect(board.id, 'family');
    expect(board.title, 'Family tree');
    expect(board.layout, 'free');
    expect(board.cards.where((c) => c.type == 'person').map((c) => c.id), ['a', 'b', 'c', 'd']);
    for (final c in board.cards) {
      if (c.type == 'person') {
        expect((c.w, c.h), (familyCardWidth, familyCardHeight));
      } else {
        expect(c.type, 'point');
        expect((c.w, c.h), (0, 0));
      }
    }
    expect(board.edges.every((e) => e.extra['head'] == 'none'), isTrue);
  });

  test('every connector is horizontal or vertical', () {
    final board = familyBoard(people, titleOf: (id) => id);
    for (final e in board.edges) {
      final a = centre(card(board, e.from)), b = centre(card(board, e.to));
      expect(a.dx == b.dx || a.dy == b.dy, isTrue, reason: e.id);
    }
  });

  test('partners are joined at mid height; a bar runs over the children', () {
    final board = familyBoard(people, titleOf: (id) => id);
    final a = card(board, 'a'), b = card(board, 'b'), u = card(board, 'u:a+b');
    expect(u.y, a.y + familyCardHeight / 2);
    expect(u.x, (centre(a).dx + centre(b).dx) / 2);
    final bar = card(board, 'u:a+b:bar');
    expect(bar.x, u.x);
    expect(bar.y, greaterThan(a.y + familyCardHeight));
    expect(bar.y, lessThan(card(board, 'c').y));
    expect(board.edges.map((e) => e.id), containsAll([
      'e:a>u:a+b',
      'e:b>u:a+b',
      'e:u:a+b>u:a+b:bar',
      'e:u:a+b>c',
      'e:u:a+b>d',
    ]));
    // Each child hangs from its own stop on the bar, straight above it.
    final stop = card(board, 'u:a+b:bar:c');
    expect(stop.x, centre(card(board, 'c')).dx);
    expect(stop.y, bar.y);
  });

  test('a single known parent drops straight from the card', () {
    final board = familyBoard([
      (id: 'p', parents: <String>[], spouse: null),
      (id: 'k', parents: <String>['p'], spouse: null),
    ], titleOf: (id) => id);
    expect(board.cards.map((c) => c.id), isNot(contains('u:p')));
    expect(board.edges.map((e) => e.id), contains('e:p>u:p:bar'));
  });

  test('bars in one row never overlap', () {
    final board = familyBoard([
      (id: 'a', parents: <String>[], spouse: null),
      (id: 'b', parents: <String>[], spouse: null),
      (id: 'c', parents: <String>[], spouse: null),
      (id: 'x1', parents: ['a', 'b'], spouse: null),
      (id: 'x2', parents: ['a', 'b'], spouse: null),
      (id: 'x3', parents: ['a', 'b'], spouse: null),
      (id: 'y1', parents: ['b', 'c'], spouse: null),
      (id: 'y2', parents: ['b', 'c'], spouse: null),
      (id: 'y3', parents: ['b', 'c'], spouse: null),
    ], titleOf: (id) => id);
    // Two bars at one height never share any stretch of x.
    final spans = <(num, num, num)>[];
    for (final bar in board.cards.where((c) => c.id.endsWith(':bar'))) {
      final xs = [
        bar.x,
        for (final c in board.cards)
          if (c.id.startsWith('${bar.id}:')) c.x,
      ];
      spans.add((bar.y, xs.reduce((a, b) => a < b ? a : b), xs.reduce((a, b) => a > b ? a : b)));
    }
    expect(spans, hasLength(2));
    final (y1, lo1, hi1) = spans[0];
    final (y2, lo2, hi2) = spans[1];
    expect(y1 != y2 || hi1 < lo2 || hi2 < lo1, isTrue);
  });

  test('a person without relatives has one card and no edges', () {
    final board = familyBoard([(id: 'solo', parents: <String>[], spouse: null)], titleOf: (id) => id);
    expect(board.cards.map((card) => card.id), ['solo']);
    expect(board.edges, isEmpty);
  });

  test('empty people produce an empty family board', () {
    final board = familyBoard([], titleOf: (id) => id);
    expect(board.cards, isEmpty);
    expect(board.edges, isEmpty);
  });

  test('board survives a JSON round trip and is deterministic', () {
    final board = familyBoard(people, titleOf: (id) => id);
    expect(Board.fromJson(board.toJson()).toJson(), board.toJson());
    expect(familyBoard(people.reversed.toList(), titleOf: (id) => id).toJson(), board.toJson());
  });
}

class Offset {
  const Offset(this.dx, this.dy);
  final num dx, dy;
}
