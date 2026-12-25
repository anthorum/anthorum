import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef _row(
  String id,
  String kind, {
  Map<String, Object?> properties = const {},
}) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: id,
  kind: kind,
  outgoingLinks: const [],
  properties: properties,
);

List<Map<String, Object?>> _json(List<BoardEdge> edges) => [
  for (final edge in edges) edge.toJson(),
];

void main() {
  final ontology = Ontology([
    {
      'classes': {
        'lab': {
          'fields': ['location', 'members', 'label'],
        },
        'person': {},
        'place': {},
      },
      'slots': {
        'location': {'type': 'entity', 'range': 'place', 'max': 1},
        'members': {'type': 'entity', 'range': 'person'},
        'label': {'type': 'string'},
      },
    },
  ]);

  test('creates an edge for an entity link to another row', () {
    expect(
      _json(
        erInstanceEdges([
          _row('r1', 'lab', properties: {'location': '[[p1|Hall]]'}),
          _row('p1', 'place'),
        ], ontology),
      ),
      _json(const [
        BoardEdge(
          id: 'r1.location.p1',
          from: 'r1',
          to: 'p1',
          label: 'location',
          extra: {'head': 'crow-one', 'tail': 'none'},
        ),
      ]),
    );
  });

  test('creates one crow-many edge for each linked member', () {
    expect(
      _json(
        erInstanceEdges([
          _row('r1', 'lab', properties: {'members': '[[a1]] [[a2]]'}),
          _row('a1', 'person'),
          _row('a2', 'person'),
        ], ontology),
      ),
      _json(const [
        BoardEdge(
          id: 'r1.members.a1',
          from: 'r1',
          to: 'a1',
          label: 'members',
          extra: {'head': 'crow-many', 'tail': 'none'},
        ),
        BoardEdge(
          id: 'r1.members.a2',
          from: 'r1',
          to: 'a2',
          label: 'members',
          extra: {'head': 'crow-many', 'tail': 'none'},
        ),
      ]),
    );
  });

  test('skips links to ids outside the rows', () {
    expect(
      erInstanceEdges([
        _row('r1', 'lab', properties: {'location': '[[missing]]'}),
      ], ontology),
      isEmpty,
    );
  });

  test('skips properties whose slot type is string', () {
    expect(
      erInstanceEdges([
        _row('r1', 'lab', properties: {'label': '[[p1]]'}),
        _row('p1', 'place'),
      ], ontology),
      isEmpty,
    );
  });

  test('returns equal results when input rows are in another order', () {
    final first = erInstanceEdges([
      _row('r1', 'lab', properties: {'members': '[[a2]] [[a1]]'}),
      _row('a1', 'person'),
      _row('a2', 'person'),
    ], ontology);
    final second = erInstanceEdges([
      _row('a2', 'person'),
      _row('a1', 'person'),
      _row('r1', 'lab', properties: {'members': '[[a2]] [[a1]]'}),
    ], ontology);

    expect(_json(second), _json(first));
  });
}
