import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum_ui/graph.dart';
import 'package:anthorum_core/models.dart';

import '../support/index_links.dart';
import '../support/settle.dart';
import '../support/unnamed.dart';

void main() {
  testWidgets('the legend works where nobody keeps the choice', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GraphView(
            graph: const NoteGraph(
              nodes: [
                GraphNode(path: 'a', title: 'A'),
                GraphNode(
                  path: 'concept:x',
                  title: 'x',
                  kind: GraphNodeKind.concept,
                ),
              ],
              edges: [
                GraphEdge(from: 'a', to: 'concept:x', kind: GraphEdgeKind.tag),
              ],
            ),
            currentPath: 'a',
            onOpenPath: (_) {},
            atlas: const AtlasState(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Set<GraphEdgeKind> shown() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .whereType<GraphPainter>()
        .first
        .visibleEdgeKinds;
    expect(shown(), contains(GraphEdgeKind.tag));
    await tester.tap(find.text('Same tag'));
    await tester.pumpAndSettle();
    expect(shown(), isNot(contains(GraphEdgeKind.tag)));
  });

  testWidgets('legend hides an edge kind through the atlas, nodes stay', (
    tester,
  ) async {
    var atlas = const AtlasState();
    const graph = NoteGraph(
      nodes: [
        GraphNode(path: 'a', title: 'A'),
        GraphNode(path: 'b', title: 'B'),
        GraphNode(path: 'concept:x', title: 'x', kind: GraphNodeKind.concept),
      ],
      edges: [
        GraphEdge(from: 'a', to: 'b'),
        GraphEdge(from: 'a', to: 'concept:x', kind: GraphEdgeKind.tag),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => GraphView(
              graph: graph,
              currentPath: 'a',
              onOpenPath: (_) {},
              atlas: atlas,
              onAtlasChanged: (next) => setState(() => atlas = next),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    GraphPainter painter() =>
        tester
                .widget<CustomPaint>(
                  find.byWidgetPredicate(
                    (widget) =>
                        widget is CustomPaint && widget.painter is GraphPainter,
                  ),
                )
                .painter!
            as GraphPainter;
    final before = painter().positions;
    await tester.tap(find.text('Same tag'));
    await tester.pumpAndSettle();
    expect(atlas.hiddenEdges, {GraphEdgeKind.tag});
    expect(painter().visibleEdgeKinds, isNot(contains(GraphEdgeKind.tag)));
    expect(painter().graph.nodes, hasLength(3));
    expect(identical(painter().positions, before), isTrue);
  });

  testWidgets('what a newly selected folder holds is drawn', (tester) async {
    Future<void> show(List<String> nodes, String selected) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GraphView(
            graph: NoteGraph(
              nodes: [for (final n in nodes) GraphNode(path: n, title: n)],
              edges: [
                for (final n in nodes.skip(1))
                  GraphEdge(from: nodes.first, to: n),
              ],
            ),
            currentPath: null,
            initialSelectedPath: selected,
            onOpenPath: (_) {},
            atlas: const AtlasState(),
          ),
        ),
      ),
    );
    await show(['a', 'b'], 'a');
    await tester.pumpAndSettle();
    await show(['a', 'b', 'c'], 'b');
    await tester.pumpAndSettle();
    final painter = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .whereType<GraphPainter>()
        .first;
    expect(painter.positions.keys, contains('c'));
  });

  testWidgets('banner tells the real count when the cap cut the graph', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GraphView(
            graph: NoteGraph(
              nodes: [
                for (var i = 0; i < 200; i++)
                  GraphNode(path: 'n$i', title: 'N$i'),
              ],
              edges: const [],
            ),
            totalNodes: 5000,
            currentPath: null,
            onOpenPath: (_) {},
            atlas: const AtlasState(map: 'allFiles'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('200 best-linked of 5000'), findsOneWidget);
  });

  testWidgets('a filtered relayout keeps the old picture, not a spinner', (
    tester,
  ) async {
    NoteGraph chain(int n) => NoteGraph(
      nodes: [for (var i = 0; i < n; i++) GraphNode(path: 'n$i', title: 'N$i')],
      edges: [
        for (var i = 1; i < n; i++) GraphEdge(from: 'n${i - 1}', to: 'n$i'),
      ],
    );
    var graph = chain(150);
    late StateSetter rebuild;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return GraphView(
                graph: graph,
                currentPath: null,
                onOpenPath: (_) {},
                atlas: const AtlasState(map: 'allFiles'),
              );
            },
          ),
        ),
      ),
    );
    // 150 connected nodes: the layout runs in an isolate.
    expect(find.byWidgetPredicate(_isGraphPaint), findsNothing);
    await settleUntil(
      tester,
      () => find.byWidgetPredicate(_isGraphPaint).evaluate().isNotEmpty,
    );
    Map<String, Offset> positions() =>
        (tester
                    .widget<CustomPaint>(find.byWidgetPredicate(_isGraphPaint))
                    .painter!
                as GraphPainter)
            .positions;
    final before = positions();

    rebuild(() => graph = chain(140));
    await tester.pump();
    expect(identical(positions(), before), isTrue);

    await settleUntil(tester, () => !identical(positions(), before));
    expect(positions().keys, hasLength(140));
  });

  testWidgets('dismissing the graph banner leaves canvas bounds unchanged', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GraphView(
            graph: NoteGraph(
              nodes: [
                for (var i = 0; i < 181; i++)
                  GraphNode(path: 'n$i', title: 'N$i'),
              ],
              edges: const [],
            ),
            currentPath: null,
            onOpenPath: (_) {},
            atlas: const AtlasState(map: 'allFiles'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MaterialBanner), findsOneWidget);
    final before = tester.getRect(find.byType(InteractiveViewer));
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.byType(MaterialBanner), findsNothing);
    expect(tester.getRect(find.byType(InteractiveViewer)), before);
  });

  test('boundGraphForLayout caps nodes and edges deterministically', () {
    final graph = NoteGraph(
      nodes: [
        for (var i = 0; i < 260; i++) GraphNode(path: 'n$i', title: 'N$i'),
      ],
      edges: [
        for (var i = 0; i < 700; i++)
          GraphEdge(from: 'n${i % 260}', to: 'n${(i + 1) % 260}'),
      ],
    );
    final bounded = boundGraphForLayout(graph, currentPath: 'n259');
    expect(bounded.nodes, hasLength(200));
    expect(bounded.edges.length, lessThanOrEqualTo(500));
    expect(bounded.nodes.any((node) => node.path == 'n259'), isTrue);
    expect(
      bounded.nodes.map((node) => node.path).toList(),
      boundGraphForLayout(
        graph,
        currentPath: 'n259',
      ).nodes.map((node) => node.path).toList(),
    );
  });

  test('buildNoteGraph creates deterministic nodes and resolved edges', () {
    final index = VaultIndex(
      notesByPath: {
        'daily/2026/07/2026-07-01.typ': const NoteRef(
          id: '2026-07-01',
          path: 'daily/2026/07/2026-07-01.typ',
          title: 'Today',
          outgoingLinks: ['PKM', 'Missing'],
        ),
        'notes/PKM.typ': const NoteRef(
          id: 'pkm',
          path: 'notes/PKM.typ',
          title: 'PKM',
          outgoingLinks: ['Today'],
        ),
      },
      backlinksByTarget: const {
        'notes/PKM.typ': ['daily/2026/07/2026-07-01.typ'],
        'daily/2026/07/2026-07-01.typ': ['notes/PKM.typ'],
      },
    );

    final graph = buildNoteGraph(index);

    expect(graph.nodes.map((node) => node.path), [
      'daily/2026/07/2026-07-01.typ',
      'notes/PKM.typ',
    ]);
    expect(graph.edges.map((edge) => '${edge.from}->${edge.to}'), [
      // The two notes link to each other: one mutual edge, not two.
      'daily/2026/07/2026-07-01.typ->notes/PKM.typ',
    ]);
  });

  test('a citation joins the page of the paper, when there is one', () {
    NoteRef note(
      String id, {
      List<String> citations = const [],
      Map<String, Object?> properties = const {},
    }) => NoteRef(
      id: id,
      path: 'notes/$id.typ',
      title: id,
      outgoingLinks: const [],
      citations: citations,
      properties: properties,
    );
    final graph = buildNoteGraph(
      VaultIndex(
        notesByPath: {
          for (final ref in [
            note('lesson', citations: ['fisher1936', 'smith-2026']),
            note('fisher', properties: {'citekey': 'fisher1936'}),
          ])
            ref.path: ref,
        },
        backlinksByTarget: const {},
      ),
    );
    expect(graph.edges.map((e) => '${e.from}->${e.to} ${e.kind.name}'), [
      'notes/lesson.typ->cite:smith-2026 citation',
      'notes/lesson.typ->notes/fisher.typ citation',
    ]);
    expect(
      graph.nodes.map((node) => node.path),
      isNot(contains('cite:fisher1936')),
    );
  });

  test(
    'buildNoteGraph links notes to concept and work hubs, not each other',
    () {
      final index = VaultIndex(
        notesByPath: {
          'articles/a.typ': const NoteRef(
            id: 'a',
            path: 'articles/a.typ',
            title: 'A',
            outgoingLinks: [],
            citations: ['smith-2026'],
            tags: ['ml'],
          ),
          'articles/b.typ': const NoteRef(
            id: 'b',
            path: 'articles/b.typ',
            title: 'B',
            outgoingLinks: [],
            citations: ['smith-2026'],
            tags: ['ml'],
          ),
        },
        backlinksByTarget: const {},
      );

      final graph = buildNoteGraph(index);

      // A concept hub for the shared tag and a work hub for the shared citekey.
      final concept = graph.nodes.singleWhere(
        (node) => node.kind == GraphNodeKind.concept,
      );
      expect(concept.path, 'concept:ml');
      expect(concept.title, 'ml');
      final work = graph.nodes.singleWhere(
        (node) => node.kind == GraphNodeKind.work,
      );
      expect(work.path, 'cite:smith-2026');

      // Both notes spoke into each hub; no direct note<->note edges.
      final tagEdges = graph.edges.where((e) => e.kind == GraphEdgeKind.tag);
      expect(
        tagEdges.map((e) => '${e.from}->${e.to}'),
        containsAll([
          'articles/a.typ->concept:ml',
          'articles/b.typ->concept:ml',
        ]),
      );
      final citationEdges = graph.edges.where(
        (e) => e.kind == GraphEdgeKind.citation,
      );
      expect(
        citationEdges.map((e) => '${e.from}->${e.to}'),
        containsAll([
          'articles/a.typ->cite:smith-2026',
          'articles/b.typ->cite:smith-2026',
        ]),
      );
      expect(
        graph.edges.any(
          (e) => e.from == 'articles/a.typ' && e.to == 'articles/b.typ',
        ),
        isFalse,
      );
    },
  );

  test(
    'a tag on k notes yields one concept hub and k spokes, not k*(k-1)/2',
    () {
      const k = 5;
      final index = VaultIndex(
        notesByPath: {
          for (var i = 0; i < k; i++)
            'articles/n$i.typ': NoteRef(
              id: 'n$i',
              path: 'articles/n$i.typ',
              title: 'N$i',
              outgoingLinks: const [],
              tags: const ['esp32'],
            ),
        },
        backlinksByTarget: const {},
      );

      final graph = buildNoteGraph(index);

      expect(
        graph.nodes.where((n) => n.kind == GraphNodeKind.concept),
        hasLength(1),
      );
      expect(
        graph.edges.where((e) => e.kind == GraphEdgeKind.tag),
        hasLength(k),
      );
    },
  );

  test('a single-note (leaf) tag is not promoted to a concept node', () {
    final index = VaultIndex(
      notesByPath: {
        'articles/a.typ': const NoteRef(
          id: 'a',
          path: 'articles/a.typ',
          title: 'A',
          outgoingLinks: [],
          tags: ['shared', 'unique-to-a'],
        ),
        'articles/b.typ': const NoteRef(
          id: 'b',
          path: 'articles/b.typ',
          title: 'B',
          outgoingLinks: [],
          tags: ['shared'],
        ),
      },
      backlinksByTarget: const {},
    );

    final concepts = buildNoteGraph(
      index,
    ).nodes.where((n) => n.kind == GraphNodeKind.concept).toList();

    // 'shared' (2 notes) promoted; 'unique-to-a' (1 note) dropped.
    expect(concepts.map((n) => n.path), ['concept:shared']);
    expect(concepts.single.count, 2);
  });

  test(
    'buildConceptMap yields badged concept hubs and co-occurrence edges',
    () {
      NoteRef article(String id, List<String> tags) => NoteRef(
        id: id,
        path: 'articles/$id.typ',
        title: id.toUpperCase(),
        outgoingLinks: const [],
        tags: tags,
      );
      // esp32 on 5 notes, home-assistant on 5 notes (co-occur on 5), rare on 1.
      final notes = <String, NoteRef>{};
      for (var i = 0; i < 5; i++) {
        notes['articles/n$i.typ'] = article('n$i', ['esp32', 'home-assistant']);
      }
      notes['articles/z.typ'] = article('z', ['rare']);
      final index = VaultIndex(notesByPath: notes, backlinksByTarget: const {});

      final map = buildConceptMap(index, minNotes: 5, minCoOccur: 3);

      // Only the two substantial concepts appear; 'rare' (1 note) is excluded.
      expect(map.nodes.map((n) => n.path).toSet(), {
        'concept:esp32',
        'concept:home-assistant',
      });
      expect(map.nodes.every((n) => n.count == 5), isTrue);
      // Concept-to-concept co-occurrence edge (shared on 5 notes >= 3).
      expect(map.edges, hasLength(1));
      expect(map.edges.single.weight, 5);
      expect(map.edges.single.kind, GraphEdgeKind.cooccurs);
      expect(map.nodes.any((n) => n.path.startsWith('articles/')), isFalse);
    },
  );

  test('buildLocalNoteGraph reaches a co-tagged note through its concept', () {
    final index = VaultIndex(
      notesByPath: {
        'daily/today.typ': const NoteRef(
          id: 'today',
          path: 'daily/today.typ',
          title: 'Today',
          outgoingLinks: [],
          tags: ['esp32'],
        ),
        'articles/panel.typ': const NoteRef(
          id: 'panel',
          path: 'articles/panel.typ',
          title: 'ESP32 panel',
          outgoingLinks: [],
          tags: ['esp32'],
        ),
      },
      backlinksByTarget: const {},
    );

    final local = buildLocalNoteGraph(index, 'daily/today.typ');

    // daily -> concept:esp32 (hop 1) -> articles/panel.typ (hop 2)
    expect(local.nodes.map((n) => n.path), contains('concept:esp32'));
    expect(local.nodes.map((n) => n.path), contains('articles/panel.typ'));
  });

  testWidgets('a page with one problem is read as one problem', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GraphView(
            graph: const NoteGraph(
              nodes: [
                GraphNode(path: 'a', title: 'A', problemCount: 1),
                GraphNode(path: 'b', title: 'B', problemCount: 2),
              ],
              edges: [GraphEdge(from: 'a', to: 'b')],
            ),
            currentPath: null,
            onOpenPath: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final painter = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .whereType<GraphPainter>()
        .single;
    expect(
      painter.semanticsBuilder(Size.zero).map((node) => node.properties.label),
      containsAll(['A (1 problem)', 'B (2 problems)']),
    );
  });

  test('buildNoteGraph flags nodes with problems', () {
    final index = VaultIndex(
      notesByPath: {
        'notes/broken.typ': const NoteRef(
          id: 'broken',
          path: 'notes/broken.typ',
          title: 'Broken',
          outgoingLinks: ['missing'],
        ),
      },
      backlinksByTarget: const {},
      problems: const [
        PkmsProblem(
          code: 'broken-link',
          severity: PkmsSeverity.warning,
          subject: 'notes/broken.typ',
          message: 'broken link: missing',
        ),
      ],
    );

    final graph = buildNoteGraph(index);

    expect(graph.nodes.single.problemCount, 1);
  });

  test(
    'buildLocalNoteGraph returns only the current note when it has no edges',
    () {
      final index = VaultIndex(
        notesByPath: {
          'daily/today.typ': const NoteRef(
            id: 'today',
            path: 'daily/today.typ',
            title: 'Today',
            outgoingLinks: [],
          ),
          'notes/other.typ': const NoteRef(
            id: 'other',
            path: 'notes/other.typ',
            title: 'Other',
            outgoingLinks: [],
          ),
        },
        backlinksByTarget: const {},
      );

      final local = buildLocalNoteGraph(index, 'daily/today.typ');
      expect(local.nodes.map((n) => n.path), ['daily/today.typ']);

      final whole = buildNoteGraph(index);
      expect(whole.nodes, hasLength(2));
    },
  );

  test('buildLocalNoteGraph truncates at the given limit', () {
    final notes = <String, NoteRef>{
      for (var i = 0; i < 150; i++)
        'n$i.typ': NoteRef(
          id: 'n$i',
          path: 'n$i.typ',
          title: 'N$i',
          outgoingLinks: i == 0 ? const [] : ['n${i - 1}'],
        ),
    };
    final backlinks = <String, List<String>>{
      for (var i = 1; i < 150; i++) 'n${i - 1}.typ': ['n$i.typ'],
    };
    final index = VaultIndex(notesByPath: notes, backlinksByTarget: backlinks);

    expect(buildNoteGraph(index).nodes, hasLength(150));
    expect(
      buildLocalNoteGraph(index, 'n0.typ', hops: 200, limit: 50).nodes,
      hasLength(50),
    );
  });

  test('buildLocalNoteGraph with no current path returns an empty graph', () {
    final index = VaultIndex(
      notesByPath: const {},
      backlinksByTarget: const {},
    );
    final local = buildLocalNoteGraph(index, null);
    expect(local.nodes, isEmpty);
    expect(local.edges, isEmpty);
  });

  test('restrictNoteGraph keeps only nodes/edges within the given paths', () {
    const graph = NoteGraph(
      nodes: [
        GraphNode(path: 'a', title: 'A'),
        GraphNode(path: 'b', title: 'B'),
        GraphNode(path: 'c', title: 'C'),
      ],
      edges: [
        GraphEdge(from: 'a', to: 'b'),
        GraphEdge(from: 'b', to: 'c'),
      ],
    );

    final restricted = restrictNoteGraph(graph, {'a', 'b'});

    expect(restricted.nodes.map((n) => n.path), ['a', 'b']);
    expect(restricted.edges, [const GraphEdge(from: 'a', to: 'b')]);
  });

  test('a mutual link is one edge, and the bar says so', () {
    NoteRef note(String path) => NoteRef(
      id: path,
      path: path,
      title: path,
      outgoingLinks: const [],
      tags: const [],
    );
    final index = withOutgoingLinks(
      VaultIndex(
        notesByPath: {
          for (final p in ['a', 'b', 'c']) p: note(p),
        },
        backlinksByTarget: const {
          'b': ['a'],
          'a': ['b', 'c'],
        },
      ),
    );
    final graph = buildNoteGraph(index);
    expect(
      [for (final e in graph.edges) (e.from, e.to, e.mutual)],
      [('a', 'b', true), ('c', 'a', false)],
    );
    expect(connectionReason(graph, 'b', 'a'), 'Linked both ways');
    // A suggestion that repeats one direction of a mutual link is not drawn.
    final local = buildLocalNoteGraph(index, 'b', pending: const [('b', 'a')]);
    expect(
      local.edges.where((e) => e.status == KnowledgeStatus.proposed),
      isEmpty,
    );
  });

  test('Overview explains a co-occurrence edge', () {
    const graph = NoteGraph(
      nodes: [
        GraphNode(path: 'concept:x', title: 'x', kind: GraphNodeKind.concept),
        GraphNode(path: 'concept:y', title: 'y', kind: GraphNodeKind.concept),
      ],
      edges: [
        GraphEdge(
          from: 'concept:x',
          to: 'concept:y',
          kind: GraphEdgeKind.cooccurs,
          weight: 4,
        ),
      ],
    );
    expect(
      connectionReason(graph, 'concept:x', 'concept:y'),
      'Together on 4 pages',
    );
  });

  test('computeGraphStats finds orphans', () {
    const graph = NoteGraph(
      nodes: [
        GraphNode(path: 'hub', title: 'Hub'),
        GraphNode(path: 'a', title: 'A'),
        GraphNode(path: 'b', title: 'B'),
        GraphNode(path: 'c', title: 'C'),
        GraphNode(path: 'orphan1', title: 'Orphan1'),
        GraphNode(path: 'orphan2', title: 'Orphan2'),
      ],
      edges: [
        GraphEdge(from: 'hub', to: 'a'),
        GraphEdge(from: 'hub', to: 'b'),
        GraphEdge(from: 'hub', to: 'c'),
      ],
    );

    final stats = computeGraphStats(graph);

    expect(stats.orphanPaths, ['orphan1', 'orphan2']);
  });

  test('zoomed out, a dot is tapped where it is drawn: as large as before', () {
    const graph = NoteGraph(
      nodes: [GraphNode(path: 'note', title: 'Note')],
      edges: [],
    );
    final positions = {'note': const Offset(140, 100)};
    // 30 on the map is 15 on the screen at half size, inside 12 + 8.
    const point = Offset(170, 100);
    expect(hitGraphNode(graph, positions, point), isNull);
    expect(hitGraphNode(graph, positions, point, zoom: 0.5), 'note');
    expect(graphDotZoom(graph, GraphLayout.force, 0.5), 0.5);
    expect(graphDotZoom(graph, GraphLayout.force, 2), 1);
    expect(graphDotZoom(graph, GraphLayout.timeline, 0.5), 1);
  });

  testWidgets('zoomed out, a screen reader finds a dot where it is drawn', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GraphView(
            graph: const NoteGraph(
              nodes: [
                GraphNode(path: 'a', title: 'A'),
                GraphNode(path: 'b', title: 'B'),
              ],
              edges: [GraphEdge(from: 'a', to: 'b')],
            ),
            currentPath: null,
            onOpenPath: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    GraphPainter painter() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .whereType<GraphPainter>()
        .single;
    double width() => painter().semanticsBuilder(Size.zero).first.rect.width;
    painter().transform.value = Matrix4.identity();
    await tester.pump();
    final normal = width();
    painter().transform.value = Matrix4.diagonal3Values(.5, .5, .5);
    await tester.pump();
    expect(width() * .5, closeTo(normal, .01));
  });

  test('a tap picks the nearest node, using each node\'s own radius', () {
    const graph = NoteGraph(
      nodes: [
        GraphNode(path: 'hub', title: 'Hub', kind: GraphNodeKind.concept),
        GraphNode(path: 'note', title: 'Note'),
      ],
      edges: [],
    );
    final positions = {
      'hub': const Offset(100, 100),
      'note': const Offset(140, 100),
    };
    // 28 px from the hub (inside its 22 + 8 reach) but only 12 px from the
    // note: the first-match rule used to return the hub.
    expect(hitGraphNode(graph, positions, const Offset(128, 100)), 'note');
    // 25 px from a note is outside its 12 + 8 reach.
    expect(hitGraphNode(graph, positions, const Offset(165, 100)), isNull);
    expect(hitGraphNode(graph, positions, const Offset(80, 100)), 'hub');
  });

  test('force layout is deterministic and clusters connected nodes', () {
    const graph = NoteGraph(
      nodes: [
        GraphNode(path: 'a', title: 'A'),
        GraphNode(path: 'b', title: 'B'),
        GraphNode(path: 'c', title: 'C'),
        GraphNode(path: 'x', title: 'X'), // isolated — no edges
      ],
      edges: [
        GraphEdge(from: 'a', to: 'b'),
        GraphEdge(from: 'b', to: 'c'),
        GraphEdge(from: 'a', to: 'c'),
      ],
    );
    const size = Size(1000, 1000);

    // Deterministic (seeded) so it never jitters between rebuilds.
    Map<String, Offset> layout() {
      final plan = planGraphLayout(graph, size);
      return plan.positions(runForceLayout(plan.request));
    }

    final p1 = layout();
    final p2 = layout();
    expect(p1, p2);
    expect(p1.values.toSet(), hasLength(4)); // no overlaps

    // The connected triangle clusters tighter than the isolated node.
    double d(String u, String v) => (p1[u]! - p1[v]!).distance;
    expect(d('a', 'b'), lessThan(d('a', 'x')));
    expect(d('b', 'c'), lessThan(d('c', 'x')));
  });

  test('graphCanvasSize grows with node count, never below the viewport', () {
    NoteGraph g(int n) => NoteGraph(
      nodes: [for (var i = 0; i < n; i++) GraphNode(path: '$i', title: '$i')],
      edges: [],
    );
    final small = graphCanvasSize(g(10), const Size.square(300)).width;
    final big = graphCanvasSize(g(400), const Size.square(300)).width;
    expect(big, greaterThan(small));
    expect(graphCanvasSize(g(4), const Size.square(900)).width, 900);
  });

  test(
    'buildTimelineGraph links touched notes to their added, opened, and finished days',
    () {
      final index = VaultIndex(
        notesByPath: {
          'articles/a.typ': const NoteRef(
            id: 'a',
            path: 'articles/a.typ',
            title: 'A',
            kind: 'article',
            outgoingLinks: [],
            date: '2026-07-10',
            properties: {'finished': '2026-07-16'},
          ),
          'articles/b.typ': const NoteRef(
            id: 'b',
            path: 'articles/b.typ',
            title: 'B',
            kind: 'article',
            outgoingLinks: [],
            date: '2026-07-11',
          ),
          'notes/n.typ': const NoteRef(
            id: 'n',
            path: 'notes/n.typ',
            title: 'N',
            kind: 'note',
            outgoingLinks: [],
          ),
        },
        backlinksByTarget: const {},
      );

      final graph = buildTimelineGraph(index, {'articles/a.typ': '2026-07-15'});

      final days = graph.nodes
          .where((n) => n.kind == GraphNodeKind.day)
          .map((n) => n.title)
          .toSet();
      expect(days, {'2026-07-10', '2026-07-15', '2026-07-16'});
      expect(
        graph.edges.any(
          (e) =>
              e.from == 'day:2026-07-10' &&
              e.to == 'articles/a.typ' &&
              e.kind == GraphEdgeKind.added,
        ),
        isTrue, // added on 07-10
      );
      expect(
        graph.edges.any(
          (e) =>
              e.from == 'day:2026-07-15' &&
              e.to == 'articles/a.typ' &&
              e.kind == GraphEdgeKind.read,
        ),
        isTrue, // read on 07-15
      );
      expect(
        graph.edges.any(
          (e) =>
              e.from == 'day:2026-07-16' &&
              e.to == 'articles/a.typ' &&
              e.kind == GraphEdgeKind.finished,
        ),
        isTrue,
      );
      expect(graph.nodes.any((n) => n.path == 'articles/b.typ'), isFalse);
      // Daily notes and untouched notes are excluded from the timeline.
      expect(graph.nodes.any((n) => n.path == 'notes/n.typ'), isFalse);
    },
  );

  test('buildTimelineGraph excludes untouched notes before layout bounds', () {
    final notes = <String, NoteRef>{
      for (var i = 0; i < 300; i++)
        'articles/untouched-$i.typ': NoteRef(
          id: 'untouched-$i',
          path: 'articles/untouched-$i.typ',
          title: 'Untouched $i',
          kind: 'article',
          outgoingLinks: const [],
          date: '2026-07-10',
        ),
      'articles/read.typ': const NoteRef(
        id: 'read',
        path: 'articles/read.typ',
        title: 'Read',
        kind: 'article',
        outgoingLinks: [],
        date: '2026-07-10',
      ),
    };
    final graph = buildTimelineGraph(
      VaultIndex(notesByPath: notes, backlinksByTarget: const {}),
      {'articles/read.typ': '2026-07-15'},
    );

    expect(graph.nodes.any((node) => node.path == 'articles/read.typ'), isTrue);
    expect(
      graph.nodes.where((node) => node.kind != GraphNodeKind.day),
      hasLength(1),
    );
  });

  test('portrait timeline lists the newest day first', () {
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
    final canvas = graphCanvasSize(graph, const Size(400, 800));
    expect(canvas.height, greaterThan(canvas.width));
    final pos = timelinePositions(graph, canvas);
    expect(pos['day:2026-07-02']!.dy, lessThan(pos['day:2026-07-01']!.dy));
    expect(pos['day:2026-07-01']!.dx, pos['day:2026-07-02']!.dx);
    // The note sits on its own line to the right of its day.
    expect(pos['a.typ']!.dx, greaterThan(pos['day:2026-07-01']!.dx));
    expect(pos['a.typ']!.dy, pos['day:2026-07-01']!.dy);
    expect(canvas.height, greaterThanOrEqualTo(timelineColumnHeight(graph)));
  });

  test('timelinePositions orders day nodes chronologically on the x-axis', () {
    const graph = NoteGraph(
      nodes: [
        GraphNode(
          path: 'day:2026-07-11',
          title: '2026-07-11',
          kind: GraphNodeKind.day,
        ),
        GraphNode(
          path: 'day:2026-07-09',
          title: '2026-07-09',
          kind: GraphNodeKind.day,
        ),
        GraphNode(path: 'articles/a.typ', title: 'A'),
      ],
      edges: [GraphEdge(from: 'day:2026-07-09', to: 'articles/a.typ')],
    );

    expect(isTimelineGraph(graph), isTrue);
    final pos = timelinePositions(graph, const Size(1000, 900));
    // Earlier day is left of the later day, both on the centre line.
    expect(pos['day:2026-07-09']!.dx, lessThan(pos['day:2026-07-11']!.dx));
    expect(pos['day:2026-07-09']!.dy, pos['day:2026-07-11']!.dy);
    // The article sits at its connected day's x.
    expect(
      (pos['articles/a.typ']!.dx - pos['day:2026-07-09']!.dx).abs(),
      lessThan(1),
    );
  });

  testWidgets('graph selects before opening and resets its viewport', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    const graph = NoteGraph(
      nodes: [
        GraphNode(path: 'a.typ', title: 'Alpha'),
        GraphNode(path: 'b.typ', title: 'Beta'),
      ],
      edges: [GraphEdge(from: 'a.typ', to: 'b.typ')],
    );
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GraphView(
            graph: graph,
            currentPath: 'a.typ',
            onOpenPath: (path) => opened = path,
          ),
        ),
      ),
    );
    await tester.pump();

    final paintFinder = find.byWidgetPredicate(
      (widget) => widget is CustomPaint && widget.painter is GraphPainter,
    );
    final paintBox = tester.renderObject<RenderBox>(paintFinder);
    final painter =
        tester.widget<CustomPaint>(paintFinder).painter! as GraphPainter;
    await tester.tapAt(paintBox.localToGlobal(painter.positions['b.typ']!));
    await tester.pump();
    expect(find.text('Beta'), findsOneWidget);
    expect(opened, isNull);

    await tester.tap(find.byKey(const Key('graph-open')));
    expect(opened, 'b.typ');

    final viewer = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    final fitted = viewer.transformationController!.value.clone();
    viewer.transformationController!.value = Matrix4.identity()
      ..translateByDouble(50, 50, 0, 1);
    await tester.tap(find.byKey(const Key('graph-fit')));
    await tester.pumpAndSettle(); // fit animates
    expect(viewer.transformationController!.value, fitted);
    expect(unnamed(tester), isEmpty);
    semantics.dispose();
  });

  testWidgets('graph suggestion actions only show for proposed links', (
    tester,
  ) async {
    Future<(String, String)?> run(KnowledgeStatus status) async {
      (String, String)? accepted;
      (String, String)? rejected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GraphView(
              graph: NoteGraph(
                nodes: const [
                  GraphNode(path: 'a.typ', title: 'Alpha'),
                  GraphNode(path: 'b.typ', title: 'Beta'),
                ],
                edges: [GraphEdge(from: 'a.typ', to: 'b.typ', status: status)],
              ),
              currentPath: 'a.typ',
              onOpenPath: (_) {},
              onAcceptSuggestion: (from, to) async => accepted = (from, to),
              onRejectSuggestion: (from, to) async => rejected = (from, to),
            ),
          ),
        ),
      );
      await tester.pump();
      final painter =
          tester
                  .widget<CustomPaint>(
                    find.byWidgetPredicate(
                      (widget) =>
                          widget is CustomPaint &&
                          widget.painter is GraphPainter,
                    ),
                  )
                  .painter!
              as GraphPainter;
      final box = tester.renderObject<RenderBox>(
        find.byWidgetPredicate(
          (widget) => widget is CustomPaint && widget.painter is GraphPainter,
        ),
      );
      await tester.tapAt(box.localToGlobal(painter.positions['b.typ']!));
      await tester.pump();
      if (status == KnowledgeStatus.proposed) {
        expect(find.byTooltip('Accept suggested link'), findsOneWidget);
        expect(find.byTooltip('Reject suggested link'), findsOneWidget);
        await tester.tap(find.byTooltip('Accept suggested link'));
        await tester.pump();
        expect(accepted, ('a.typ', 'b.typ'));
        await tester.tap(find.byTooltip('Reject suggested link'));
        await tester.pump();
        expect(rejected, ('a.typ', 'b.typ'));
      } else {
        expect(find.byTooltip('Accept suggested link'), findsNothing);
        expect(find.byTooltip('Reject suggested link'), findsNothing);
      }
      return accepted;
    }

    await run(KnowledgeStatus.proposed);
    await run(KnowledgeStatus.accepted);
  });

  testWidgets('graph export action hands bounded graph to share seam', (
    tester,
  ) async {
    const graph = NoteGraph(
      nodes: [GraphNode(path: 'a.typ', title: 'Alpha')],
      edges: [],
    );
    NoteGraph? exported;
    Map<String, Offset>? exportedPositions;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GraphView(
            graph: graph,
            currentPath: 'a.typ',
            onOpenPath: (_) {},
            onExportSvg: (value, positions) async {
              exported = value;
              exportedPositions = positions;
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Export SVG'));
    expect(exported!.nodes, graph.nodes);
    expect(exported!.edges, graph.edges);
    expect(
      exportedPositions!.keys,
      containsAll(graph.nodes.map((n) => n.path)),
    );
  });

  test('connectionReason explains links, backlinks and shared tags', () {
    const graph = NoteGraph(
      nodes: [
        GraphNode(path: 'a', title: 'A'),
        GraphNode(path: 'b', title: 'B'),
        GraphNode(path: 'c', title: 'C'),
        GraphNode(path: 'concept:x', title: 'x', kind: GraphNodeKind.concept),
      ],
      edges: [
        GraphEdge(from: 'a', to: 'b'),
        GraphEdge(from: 'c', to: 'a'),
        GraphEdge(from: 'a', to: 'concept:x', kind: GraphEdgeKind.tag),
        GraphEdge(from: 'c', to: 'concept:x', kind: GraphEdgeKind.tag),
      ],
    );
    expect(connectionReason(graph, 'a', 'b'), 'This page links to it');
    expect(
      connectionReason(graph, 'a', 'c'),
      'It links to this page · Both tagged #x',
    );
    expect(connectionReason(graph, 'a', 'concept:x'), 'Tag #x');
    expect(connectionReason(graph, 'a', 'a'), isNull);
    expect(connectionReason(graph, null, 'b'), isNull);
  });

  test('connectionReason explains proposed links as suggestions', () {
    const graph = NoteGraph(
      nodes: [
        GraphNode(path: 'a', title: 'A'),
        GraphNode(path: 'b', title: 'B'),
      ],
      edges: [GraphEdge(from: 'a', to: 'b', status: KnowledgeStatus.proposed)],
    );
    expect(
      connectionReason(graph, 'a', 'b'),
      'Suggested link (not yet accepted)',
    );
  });

  test('buildLocalNoteGraph does not expand busy hubs past the root', () {
    final notes = {
      for (var i = 0; i < 20; i++)
        'd$i.typ': NoteRef(
          id: 'd$i',
          path: 'd$i.typ',
          title: 'D$i',
          outgoingLinks: const [],
          tags: const ['garden'],
        ),
    };
    final index = VaultIndex(notesByPath: notes, backlinksByTarget: const {});
    final local = buildLocalNoteGraph(index, 'd0.typ');
    expect(local.nodes.map((n) => n.path).toSet(), {
      'd0.typ',
      'concept:garden',
    });
    // Opening the hub itself still lists its notes.
    expect(
      buildLocalNoteGraph(index, 'concept:garden').nodes.length,
      greaterThan(20),
    );
  });

  test('a tag that names no topic is no hub', () {
    NoteRef note(String id) => NoteRef(
      id: id,
      path: '$id.typ',
      title: id,
      outgoingLinks: const [],
      tags: const ['garden', 'journal', '2026'],
    );
    final graph = buildNoteGraph(
      VaultIndex(
        notesByPath: {'a.typ': note('a'), 'b.typ': note('b')},
        backlinksByTarget: const {},
      ),
    );
    expect(
      [
        for (final n in graph.nodes)
          if (n.kind == GraphNodeKind.concept) n.path,
      ],
      ['concept:garden'],
    );
  });
}

bool _isGraphPaint(Widget widget) =>
    widget is CustomPaint && widget.painter is GraphPainter;
