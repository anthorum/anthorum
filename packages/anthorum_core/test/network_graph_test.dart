import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

// The links the backlinks below were read from (the graph reads them as
// claims since GF.3b).
const _links = {
  'n1.typ': ['n2.typ', 'n3.typ', 'n4.typ'],
  'n2.typ': ['n1.typ', 'n3.typ'],
};

NoteRef _note(String path, {List<String> tags = const []}) => NoteRef(
  id: path,
  path: path,
  title: path,
  kind: 'note',
  outgoingLinks: _links[path] ?? const [],
  tags: tags,
);

VaultIndex _index({bool includeLone = false}) {
  final notes = <NoteRef>[
    _note('n1.typ', tags: const ['bridge']),
    _note('n2.typ'),
    _note('n3.typ'),
    _note('n4.typ'),
    _note('n5.typ', tags: const ['bridge', 'solo']),
    _note('n6.typ', tags: const ['solo']),
    if (includeLone) _note('lone.typ'),
  ];
  return VaultIndex(
    notesByPath: {for (final note in notes) note.path: note},
    backlinksByTarget: const {
      'n1.typ': ['n2.typ'],
      'n2.typ': ['n1.typ'],
      'n3.typ': ['n1.typ', 'n2.typ'],
      'n4.typ': ['n1.typ'],
    },
  );
}

List<List<String>> _pairs(NoteGraph graph) => [
  for (final edge in graph.edges) [edge.from, edge.to],
];

void main() {
  final index = _index();

  test('keeps the top three notes and only links between them', () {
    final graph = buildNetworkGraph(index, maxNotes: 3);

    expect(graph.nodes.map((node) => node.path), [
      'n1.typ',
      'n2.typ',
      'n3.typ',
    ]);
    expect(_pairs(graph), [
      ['n1.typ', 'n2.typ'],
      ['n1.typ', 'n3.typ'],
      ['n2.typ', 'n3.typ'],
    ]);
  });

  test('a tag that repeats the kind of a page is no hub', () {
    NoteRef person(String path, String keyword) => NoteRef(
      id: path,
      path: path,
      title: path,
      kind: 'person',
      outgoingLinks: const [],
      tags: ['person', '2025', 'journal', keyword],
    );
    final people = [
      person('a.typ', 'guitar'),
      person('b.typ', 'guitar'),
      person('c.typ', 'film'),
    ];
    final graph = buildNoteGraph(
      VaultIndex(
        notesByPath: {for (final note in people) note.path: note},
        backlinksByTarget: const {},
      ),
    );

    expect(_pairs(graph), [
      ['a.typ', 'concept:guitar'],
      ['b.typ', 'concept:guitar'],
    ]);
  });

  test('keeps only hubs joining at least two selected notes', () {
    final graph = buildNetworkGraph(index, maxNotes: 4);

    expect(graph.nodes.map((node) => node.path), [
      'n1.typ',
      'n2.typ',
      'n3.typ',
      'n5.typ',
      'concept:bridge',
    ]);
    expect(
      graph.nodes
          .where((node) => node.kind == GraphNodeKind.concept)
          .map((node) => node.path),
      ['concept:bridge'],
    );
    expect(
      _pairs(graph),
      containsAll([
        ['n1.typ', 'concept:bridge'],
        ['n5.typ', 'concept:bridge'],
      ]),
    );
  });

  test(
    'default keeps all notes and both hubs; maxNotes six caps hubs at one',
    () {
      expect(buildNetworkGraph(index).nodes.map((node) => node.path), [
        'n1.typ',
        'n2.typ',
        'n3.typ',
        'n4.typ',
        'n5.typ',
        'n6.typ',
        'concept:bridge',
        'concept:solo',
      ]);
      // maxNotes ~/ 4 = 1 hub; bridge and solo tie on two notes, so the path decides.
      expect(
        buildNetworkGraph(index, maxNotes: 6).nodes.map((node) => node.path),
        [
          'n1.typ',
          'n2.typ',
          'n3.typ',
          'n4.typ',
          'n5.typ',
          'n6.typ',
          'concept:bridge',
        ],
      );
    },
  );

  test('maxNotes one keeps the highest scoring note without edges', () {
    final graph = buildNetworkGraph(index, maxNotes: 1);

    expect(graph.nodes.map((node) => node.path), ['n1.typ']);
    expect(graph.edges, isEmpty);
  });

  test(
    'orders notes by index then hubs as buildNoteGraph does, deterministically',
    () {
      NoteGraph make() => buildNetworkGraph(index, maxNotes: 6);
      final first = make();
      final second = make();

      expect(first.nodes.map((node) => node.path), [
        'n1.typ',
        'n2.typ',
        'n3.typ',
        'n4.typ',
        'n5.typ',
        'n6.typ',
        'concept:bridge',
      ]);
      expect(
        second.nodes.map((node) => node.path),
        first.nodes.map((node) => node.path),
      );
      expect(_pairs(second), _pairs(first));
    },
  );

  test('keeps zero-score notes last and drops them only beyond the limit', () {
    final withRoom = buildNetworkGraph(_index(includeLone: true), maxNotes: 7);
    final full = buildNetworkGraph(_index(includeLone: true), maxNotes: 6);

    expect(withRoom.nodes.map((node) => node.path), [
      'lone.typ',
      'n1.typ',
      'n2.typ',
      'n3.typ',
      'n4.typ',
      'n5.typ',
      'n6.typ',
      'concept:bridge',
    ]);
    expect(full.nodes.map((node) => node.path), [
      'n1.typ',
      'n2.typ',
      'n3.typ',
      'n4.typ',
      'n5.typ',
      'n6.typ',
      'concept:bridge',
    ]);
  });

  test('caps hubs and breaks equal kept-note counts by hub path', () {
    final base = buildNetworkGraph(index, maxNotes: 4);
    expect(
      base.nodes
          .where((node) => node.kind == GraphNodeKind.concept)
          .map((node) => node.path),
      ['concept:bridge'],
    );

    final tiedHubIndex = VaultIndex(
      notesByPath: {
        for (final note in [
          _note('a.typ', tags: const ['alpha']),
          _note('b.typ', tags: const ['beta']),
          _note('c.typ', tags: const ['alpha']),
          _note('d.typ', tags: const ['beta']),
        ])
          note.path: note,
      },
      backlinksByTarget: const {},
    );
    final tied = buildNetworkGraph(tiedHubIndex, maxNotes: 4);
    expect(
      tied.nodes
          .where((node) => node.kind == GraphNodeKind.concept)
          .map((node) => node.path),
      ['concept:alpha'],
    );
  });

  test('empty index is empty and every edge endpoint is present', () {
    final empty = buildNetworkGraph(
      const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
    );
    expect(empty.nodes, isEmpty);
    expect(empty.edges, isEmpty);

    final graph = buildNetworkGraph(index, maxNotes: 4);
    final paths = graph.nodes.map((node) => node.path).toSet();
    for (final edge in graph.edges) {
      expect(paths, contains(edge.from));
      expect(paths, contains(edge.to));
    }
  });

  test('links of notes sharing an id are left out, not misattributed', () {
    NoteRef note(String path, String id, List<String> links) =>
        NoteRef(id: id, path: path, title: path, outgoingLinks: links);
    final notes = [
      note('a.typ', 'x', const ['c']),
      note('b.typ', 'x', const []),
      note('c.typ', 'c', const ['b.typ']),
    ];
    final links = NoteLinks(
      VaultIndex(
        notesByPath: {for (final n in notes) n.path: n},
        backlinksByTarget: const {},
      ),
    );
    expect(links.outgoing, isEmpty);
  });
}
