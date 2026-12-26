import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum_ui/graph.dart' show boundGraphForLayout;
import 'package:anthorum_core/graph.dart'
    show buildConceptMap, buildNetworkGraph, buildStructureGraph;
import 'package:anthorum_core/anthorum_core.dart' show NoteRef, VaultIndex;

NoteRef _note(
  String path, {
  String kind = 'note',
  List<String> links = const [],
  List<String> tags = const [],
  Map<String, Object?> properties = const {},
}) => NoteRef(
  id: path,
  path: path,
  title: path,
  kind: kind,
  outgoingLinks: links,
  tags: tags,
  properties: properties,
);

VaultIndex _index(Iterable<NoteRef> notes) {
  final byPath = {for (final note in notes) note.path: note};
  final backlinks = <String, List<String>>{};
  for (final note in byPath.values) {
    for (final target in note.outgoingLinks) {
      backlinks.putIfAbsent(target, () => []).add(note.path);
    }
  }
  return VaultIndex(notesByPath: byPath, backlinksByTarget: backlinks);
}

void main() {
  test('Territory has no graph nodes or edges', () {
    final graph = buildAtlasMap(
      const AtlasState(map: 'voronoi'),
      _index([_note('a.typ')]),
    );
    expect(graph.nodes, isEmpty);
    expect(graph.edges, isEmpty);
  });

  test('Network uses its ranked 160 note limit', () {
    final notes = [
      for (var i = 0; i < 170; i++)
        _note('n$i.typ', links: i < 169 ? ['n${i + 1}.typ'] : const []),
    ];
    final index = _index(notes);
    final graph = buildAtlasMap(const AtlasState(map: 'allFiles'), index);
    expect(
      graph.nodes.map((node) => node.path).toSet(),
      buildNetworkGraph(index).nodes.map((node) => node.path).toSet(),
    );
    expect(
      graph.nodes.where((node) => node.kind.name == 'note').length,
      lessThanOrEqualTo(160),
    );
  });

  test('Structure uses the structure graph edges', () {
    final index = _index([
      _note('lab.typ', properties: const {'part_of': []}),
      _note(
        'bench.typ',
        properties: const {
          'part_of': ['lab.typ'],
        },
      ),
      _note(
        'scope.typ',
        properties: const {
          'part_of': ['bench.typ'],
        },
      ),
    ]);
    final actual = buildAtlasMap(const AtlasState(map: 'structure'), index);
    expect(actual.edges, buildStructureGraph(index).edges);
  });

  test('Timeline windowDays controls represented days', () {
    final notes = [
      for (var i = 1; i <= 10; i++) _note('a$i.typ', kind: 'article'),
    ];
    final index = _index(notes);
    final readDays = {
      for (var i = 1; i <= 10; i++)
        'a$i.typ': '2026-07-${i.toString().padLeft(2, '0')}',
    };
    final week = buildAtlasMap(
      const AtlasState(map: 'timeline', windowDays: 7),
      index,
      readDays: readDays,
    );
    final quarter = buildAtlasMap(
      const AtlasState(map: 'timeline', windowDays: 90),
      index,
      readDays: readDays,
    );
    expect(week.nodes.where((node) => node.kind.name == 'day').length, 7);
    expect(quarter.nodes.where((node) => node.kind.name == 'day').length, 10);
  });

  test('Neighbourhood depth follows links and backlinks', () {
    final index = _index([
      _note('a.typ', links: ['b.typ']),
      _note('b.typ', links: ['c.typ']),
      _note('c.typ', links: ['d.typ']),
      _note('d.typ'),
    ]);
    final one = buildAtlasMap(
      const AtlasState(map: 'local', depth: 1),
      index,
      focusPath: 'a.typ',
    );
    final three = buildAtlasMap(
      const AtlasState(map: 'local', depth: 3),
      index,
      focusPath: 'a.typ',
    );
    expect(one.nodes.map((node) => node.path).toSet(), {'a.typ', 'b.typ'});
    expect(three.nodes.map((node) => node.path).toSet(), {
      'a.typ',
      'b.typ',
      'c.typ',
      'd.typ',
    });
  });

  test('Neighbourhood without focus shows the bounded concept overview', () {
    final index = _index([
      for (var i = 0; i < 6; i++) _note('n$i.typ', tags: const ['shared']),
    ]);
    final actual = buildAtlasMap(const AtlasState(map: 'local'), index);
    final expected = boundGraphForLayout(
      buildConceptMap(index),
      maxNodes: 40,
      maxEdges: 120,
    );
    expect(
      actual.nodes.map((node) => node.path).toSet(),
      expected.nodes.map((node) => node.path).toSet(),
    );
    expect(actual.nodes.map((node) => node.path), contains('concept:shared'));
  });

  test('unknown map id behaves as Neighbourhood', () {
    final index = _index([
      _note('a.typ', links: ['b.typ']),
      _note('b.typ'),
    ]);
    final actual = buildAtlasMap(
      const AtlasState(map: 'unknown'),
      index,
      focusPath: 'a.typ',
    );
    final expected = buildAtlasMap(
      const AtlasState(map: 'local'),
      index,
      focusPath: 'a.typ',
    );
    expect(
      actual.nodes.map((node) => node.path).toSet(),
      expected.nodes.map((node) => node.path).toSet(),
    );
  });
}
