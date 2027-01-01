import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum/atlas_views.dart';
import 'package:anthorum_ui/graph.dart'
    show GraphLegend, GraphPainter, GraphView;
import 'package:anthorum/widgets/atlas_bar.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_core/graph.dart' show buildStructureGraph;
import 'package:anthorum_core/anthorum_core.dart'
    show NoteRef, PkmsProblem, PkmsSeverity, VaultIndex;

import '../support/memory_vault.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

NoteRef _note(String path, String title, {List<String> partOf = const []}) =>
    NoteRef(
      id: path,
      path: path,
      title: title,
      outgoingLinks: const [],
      partOf: partOf,
    );

VaultIndex _structureIndex({bool problem = false}) {
  final notes = [
    _note('lab.typ', 'Lab'),
    _note('bench.typ', 'Bench', partOf: ['lab.typ']),
    _note('shelf.typ', 'Shelf', partOf: ['lab.typ']),
    _note('scope.typ', 'Scope', partOf: ['bench.typ']),
    _note('kit.typ', 'Kit', partOf: ['shelf.typ']),
  ];
  return VaultIndex(
    notesByPath: {for (final note in notes) note.path: note},
    backlinksByTarget: const {},
    problems: [
      if (problem)
        const PkmsProblem(
          code: 'broken-link',
          severity: PkmsSeverity.warning,
          subject: 'bench.typ',
          message: 'broken link: missing',
        ),
    ],
  );
}

void main() {
  test('Structure is listed after Timeline', () {
    expect(atlasMaps['structure'], 'Structure');
    expect(
      atlasMaps.keys.toList().indexOf('structure'),
      atlasMaps.keys.toList().indexOf('timeline') + 1,
    );
  });

  testWidgets('AtlasBar labels and lists Structure', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AtlasBar(
            atlas: const AtlasState(map: 'structure'),
            onChanged: (_) {},
            kinds: const {},
            origins: const {},
          ),
        ),
      ),
    );

    expect(find.text('Structure'), findsOneWidget);
    await tester.tap(find.byTooltip('Graph view'));
    await tester.pumpAndSettle();
    expect(find.text('Structure'), findsNWidgets(2));
  });

  test('saved Structure view survives readAtlasViews', () async {
    final storage = MemoryVault();
    await storage.writeText(
      atlasViewsPath,
      jsonEncode({
        'schema': 1,
        'views': [
          {'name': 'Structure view', 'map': 'structure'},
        ],
      }),
    );

    final views = await readAtlasViews(storage);
    expect(views.single.state.map, 'structure');
  });

  for (final (brightness, problem) in [
    for (final b in Brightness.values) ...[(b, false), (b, true)],
  ]) {
    final frame = problem ? 'graph_problem_ring' : 'graph_structure';
    testWidgets('$frame screen and frame · ${brightness.name}', (tester) async {
      tester.view.physicalSize = const Size(360, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final graph = buildStructureGraph(_structureIndex(problem: problem));

      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Scaffold(
            appBar: AppBar(title: const Text('Graph')),
            body: Column(
              children: [
                AtlasBar(
                  atlas: const AtlasState(map: 'structure'),
                  onChanged: (_) {},
                  kinds: const {},
                  origins: const {},
                ),
                Expanded(
                  child: GraphView(
                    graph: graph,
                    currentPath: null,
                    onOpenPath: (_) {},
                    atlas: const AtlasState(map: 'structure'),
                  ),
                ),
              ],
            ),
            bottomNavigationBar: NavigationBar(
              selectedIndex: 2,
              destinations: const [
                NavigationDestination(icon: Icon(Icons.today), label: 'Today'),
                NavigationDestination(
                  icon: Icon(Icons.search),
                  label: 'Search',
                ),
                NavigationDestination(
                  icon: Icon(Icons.more_horiz),
                  label: 'More',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Red ring: this page has a problem'),
        problem ? findsOneWidget : findsNothing,
      );
      expect(find.byType(GraphLegend), findsOneWidget);
      expect(find.text('Part of'), findsOneWidget);
      // The painter owns the node semantics, which find.bySemanticsLabel cannot
      // reach; check each node centre in the transformed painter coordinates.
      final viewport = tester.getSize(find.byType(InteractiveViewer));
      final painter =
          tester
                  .widget<CustomPaint>(
                    find.byWidgetPredicate(
                      (w) => w is CustomPaint && w.painter is GraphPainter,
                    ),
                  )
                  .painter!
              as GraphPainter;
      for (final path in ['lab', 'bench', 'shelf', 'scope', 'kit']) {
        final centre = MatrixUtils.transformPoint(
          painter.transform.value,
          painter.positions['$path.typ']!,
        );
        expect(
          (Offset.zero & viewport).contains(centre),
          isTrue,
          reason: '$path centre $centre is outside the graph viewport',
        );
      }

      final mode = brightness.name;
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/${frame}_$mode.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final screens =
          jsonDecode(File('design/screens.json').readAsStringSync()) as Map;
      final frames = screens['frames'] as Map;
      final drift = ((frames[frame] as Map)['knownDrift'] as List? ?? const [])
          .cast<String>()
          .toSet();
      final result = compareScreen(
        tester,
        frameDigest(spec),
        brightness: brightness,
        knownDrift: drift,
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }
}
