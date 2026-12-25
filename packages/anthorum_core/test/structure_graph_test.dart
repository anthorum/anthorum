import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef _note(
  String id, {
  String? title,
  String kind = 'note',
  List<String> partOf = const [],
  List<String> aliases = const [],
}) => NoteRef(
  id: id,
  path: '$id.typ',
  title: title ?? id,
  kind: kind,
  outgoingLinks: const [],
  partOf: partOf,
  aliases: aliases,
);

VaultIndex _index(Iterable<NoteRef> notes) => VaultIndex(
  notesByPath: {for (final note in notes) note.path: note},
  backlinksByTarget: const {},
);

void main() {
  test('includes related notes and emits child to parent edges', () {
    final graph = buildStructureGraph(
      _index([
        _note('lab', title: 'Lab', kind: 'place'),
        _note('bench', partOf: ['lab']),
        _note('scope', partOf: ['bench']),
        _note('memo'),
      ]),
    );

    expect(graph.nodes.map((node) => node.path), [
      'lab.typ',
      'bench.typ',
      'scope.typ',
    ]);
    expect(
      graph.nodes.map((node) => node.kind),
      everyElement(GraphNodeKind.note),
    );
    expect(graph.nodes.first.noteKind, 'place');
    expect(graph.edges.map((edge) => [edge.from, edge.to]), [
      ['bench.typ', 'lab.typ'],
      ['scope.typ', 'bench.typ'],
    ]);
    expect(
      graph.edges.map((edge) => edge.kind),
      everyElement(GraphEdgeKind.partOf),
    );
    expect(graph.edges.map((edge) => edge.weight), everyElement(1));
    expect(
      graph.edges.map((edge) => edge.status),
      everyElement(KnowledgeStatus.accepted),
    );
    expect(graph.edges.map((edge) => edge.mutual), everyElement(false));
  });

  test('resolves parent titles case insensitively', () {
    final graph = buildStructureGraph(
      _index([
        _note('lab', title: 'Lab'),
        _note('bench', partOf: ['LAB']),
      ]),
    );

    expect(graph.edges.map((edge) => [edge.from, edge.to]), [
      ['bench.typ', 'lab.typ'],
    ]);
  });

  test('adds an edge for each resolved parent', () {
    final graph = buildStructureGraph(
      _index([
        _note('lab', title: 'Lab'),
        _note('bench', partOf: ['lab']),
        _note('kit', partOf: ['lab', 'bench']),
      ]),
    );

    expect(graph.edges.map((edge) => [edge.from, edge.to]), [
      ['bench.typ', 'lab.typ'],
      ['kit.typ', 'bench.typ'],
      ['kit.typ', 'lab.typ'],
    ]);
  });

  test('returns both sides of a part-of cycle', () {
    final graph = buildStructureGraph(
      _index([
        _note('a', partOf: ['b']),
        _note('b', partOf: ['a']),
      ]),
    );

    expect(graph.nodes.map((node) => node.path), ['a.typ', 'b.typ']);
    expect(graph.edges.map((edge) => [edge.from, edge.to]), [
      ['a.typ', 'b.typ'],
      ['b.typ', 'a.typ'],
    ]);
  });

  test('ignores self and unresolved parent references', () {
    final graph = buildStructureGraph(
      _index([
        _note('self', partOf: ['self']),
        _note('missing', partOf: ['nowhere']),
        _note('parent'),
        _note('child', partOf: ['parent']),
      ]),
    );

    expect(graph.nodes.map((node) => node.path), ['parent.typ', 'child.typ']);
    expect(graph.edges.map((edge) => [edge.from, edge.to]), [
      ['child.typ', 'parent.typ'],
    ]);
  });

  test('returns an empty graph for an empty index', () {
    final graph = buildStructureGraph(_index(const []));

    expect(graph.nodes, isEmpty);
    expect(graph.edges, isEmpty);
  });
}
