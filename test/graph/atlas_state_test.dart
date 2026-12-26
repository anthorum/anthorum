import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum_ui/graph.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/widgets/atlas_bar.dart';
import 'package:anthorum_core/graph.dart' show NoteOrigin;

NoteRef _note(
  String path,
  String kind, {
  List<String> links = const [],
  Map<String, Object?> properties = const {},
  int? modifiedMillis,
}) => NoteRef(
  id: path,
  path: path,
  title: path,
  kind: kind,
  outgoingLinks: links,
  properties: properties,
  modifiedMillis: modifiedMillis,
);

final _index = VaultIndex(
  notesByPath: {
    'day.typ': _note('day.typ', 'daily', links: ['voice.typ', 'lab.typ']),
    'voice.typ': _note('voice.typ', 'audio'),
    'lab.typ': _note('lab.typ', 'place', properties: {'source': 'openlabtwin'}),
    'alone.typ': _note('alone.typ', 'note'),
  },
  backlinksByTarget: {
    'voice.typ': ['day.typ'],
    'lab.typ': ['day.typ'],
  },
);

const _territoryCommunities = CommunityMap(
  tagToCluster: {},
  noteToCluster: {'a1': 'ai', 'a2': 'ai', 'p1': 'ai', 'd1': 'food'},
  clusterOrder: ['ai', 'food'],
);

VaultIndex _territoryIndex({DateTime? now}) {
  final instant = now ?? DateTime.utc(2026, 12, 2);
  return VaultIndex(
    notesByPath: {
      'a1': _note(
        'a1',
        'article',
        modifiedMillis: instant.millisecondsSinceEpoch,
      ),
      'a2': _note(
        'a2',
        'article',
        modifiedMillis: instant
            .subtract(const Duration(days: 365))
            .millisecondsSinceEpoch,
      ),
      'p1': _note('p1', 'place', properties: const {'source': 'openlabtwin'}),
      'd1': _note('d1', 'daily'),
    },
    backlinksByTarget: const {},
  );
}

void main() {
  test('blank atlas search matches every node title', () {
    const node = GraphNode(path: 'a.typ', title: 'Laser Cutter');
    expect(atlasNodeMatches(node, ''), isTrue);
    expect(atlasNodeMatches(node, '  '), isTrue);
  });

  test('atlas search matches trimmed title text without case sensitivity', () {
    const node = GraphNode(path: 'a.typ', title: 'Laser Cutter');
    expect(atlasNodeMatches(node, 'cutter'), isTrue);
    expect(atlasNodeMatches(node, 'LASER '), isTrue);
    expect(atlasNodeMatches(node, 'printer'), isFalse);
  });

  test('atlas search matches a name written in the other script', () {
    const node = GraphNode(
      path: 'screenshots/s.typ',
      title: 'Orquestra Gulbenkian Stravinsky Petrouchka',
    );
    expect(atlasNodeMatches(node, 'Стравинский'), isTrue);
    expect(atlasNodeMatches(node, 'Stravinsky'), isTrue);
    expect(atlasNodeMatches(node, 'Прокофьев'), isFalse);
  });

  test('atlas search matches hub and day nodes by title', () {
    const hub = GraphNode(
      path: 'concept:laser',
      title: 'Laser Tools',
      kind: GraphNodeKind.concept,
    );
    const day = GraphNode(
      path: '2026-12-02',
      title: 'Cutter Workshop',
      kind: GraphNodeKind.day,
    );
    expect(atlasNodeMatches(hub, 'tools'), isTrue);
    expect(atlasNodeMatches(day, 'cutter'), isTrue);
  });

  test('query state does not change graph key or active filters', () {
    const base = AtlasState(hiddenKinds: {'audio'});
    final searched = base.copyWith(query: 'x');
    expect(searched.query, 'x');
    expect(searched.copyWith().query, 'x');
    expect(searched.graphKey, base.graphKey);
    expect(searched.activeFilters, base.activeFilters);
  });

  test('query does not filter the index', () {
    expect(
      identical(
        filterIndexForAtlas(_index, const AtlasState(query: 'x')),
        _index,
      ),
      isTrue,
    );
  });

  test('nothing hidden returns the same index', () {
    expect(
      identical(filterIndexForAtlas(_index, const AtlasState()), _index),
      isTrue,
    );
  });

  test('hiding an origin drops its notes and their backlinks', () {
    final filtered = filterIndexForAtlas(
      _index,
      const AtlasState(hiddenOrigins: {NoteOrigin.institutional}),
    );
    expect(filtered.notesByPath.keys, isNot(contains('lab.typ')));
    expect(filtered.backlinksByTarget.keys, ['voice.typ']);
    expect(buildNoteGraph(filtered).edges.map((e) => e.to), ['voice.typ']);
  });

  test('hiding a kind keeps the focused note', () {
    final filtered = filterIndexForAtlas(
      _index,
      const AtlasState(hiddenKinds: {'audio'}),
      keep: 'voice.typ',
    );
    expect(filtered.notesByPath.keys, contains('voice.typ'));
    expect(
      filterIndexForAtlas(
        _index,
        const AtlasState(hiddenKinds: {'audio'}),
      ).notesByPath.keys,
      isNot(contains('voice.typ')),
    );
  });

  test('unlinked only keeps notes with no edges', () {
    final graph = applyAtlasFilter(
      buildNoteGraph(_index),
      const AtlasState(unlinkedOnly: true),
    );
    expect(graph.nodes.map((n) => n.path), ['alone.typ']);
    expect(graph.edges, isEmpty);
  });

  test('hiding suggestions drops proposed edges, keeps nodes', () {
    const graph = NoteGraph(
      nodes: [
        GraphNode(path: 'a', title: 'a'),
        GraphNode(path: 'b', title: 'b'),
      ],
      edges: [GraphEdge(from: 'a', to: 'b', status: KnowledgeStatus.proposed)],
    );
    final hidden = applyAtlasFilter(
      graph,
      const AtlasState(showSuggestions: false),
    );
    expect(hidden.nodes, hasLength(2));
    expect(hidden.edges, isEmpty);
    expect(
      identical(applyAtlasFilter(graph, const AtlasState()), graph),
      isTrue,
    );
  });

  test('graph key ignores lens, map and edge kinds', () {
    const base = AtlasState();
    expect(
      base
          .copyWith(
            lens: AtlasLens.origin,
            map: 'allFiles',
            hiddenEdges: {GraphEdgeKind.tag},
          )
          .graphKey,
      base.graphKey,
    );
    expect(
      base.copyWith(hiddenKinds: {'audio'}).graphKey,
      isNot(base.graphKey),
    );
  });

  test('lens colours: same kind same colour, hubs neutral', () {
    final scheme = ColorScheme.fromSeed(seedColor: Colors.blue);
    const audio = GraphNode(path: 'a', title: 'a', noteKind: 'audio');
    const audio2 = GraphNode(path: 'b', title: 'b', noteKind: 'audio');
    const hub = GraphNode(
      path: 'concept:x',
      title: 'x',
      kind: GraphNodeKind.concept,
    );
    expect(
      lensColor(audio, AtlasLens.kind, scheme),
      lensColor(audio2, AtlasLens.kind, scheme),
    );
    expect(lensColor(hub, AtlasLens.kind, scheme), isNull);
    expect(lensColor(hub, AtlasLens.origin, scheme), isNull);
    expect(
      lensColor(
        const GraphNode(
          path: 'l',
          title: 'l',
          origin: NoteOrigin.institutional,
        ),
        AtlasLens.origin,
        scheme,
      ),
      originColor(NoteOrigin.institutional, scheme),
    );
  });

  test('recency fade follows the edit age rules', () {
    final now = DateTime.utc(2026, 12, 2);
    final day = const Duration(days: 1).inMilliseconds;
    expect(recencyFade(now.millisecondsSinceEpoch, now), 1.0);
    expect(
      recencyFade(now.millisecondsSinceEpoch - (182.5 * day).round(), now),
      closeTo(0.6, 0.001),
    );
    expect(recencyFade(now.millisecondsSinceEpoch - 365 * day, now), 0.2);
    expect(recencyFade(now.millisecondsSinceEpoch - 400 * day, now), 0.2);
    expect(recencyFade(now.millisecondsSinceEpoch + day, now), 1.0);
    expect(recencyFade(null, now), 0.2);
  });

  test('recency lens preserves the primary colour and fades note alpha', () {
    final now = DateTime.utc(2026, 12, 2);
    final day = const Duration(days: 1).inMilliseconds;
    final scheme = ColorScheme.fromSeed(seedColor: Colors.blue);
    final today = GraphNode(
      path: 'today',
      title: 'Today',
      modifiedMillis: now.millisecondsSinceEpoch,
    );
    final old = GraphNode(
      path: 'old',
      title: 'Old',
      modifiedMillis: now.millisecondsSinceEpoch - 365 * day,
    );
    final unknown = const GraphNode(path: 'unknown', title: 'Unknown');

    final todayColor = lensColor(today, AtlasLens.recency, scheme, now: now)!;
    expect(todayColor.a, closeTo(1.0, 0.001));
    expect(
      todayColor.toARGB32() & 0xFFFFFF,
      scheme.primary.toARGB32() & 0xFFFFFF,
    );

    final oldColor = lensColor(old, AtlasLens.recency, scheme, now: now)!;
    expect(oldColor.a, closeTo(0.2, 0.001));
    expect(
      oldColor.toARGB32() & 0xFFFFFF,
      scheme.primary.toARGB32() & 0xFFFFFF,
    );

    expect(
      lensColor(unknown, AtlasLens.recency, scheme, now: now)!.a,
      closeTo(0.2, 0.001),
    );
  });

  test('recency lens leaves hub and day nodes neutral', () {
    final scheme = ColorScheme.fromSeed(seedColor: Colors.blue);
    const hub = GraphNode(
      path: 'concept:x',
      title: 'x',
      kind: GraphNodeKind.concept,
    );
    const day = GraphNode(
      path: '2026-12-02',
      title: 'Today',
      kind: GraphNodeKind.day,
    );
    expect(lensColor(hub, AtlasLens.recency, scheme), isNull);
    expect(lensColor(day, AtlasLens.recency, scheme), isNull);
  });

  test('Territory Topic lens leaves cells on their topic colours', () {
    final index = _territoryIndex();
    expect(
      territoryLensColors(
        index,
        _territoryCommunities,
        AtlasLens.topic,
        ColorScheme.fromSeed(seedColor: Colors.blue),
      ),
      isEmpty,
    );
  });

  test('Territory Kind lens uses the most common note kind per cell', () {
    final scheme = ColorScheme.fromSeed(seedColor: Colors.blue);
    final colors = territoryLensColors(
      _territoryIndex(),
      _territoryCommunities,
      AtlasLens.kind,
      scheme,
    );
    expect(colors['ai'], kindColor('article', scheme));
    expect(colors['food'], kindColor('daily', scheme));
  });

  test(
    'Territory Origin lens uses the most common origin and breaks ties by enum order',
    () {
      final scheme = ColorScheme.fromSeed(seedColor: Colors.blue);
      final index = _territoryIndex();
      final colors = territoryLensColors(
        index,
        _territoryCommunities,
        AtlasLens.origin,
        scheme,
      );
      expect(colors['ai'], originColor(NoteOrigin.imported, scheme));
      expect(colors['food'], originColor(NoteOrigin.typed, scheme));

      final tied = CommunityMap(
        tagToCluster: const {},
        noteToCluster: const {'a1': 'ai', 'p1': 'ai'},
        clusterOrder: const ['ai'],
      );
      expect(
        territoryLensColors(index, tied, AtlasLens.origin, scheme)['ai'],
        originColor(NoteOrigin.institutional, scheme),
      );
    },
  );

  test(
    'Territory Recency lens uses mean note fade including unknown times',
    () {
      final now = DateTime.utc(2026, 12, 2);
      final scheme = ColorScheme.fromSeed(seedColor: Colors.blue);
      final colors = territoryLensColors(
        _territoryIndex(now: now),
        _territoryCommunities,
        AtlasLens.recency,
        scheme,
        now: now,
      );
      expect(colors['ai']!.a, closeTo((1.0 + 0.2 + 0.2) / 3, 0.001));
      expect(colors['food']!.a, closeTo(0.2, 0.001));
      expect(
        colors['ai']!.toARGB32() & 0xFFFFFF,
        scheme.primary.toARGB32() & 0xFFFFFF,
      );
    },
  );

  test('Territory colours omit empty clusters and unknown note paths', () {
    final scheme = ColorScheme.fromSeed(seedColor: Colors.blue);
    final communities = CommunityMap(
      tagToCluster: const {},
      noteToCluster: const {
        'a1': 'ai',
        'a2': 'ai',
        'p1': 'ai',
        'd1': 'food',
        'missing.typ': 'ghost',
      },
      clusterOrder: const ['ai', 'food', 'empty', 'ghost'],
    );
    expect(
      territoryLensColors(
        _territoryIndex(),
        communities,
        AtlasLens.kind,
        scheme,
      ).keys,
      {'ai', 'food'},
    );
  });

  test('Territory Kind lens breaks ties by alphabetic kind order', () {
    final scheme = ColorScheme.fromSeed(seedColor: Colors.blue);
    final index = VaultIndex(
      notesByPath: {
        'article.typ': _note('article.typ', 'article'),
        'audio.typ': _note('audio.typ', 'audio'),
      },
      backlinksByTarget: const {},
    );
    final communities = CommunityMap(
      tagToCluster: const {},
      noteToCluster: const {'article.typ': 'mixed', 'audio.typ': 'mixed'},
      clusterOrder: const ['mixed'],
    );
    expect(
      territoryLensColors(index, communities, AtlasLens.kind, scheme)['mixed'],
      kindColor('article', scheme),
    );
  });

  test('recency lens label and enum order are stable', () {
    expect(atlasLensLabels[AtlasLens.recency], 'Recency');
    expect(AtlasLens.values.map((lens) => lens.name), [
      'topic',
      'kind',
      'origin',
      'recency',
    ]);
  });

  test('counts per kind and origin', () {
    final counts = atlasCounts(_index);
    expect(counts.kinds, {'daily': 1, 'audio': 1, 'place': 1, 'note': 1});
    expect(counts.origins, {
      NoteOrigin.typed: 2,
      NoteOrigin.extracted: 1,
      NoteOrigin.institutional: 1,
    });
  });

  testWidgets('atlas bar switches map and filters by kind and origin', (
    tester,
  ) async {
    var atlas = const AtlasState();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => AtlasBar(
              atlas: atlas,
              onChanged: (next) => setState(() => atlas = next),
              kinds: const {'article': 2, 'audio': 1},
              origins: const {NoteOrigin.imported: 2, NoteOrigin.extracted: 1},
              unlinked: 1,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Graph view'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Territory').last);
    await tester.pumpAndSettle();
    expect(atlas.map, 'voronoi');

    await tester.tap(find.byTooltip('Filters'));
    await tester.pumpAndSettle();
    expect(find.text('article · 2'), findsOneWidget);
    expect(find.text('Extracted · 1'), findsOneWidget);
    expect(find.text('Typed · 0'), findsNothing);
    await tester.tap(find.text('audio · 1'));
    await tester.pumpAndSettle();
    expect(atlas.hiddenKinds, {'audio'});
    await tester.tap(find.text('Imported · 2'));
    await tester.tap(find.text('Only unlinked pages (1)'));
    await tester.pumpAndSettle();
    expect(atlas.hiddenOrigins, {NoteOrigin.imported});
    expect(atlas.unlinkedOnly, isTrue);
    expect(atlas.activeFilters, 3);
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    expect(atlas.activeFilters, 0);
  });

  testWidgets('atlas bar fits a narrow phone', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AtlasBar(
            atlas: const AtlasState(
              map: 'local',
              lens: AtlasLens.origin,
              hiddenKinds: {'audio'},
            ),
            onChanged: (_) {},
            kinds: const {},
            origins: const {},
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('atlas bar colour menu lists recency', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AtlasBar(
            atlas: const AtlasState(),
            onChanged: (_) {},
            kinds: const {},
            origins: const {},
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Colour by'));
    await tester.pumpAndSettle();
    expect(find.text('Topic').last, findsOneWidget);
    expect(find.text('Kind'), findsOneWidget);
    expect(find.text('Origin'), findsOneWidget);
    expect(find.text('Recency'), findsOneWidget);
  });

  // FR device pass 2026-12-03: the map menu read "N…" on a 360 dp phone.
  testWidgets('atlas bar shows the whole map name at 360 dp', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final map in ['local', 'structure', 'timeline']) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AtlasBar(
              atlas: AtlasState(map: map),
              onChanged: (_) {},
              kinds: const {},
              origins: const {},
              views: const [],
              onApplyView: (_) {},
              onSaveView: (_) {},
            ),
          ),
        ),
      );
      // The test font is wider than Roboto: check the room, not the glyphs.
      // "Neighbourhood" in Roboto 14 needs about 140 dp with its arrow.
      expect(
        tester.getSize(find.byTooltip('Graph view')).width,
        greaterThanOrEqualTo(150),
        reason: map,
      );
      expect(tester.getSize(find.byTooltip('Colour by')).width, 48);
      // The whole word is laid out, then scaled to fit: never an ellipsis.
      final label = tester.renderObject<RenderParagraph>(
        find.text(atlasMaps[map]!),
      );
      expect(label.didExceedMaxLines, isFalse, reason: map);
    }
  });

  testWidgets('atlas bar search reports the query and is hidden on Territory', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final seen = <AtlasState>[];
    Widget bar(AtlasState atlas) => MaterialApp(
      home: Scaffold(
        body: AtlasBar(
          atlas: atlas,
          onChanged: seen.add,
          kinds: const {},
          origins: const {},
        ),
      ),
    );
    await tester.pumpWidget(bar(const AtlasState()));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Search the map'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('atlas-search')), 'laser');
    expect(seen.last.query, 'laser');
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('atlas-search')), findsNothing);

    await tester.pumpWidget(bar(const AtlasState(map: 'voronoi')));
    expect(find.byTooltip('Search the map'), findsNothing);
  });
}
