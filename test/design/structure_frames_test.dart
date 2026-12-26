import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum/atlas_views.dart';
import 'package:anthorum_ui/graph.dart'
    show GraphLegend, GraphPainter, GraphView;
import 'package:anthorum/widgets/atlas_bar.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_core/graph.dart' show buildStructureGraph;
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/anthorum_core.dart' show NoteRef, VaultIndex;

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

VaultIndex _structureIndex() {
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
  );
}

class _MemoryStorage extends VaultStorage {
  final files = <String, Uint8List>{};

  @override
  Future<bool> exists(String path) async => files.containsKey(path);

  @override
  Future<void> createDirectory(String path) async {}

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async => const [];

  @override
  Future<VaultStorageEntry?> stat(String path) async => null;

  @override
  Future<Uint8List> readBytes(String path) async => files[path]!;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async =>
      files[path] = Uint8List.fromList(bytes);

  @override
  Future<void> delete(String path) async => files.remove(path);

  @override
  Future<String> hash(String path) async => 'fake';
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
    final storage = _MemoryStorage();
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

  for (final brightness in Brightness.values) {
    testWidgets('Structure screen and frame · ${brightness.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final graph = buildStructureGraph(_structureIndex());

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
                      'design/figcraft/specs/graph_structure_$mode.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final screens =
          jsonDecode(File('design/screens.json').readAsStringSync()) as Map;
      final frames = screens['frames'] as Map;
      final drift =
          ((frames['graph_structure'] as Map)['knownDrift'] as List? ??
                  const [])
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
