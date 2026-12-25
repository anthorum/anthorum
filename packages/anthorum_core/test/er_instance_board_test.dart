import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef _row(
  String id,
  String kind,
  String title, {
  Map<String, Object?> properties = const {},
}) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: title,
  kind: kind,
  outgoingLinks: const [],
  properties: properties,
);

final _ontology = Ontology([
  {
    'classes': {
      'lab': {
        'fields': ['capacity', 'location', 'label'],
      },
      'place': {
        'fields': ['name'],
      },
    },
    'slots': {
      'capacity': {'type': 'number'},
      'location': {'type': 'entity', 'range': 'place', 'max': 1},
      'label': {'type': 'string'},
      'name': {'type': 'string'},
    },
  },
]);

void main() {
  test('builds a record card per row with values and relation edges', () {
    final board = erInstanceBoard([
      _row(
        'r1',
        'lab',
        'Optics',
        properties: {'capacity': '12', 'location': '[[p1|Hall]]'},
      ),
      _row('p1', 'place', 'Hall'),
    ], _ontology);

    expect(board.id, 'er-instances');
    expect(board.title, 'Rows');
    expect(board.layout, 'free');
    expect(board.cards.map((card) => card.id), ['p1', 'r1']);
    final cardsById = {for (final card in board.cards) card.id: card};
    expect(cardsById['r1']!.type, 'record');
    expect(cardsById['r1']!.text, 'Optics');
    expect(cardsById['r1']!.ref, 'r1');
    expect(cardsById['r1']!.extra, {
      'rows': ['capacity: 12', 'location: Hall'],
      'sections': [],
    });
    expect(board.edges, hasLength(1));
    expect(board.edges.single.toJson(), {
      'id': 'r1.location.p1',
      'from': 'r1',
      'to': 'p1',
      'label': 'location',
      'head': 'crow-one',
      'tail': 'none',
    });
  });

  test('leaves fields with no value out of card rows', () {
    final board = erInstanceBoard([
      _row('r1', 'lab', 'Optics', properties: {'capacity': ''}),
    ], _ontology);

    expect(board.cards.single.extra, {'rows': [], 'sections': []});
  });

  test('empty rows produce an empty board', () {
    final board = erInstanceBoard([], _ontology);

    expect(board.id, 'er-instances');
    expect(board.title, 'Rows');
    expect(board.layout, 'free');
    expect(board.cards, isEmpty);
    expect(board.edges, isEmpty);
  });

  test('round trips through board JSON', () {
    final board = erInstanceBoard([
      _row('r1', 'lab', 'Optics', properties: {'capacity': '12'}),
    ], _ontology);

    expect(Board.fromJson(board.toJson()).toJson(), board.toJson());
  });

  test('returns equal board JSON on repeated calls', () {
    final rows = [
      _row('r1', 'lab', 'Optics', properties: {'capacity': '12'}),
      _row('p1', 'place', 'Hall'),
    ];

    expect(
      erInstanceBoard(rows, _ontology).toJson(),
      erInstanceBoard(rows, _ontology).toJson(),
    );
  });
}
