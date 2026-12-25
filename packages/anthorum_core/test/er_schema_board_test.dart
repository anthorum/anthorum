import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  final ontology = Ontology([
    {
      'classes': {
        'thing': {},
        'lab': {
          'label': 'Laboratory',
          'is_a': 'thing',
          'fields': ['capacity', 'location', 'members', 'note'],
        },
        'person': {'label': 'Person', 'is_a': 'thing'},
        'place': {'label': 'Place', 'is_a': 'thing'},
      },
      'slots': {
        'capacity': {'type': 'number'},
        'location': {'type': 'entity', 'range': 'place', 'max': 1},
        'members': {'type': 'entity', 'range': 'person'},
      },
    },
  ]);

  test('builds sorted record cards and schema edges', () {
    final board = erSchemaBoard(ontology, ['lab', 'person', 'place']);

    expect(board.toJson()['id'], 'er-schema');
    expect(board.toJson()['title'], 'Schema');
    expect(board.toJson()['layout'], 'free');
    expect(
      board.cards
          .map((card) => {'id': card.id, 'type': card.type, 'text': card.text})
          .toList(),
      [
        {'id': 'lab', 'type': 'record', 'text': 'Laboratory'},
        {'id': 'person', 'type': 'record', 'text': 'Person'},
        {'id': 'place', 'type': 'record', 'text': 'Place'},
      ],
    );
    expect(board.cards.first.extra['rows'], [
      'capacity: number',
      'location: place',
      'members: person[]',
      'note: string',
    ]);
    expect(board.cards.first.extra['sections'], isEmpty);
    expect(board.edges, hasLength(2));
  });

  test('places an edge target below its source', () {
    final board = erSchemaBoard(ontology, ['lab', 'person', 'place']);
    final lab = board.cards.firstWhere((card) => card.id == 'lab');
    final place = board.cards.firstWhere((card) => card.id == 'place');

    expect(lab.y, lessThan(place.y));
  });

  test('does not overlap cards', () {
    final cards = erSchemaBoard(ontology, ['lab', 'person', 'place']).cards;

    for (var i = 0; i < cards.length; i++) {
      for (var j = i + 1; j < cards.length; j++) {
        final a = cards[i];
        final b = cards[j];
        final overlaps =
            a.x < b.x + b.w &&
            b.x < a.x + a.w &&
            a.y < b.y + b.h &&
            b.y < a.y + a.h;
        expect(overlaps, isFalse, reason: '${a.id} overlaps ${b.id}');
      }
    }
  });

  test('returns an empty free-layout board for no kinds', () {
    final board = erSchemaBoard(ontology, []);

    expect(board.toJson()['id'], 'er-schema');
    expect(board.toJson()['title'], 'Schema');
    expect(board.toJson()['layout'], 'free');
    expect(board.cards, isEmpty);
    expect(board.edges, isEmpty);
  });

  test('round trips through board JSON', () {
    final board = erSchemaBoard(ontology, ['lab', 'person', 'place']);

    expect(Board.fromJson(board.toJson()).toJson(), board.toJson());
  });

  test('returns the same JSON on repeated calls', () {
    final first = erSchemaBoard(ontology, ['place', 'Lab', 'person', 'lab']);
    final second = erSchemaBoard(ontology, ['place', 'Lab', 'person', 'lab']);

    expect(first.toJson(), second.toJson());
  });
}
