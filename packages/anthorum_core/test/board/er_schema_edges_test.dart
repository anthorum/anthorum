import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

List<Map<String, Object?>> _json(List<BoardEdge> edges) => [
  for (final edge in edges) edge.toJson(),
];

void main() {
  final ontology = Ontology([
    {
      'classes': {
        'thing': {},
        'lab': {
          'is_a': 'thing',
          'fields': ['location', 'members'],
        },
        'person': {'is_a': 'thing'},
        'place': {'is_a': 'thing'},
        'room': {'is_a': 'lab'},
      },
      'slots': {
        'location': {'type': 'entity', 'range': 'place', 'max': 1},
        'members': {'type': 'entity', 'range': 'person'},
      },
    },
  ]);

  test('includes relationships whose endpoints are selected', () {
    expect(
      _json(erSchemaEdges(ontology, ['lab', 'person', 'place'])),
      _json([
        const BoardEdge(
          id: 'lab.location',
          from: 'lab',
          to: 'place',
          label: 'location',
          extra: {'head': 'crow-one', 'tail': 'none'},
        ),
        const BoardEdge(
          id: 'lab.members',
          from: 'lab',
          to: 'person',
          label: 'members',
          extra: {'head': 'crow-many', 'tail': 'none'},
        ),
      ]),
    );
  });

  test('skips entity slots whose range is not selected', () {
    expect(
      _json(erSchemaEdges(ontology, ['lab', 'place'])),
      _json([
        const BoardEdge(
          id: 'lab.location',
          from: 'lab',
          to: 'place',
          label: 'location',
          extra: {'head': 'crow-one', 'tail': 'none'},
        ),
      ]),
    );
  });

  test('includes an inheritance edge when the parent is selected', () {
    expect(
      _json(erSchemaEdges(ontology, ['room', 'lab'])),
      _json([
        const BoardEdge(
          id: 'room.is_a',
          from: 'room',
          to: 'lab',
          label: '',
          extra: {'head': 'inherit', 'tail': 'none'},
        ),
      ]),
    );
  });

  test('returns no edges for an empty selection', () {
    expect(erSchemaEdges(ontology, []), isEmpty);
  });

  test('lowercases and deduplicates selected kinds', () {
    expect(
      _json(erSchemaEdges(ontology, ['Lab', 'lab', 'PLACE'])),
      _json([
        const BoardEdge(
          id: 'lab.location',
          from: 'lab',
          to: 'place',
          label: 'location',
          extra: {'head': 'crow-one', 'tail': 'none'},
        ),
      ]),
    );
    expect(erSchemaEdges(ontology, ['Lab', 'lab']), isEmpty);
  });

  test('edge ids are unique', () {
    final edges = erSchemaEdges(ontology, ['lab', 'person', 'place']);
    expect(edges.map((edge) => edge.id).toSet().length, edges.length);
  });
}
