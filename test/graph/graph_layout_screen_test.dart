import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum_ui/graph.dart';

void main() {
  test('map ids select their graph layout', () {
    expect(layoutOf('timeline'), GraphLayout.timeline);
    expect(layoutOf('structure'), GraphLayout.tree);
    for (final map in ['local', 'allFiles', 'conceptMap', 'voronoi', 'other']) {
      expect(layoutOf(map), GraphLayout.force);
    }
  });

  test('timeline is selected by map, not by day nodes', () {
    const graph = NoteGraph(
      nodes: [
        GraphNode(
          path: 'day:2026-07-02',
          title: '2026-07-02',
          kind: GraphNodeKind.day,
        ),
        GraphNode(
          path: 'day:2026-07-01',
          title: '2026-07-01',
          kind: GraphNodeKind.day,
        ),
        GraphNode(path: 'a.typ', title: 'A'),
      ],
      edges: [GraphEdge(from: 'day:2026-07-01', to: 'a.typ')],
    );
    const size = Size(400, 800);
    final actual = instantPositions(GraphLayout.timeline, graph, size);
    final expected = timelinePositions(graph, size);
    expect(actual, isNotNull);
    expect(actual!.keys.toSet(), expected.keys.toSet());
    for (final path in expected.keys) {
      expect(actual[path], expected[path]);
    }
    expect(instantPositions(GraphLayout.force, graph, size), isNull);
  });

  test(
    'tree positions parent before children without a visible synthetic root',
    () {
      const graph = NoteGraph(
        nodes: [
          GraphNode(path: 'lab.typ', title: 'Lab'),
          GraphNode(path: 'bench.typ', title: 'Bench'),
          GraphNode(path: 'shelf.typ', title: 'Shelf'),
          GraphNode(path: 'scope.typ', title: 'Scope'),
        ],
        edges: [
          GraphEdge(
            from: 'bench.typ',
            to: 'lab.typ',
            kind: GraphEdgeKind.partOf,
          ),
          GraphEdge(
            from: 'shelf.typ',
            to: 'lab.typ',
            kind: GraphEdgeKind.partOf,
          ),
          GraphEdge(
            from: 'scope.typ',
            to: 'bench.typ',
            kind: GraphEdgeKind.partOf,
          ),
        ],
      );
      final positions = instantPositions(
        GraphLayout.tree,
        graph,
        const Size(800, 600),
      );
      expect(positions, isNotNull);
      expect(positions, hasLength(4));
      final lab = positions!['lab.typ']!;
      final bench = positions['bench.typ']!;
      final shelf = positions['shelf.typ']!;
      final scope = positions['scope.typ']!;
      expect(lab.dy, lessThan(bench.dy));
      expect(bench.dy, shelf.dy);
      expect(scope.dy, greaterThan(bench.dy));
      expect(
        lab.dx,
        inInclusiveRange(
          bench.dx < shelf.dx ? bench.dx : shelf.dx,
          bench.dx > shelf.dx ? bench.dx : shelf.dx,
        ),
      );
      expect(lab.dy, 32);
    },
  );

  // FR device pass 2026-12-03: on a phone the wide tree fitted to a thin strip.
  test('portrait tree is an outline: one line per note, children indented', () {
    const graph = NoteGraph(
      nodes: [
        GraphNode(path: 'lab.typ', title: 'Lab'),
        GraphNode(path: 'bench.typ', title: 'Bench'),
        GraphNode(path: 'shelf.typ', title: 'Shelf'),
        GraphNode(path: 'scope.typ', title: 'Scope'),
        GraphNode(path: 'loop-a.typ', title: 'Loop A'),
        GraphNode(path: 'loop-b.typ', title: 'Loop B'),
      ],
      edges: [
        GraphEdge(from: 'bench.typ', to: 'lab.typ', kind: GraphEdgeKind.partOf),
        GraphEdge(from: 'shelf.typ', to: 'lab.typ', kind: GraphEdgeKind.partOf),
        GraphEdge(
          from: 'scope.typ',
          to: 'bench.typ',
          kind: GraphEdgeKind.partOf,
        ),
        GraphEdge(
          from: 'loop-a.typ',
          to: 'loop-b.typ',
          kind: GraphEdgeKind.partOf,
        ),
        GraphEdge(
          from: 'loop-b.typ',
          to: 'loop-a.typ',
          kind: GraphEdgeKind.partOf,
        ),
      ],
    );
    final p = instantPositions(GraphLayout.tree, graph, const Size(360, 700))!;
    expect(p, hasLength(6));
    expect(p.values.map((o) => o.dy).toSet(), hasLength(6));
    expect(p['lab.typ']!.dy, lessThan(p['bench.typ']!.dy));
    expect(p['bench.typ']!.dy, lessThan(p['scope.typ']!.dy));
    expect(p['scope.typ']!.dy, lessThan(p['shelf.typ']!.dy));
    expect(p['bench.typ']!.dx, greaterThan(p['lab.typ']!.dx));
    expect(p['scope.typ']!.dx, greaterThan(p['bench.typ']!.dx));
    expect(p['shelf.typ']!.dx, p['bench.typ']!.dx);
    expect(p.values.every((o) => o.dx < 360), isTrue);
  });

  test(
    'separate tree roots share the top level and have disjoint subtrees',
    () {
      const graph = NoteGraph(
        nodes: [
          GraphNode(path: 'a.typ', title: 'A'),
          GraphNode(path: 'a-child.typ', title: 'A child'),
          GraphNode(path: 'b.typ', title: 'B'),
          GraphNode(path: 'b-child.typ', title: 'B child'),
        ],
        edges: [
          GraphEdge(
            from: 'a-child.typ',
            to: 'a.typ',
            kind: GraphEdgeKind.partOf,
          ),
          GraphEdge(
            from: 'b-child.typ',
            to: 'b.typ',
            kind: GraphEdgeKind.partOf,
          ),
        ],
      );
      final positions = instantPositions(
        GraphLayout.tree,
        graph,
        const Size(800, 600),
      );
      expect(positions, isNotNull);
      final a = positions!['a.typ']!;
      final aChild = positions['a-child.typ']!;
      final b = positions['b.typ']!;
      final bChild = positions['b-child.typ']!;
      expect(a.dy, b.dy);
      expect(aChild.dy, greaterThan(a.dy));
      expect(bChild.dy, greaterThan(b.dy));
      final aLeft = a.dx < aChild.dx ? a.dx : aChild.dx;
      final aRight = a.dx > aChild.dx ? a.dx : aChild.dx;
      final bLeft = b.dx < bChild.dx ? b.dx : bChild.dx;
      final bRight = b.dx > bChild.dx ? b.dx : bChild.dx;
      expect(aRight < bLeft || bRight < aLeft, isTrue);
    },
  );

  test('empty timeline and tree layouts return empty maps', () {
    const graph = NoteGraph(nodes: [], edges: []);
    expect(
      instantPositions(GraphLayout.timeline, graph, const Size(800, 600)),
      isEmpty,
    );
    expect(
      instantPositions(GraphLayout.tree, graph, const Size(800, 600)),
      isEmpty,
    );
  });

  test('day nodes still identify timeline graphs for compatibility', () {
    const graph = NoteGraph(
      nodes: [
        GraphNode(
          path: 'day:2026-07-09',
          title: '2026-07-09',
          kind: GraphNodeKind.day,
        ),
      ],
      edges: [],
    );
    expect(isTimelineGraph(graph), isTrue);
  });
}
