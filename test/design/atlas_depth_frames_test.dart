import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum/atlas_views.dart';
import 'package:anthorum_ui/graph.dart' show GraphView;
import 'package:anthorum/widgets/atlas_bar.dart';
import 'package:anthorum_ui/ds/constants.dart' show anthorumTheme;
import 'package:anthorum_core/graph.dart' show NoteOrigin;
import 'package:anthorum_core/anthorum_core.dart' show NoteRef, VaultIndex;

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';
import '../support/index_links.dart';

NoteRef _note(String path, String title) => NoteRef(
  id: path,
  path: path,
  title: title,
  outgoingLinks: const [],
  modifiedMillis: DateTime(2026, 12, 1).millisecondsSinceEpoch,
);

VaultIndex _index() => withOutgoingLinks(_bare());

VaultIndex _bare() {
  final notes = [
    _note('lab.typ', 'Lab'),
    _note('bench.typ', 'Bench'),
    _note('scope.typ', 'Scope'),
    _note('shelf.typ', 'Shelf'),
  ];
  return VaultIndex(
    notesByPath: {for (final note in notes) note.path: note},
    backlinksByTarget: const {
      'bench.typ': ['lab.typ'],
      'scope.typ': ['lab.typ'],
      'shelf.typ': ['lab.typ'],
    },
  );
}

void main() {
  Future<void> pumpBar(
    WidgetTester tester,
    AtlasState state, {
    ValueChanged<AtlasState>? onChanged,
  }) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AtlasBar(
            atlas: state,
            onChanged: onChanged ?? (_) {},
            kinds: const {'article': 12, 'audio': 3, 'daily': 40},
            origins: const {
              NoteOrigin.typed: 12,
              NoteOrigin.extracted: 9,
              NoteOrigin.institutional: 6,
              NoteOrigin.imported: 3,
            },
          ),
        ),
      ),
    );
  }

  Future<void> openFilters(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Filters'));
    await tester.pumpAndSettle();
  }

  testWidgets('Neighbourhood Filters exposes and changes depth', (
    tester,
  ) async {
    AtlasState current = const AtlasState(map: 'local');
    AtlasState? changed;
    await pumpBar(
      tester,
      current,
      onChanged: (next) {
        changed = next;
        current = next;
      },
    );
    await openFilters(tester);

    expect(find.text('Depth'), findsOneWidget);
    expect(find.text('1 hop'), findsOneWidget);
    expect(find.text('2 hops'), findsOneWidget);
    expect(find.text('3 hops'), findsOneWidget);
    final control = find.byKey(const Key('atlas-depth'));
    expect(control, findsOneWidget);
    expect(tester.widget<SegmentedButton<int>>(control).selected, {2});

    await tester.tap(find.text('3 hops'));
    await tester.pumpAndSettle();
    expect(changed?.depth, 3);
    expect(tester.widget<SegmentedButton<int>>(control).selected, {3});
  });

  for (final map in [
    'timeline',
    'allFiles',
    'structure',
    'conceptMap',
    'voronoi',
  ]) {
    testWidgets('$map Filters has no Neighbourhood depth', (tester) async {
      await pumpBar(tester, AtlasState(map: map));
      await openFilters(tester);
      expect(find.byKey(const Key('atlas-depth')), findsNothing);
    });
  }

  testWidgets('Reset leaves depth untouched and it is not a filter', (
    tester,
  ) async {
    AtlasState current = const AtlasState(
      map: 'local',
      depth: 3,
      showSuggestions: false,
    );
    await pumpBar(tester, current, onChanged: (next) => current = next);
    await openFilters(tester);
    expect(current.activeFilters, 0);
    expect(find.text('Reset'), findsOneWidget);
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    expect(current.depth, 3);
    expect(current.activeFilters, 0);
  });

  testWidgets('Neighbourhood depth section does not overflow at 360 dp', (
    tester,
  ) async {
    await pumpBar(tester, const AtlasState(map: 'local'));
    await openFilters(tester);
    expect(tester.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets('Neighbourhood depth sheet frame · ${brightness.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final atlas = const AtlasState(map: 'local');
      final index = _index();
      final graph = buildAtlasMap(atlas, index, focusPath: 'lab.typ');
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Scaffold(
            appBar: AppBar(
              title: const Text('Graph'),
              actions: const [Icon(Icons.more_vert)],
            ),
            body: Column(
              children: [
                AtlasBar(
                  atlas: atlas,
                  onChanged: (_) {},
                  kinds: const {'article': 12, 'audio': 3, 'daily': 40},
                  origins: const {
                    NoteOrigin.typed: 12,
                    NoteOrigin.extracted: 9,
                    NoteOrigin.institutional: 6,
                    NoteOrigin.imported: 3,
                  },
                ),
                Expanded(
                  child: GraphView(
                    graph: graph,
                    currentPath: null,
                    onOpenPath: (_) {},
                    atlas: atlas,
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
      await openFilters(tester);
      expect(tester.takeException(), isNull);
      final mode = brightness.name;
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/graph_local_depth_$mode.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final screens =
          jsonDecode(File('design/screens.json').readAsStringSync()) as Map;
      final drift =
          ((screens['frames'] as Map)['graph_local_depth'] as Map)['knownDrift']
              as List? ??
          const [];
      final result = compareScreen(
        tester,
        frameDigest(spec),
        brightness: brightness,
        knownDrift: drift.cast<String>().toSet(),
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }
  for (final brightness in Brightness.values) {
    testWidgets('Graph scope filter frame · ${brightness.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final atlas = const AtlasState(map: 'local', scope: 'projects/thesis/');
      final index = _index();
      final graph = buildAtlasMap(atlas, index, focusPath: 'lab.typ');
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Scaffold(
            appBar: AppBar(
              title: const Text('Graph'),
              actions: const [Icon(Icons.more_vert)],
            ),
            body: Column(
              children: [
                AtlasBar(
                  atlas: atlas,
                  onChanged: (_) {},
                  kinds: const {'article': 12, 'audio': 3, 'daily': 40},
                  origins: const {
                    NoteOrigin.typed: 12,
                    NoteOrigin.extracted: 9,
                    NoteOrigin.institutional: 6,
                    NoteOrigin.imported: 3,
                  },
                  scopes: const [
                    AtlasScope('Dissertation', 'projects/thesis/'),
                    AtlasScope('UX group project', 'ext/ux-group/'),
                  ],
                ),
                Expanded(
                  child: GraphView(
                    graph: graph,
                    currentPath: null,
                    onOpenPath: (_) {},
                    atlas: atlas,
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
      await openFilters(tester);
      expect(tester.takeException(), isNull);
      final mode = brightness.name;
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/graph_scope_$mode.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final screens =
          jsonDecode(File('design/screens.json').readAsStringSync()) as Map;
      final drift =
          ((screens['frames'] as Map)['graph_scope'] as Map)['knownDrift']
              as List? ??
          const [];
      final result = compareScreen(
        tester,
        frameDigest(spec),
        brightness: brightness,
        knownDrift: drift.cast<String>().toSet(),
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }
  for (final brightness in Brightness.values) {
    testWidgets('Graph views menu frame (GF.7) · ${brightness.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final atlas = const AtlasState(map: 'local', scope: 'projects/thesis/');
      final index = _index();
      final graph = buildAtlasMap(atlas, index, focusPath: 'lab.typ');
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Scaffold(
            appBar: AppBar(
              title: const Text('Graph'),
              actions: const [Icon(Icons.more_vert)],
            ),
            body: Column(
              children: [
                AtlasBar(
                  atlas: atlas,
                  onChanged: (_) {},
                  kinds: const {'article': 12, 'audio': 3, 'daily': 40},
                  origins: const {
                    NoteOrigin.typed: 12,
                    NoteOrigin.extracted: 9,
                    NoteOrigin.institutional: 6,
                    NoteOrigin.imported: 3,
                  },
                  scopes: const [
                    AtlasScope('Dissertation', 'projects/thesis/'),
                    AtlasScope('UX group project', 'ext/ux-group/'),
                  ],
                  views: const [
                    AtlasView(
                      name: 'Work',
                      state: AtlasState(map: 'local'),
                    ),
                  ],
                  onSaveView: (_) {},
                  onApplyView: (_) {},
                  onDeleteView: (_) {},
                  onExport: (_) {},
                ),
                Expanded(
                  child: GraphView(
                    graph: graph,
                    currentPath: null,
                    onOpenPath: (_) {},
                    atlas: atlas,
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
      await tester.tap(find.byTooltip('Views'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final mode = brightness.name;
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/graph_views_menu_$mode.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final screens =
          jsonDecode(File('design/screens.json').readAsStringSync()) as Map;
      final drift =
          ((screens['frames'] as Map)['graph_views_menu'] as Map)['knownDrift']
              as List? ??
          const [];
      final result = compareScreen(
        tester,
        frameDigest(spec),
        brightness: brightness,
        knownDrift: drift.cast<String>().toSet(),
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }
}
