import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum_ui/graph.dart' show GraphView;
import 'package:anthorum/widgets/atlas_bar.dart';
import 'package:anthorum_ui/ds/constants.dart' show anthorumTheme;
import 'package:anthorum_core/graph.dart' show NoteOrigin, buildTimelineGraph;
import 'package:anthorum_core/anthorum_core.dart' show NoteRef, VaultIndex;

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

NoteRef _note(String path, String title) => NoteRef(
  id: path,
  path: path,
  title: title,
  kind: 'article',
  outgoingLinks: const [],
  modifiedMillis: DateTime(2026, 12, 1).millisecondsSinceEpoch,
);

VaultIndex _index() {
  final notes = [
    _note('reef.typ', 'Reef notes'),
    _note('bench.typ', 'Bench log'),
    _note('scope.typ', 'Scope setup'),
    _note('kit.typ', 'Kit list'),
  ];
  return VaultIndex(
    notesByPath: {for (final note in notes) note.path: note},
    backlinksByTarget: const {},
  );
}

void main() {
  Future<void> pumpBar(
    WidgetTester tester,
    AtlasState state, {
    ValueChanged<AtlasState>? onChanged,
    Map<String, int> kinds = const {},
    Map<NoteOrigin, int> origins = const {},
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
            kinds: kinds,
            origins: origins,
          ),
        ),
      ),
    );
  }

  Future<void> openFilters(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Filters'));
    await tester.pumpAndSettle();
  }

  testWidgets('Filter sheet shows kind and origin counts', (tester) async {
    await pumpBar(
      tester,
      const AtlasState(map: 'local'),
      kinds: const {'article': 12},
      origins: const {NoteOrigin.typed: 5},
    );
    await openFilters(tester);

    expect(find.text('article · 12'), findsOneWidget);
    expect(find.text('Typed · 5'), findsOneWidget);
  });

  testWidgets('Timeline Filters exposes and keeps the selected window', (
    tester,
  ) async {
    AtlasState current = const AtlasState(map: 'timeline');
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

    expect(find.text('Window'), findsOneWidget);
    expect(find.text('7 days'), findsOneWidget);
    expect(find.text('30 days'), findsOneWidget);
    expect(find.text('45 days'), findsOneWidget);
    expect(find.text('90 days'), findsOneWidget);
    final control = find.byKey(const Key('atlas-window'));
    expect(control, findsOneWidget);
    expect(tester.widget<SegmentedButton<int>>(control).selected, {45});

    await tester.tap(find.text('7 days'));
    await tester.pumpAndSettle();
    expect(changed?.windowDays, 7);
    expect(tester.widget<SegmentedButton<int>>(control).selected, {7});
  });

  for (final map in [
    'local',
    'allFiles',
    'structure',
    'conceptMap',
    'voronoi',
  ]) {
    testWidgets('$map Filters has no Timeline window', (tester) async {
      await pumpBar(tester, AtlasState(map: map));
      await openFilters(tester);
      expect(find.byKey(const Key('atlas-window')), findsNothing);
    });
  }

  testWidgets('Reset leaves the window untouched and it is not a filter', (
    tester,
  ) async {
    AtlasState current = const AtlasState(
      map: 'timeline',
      windowDays: 7,
      showSuggestions: false,
    );
    await pumpBar(tester, current, onChanged: (next) => current = next);
    await openFilters(tester);
    expect(current.activeFilters, 0);
    expect(find.text('Reset'), findsOneWidget);
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    expect(current.windowDays, 7);
    expect(current.activeFilters, 0);
  });

  testWidgets('Timeline section adds height without overflowing at 360 dp', (
    tester,
  ) async {
    await pumpBar(tester, const AtlasState(map: 'local'));
    await openFilters(tester);
    final withoutSection = tester.getSize(find.byType(BottomSheet)).height;
    expect(tester.takeException(), isNull);
    // Close the sheet by tapping its barrier.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await pumpBar(tester, const AtlasState(map: 'timeline'));
    await openFilters(tester);
    final withSection = tester.getSize(find.byType(BottomSheet)).height;
    expect(withSection, greaterThan(withoutSection));
    expect(tester.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets('Timeline window sheet frame · ${brightness.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final atlas = const AtlasState(map: 'timeline');
      final index = _index();
      final graph = buildTimelineGraph(index, const {
        'reef.typ': '2026-11-28',
        'bench.typ': '2026-11-29',
        'scope.typ': '2026-11-30',
        'kit.typ': '2026-12-01',
      }, windowDays: atlas.windowDays);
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
      final mode = brightness.name;
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/graph_timeline_window_$mode.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final screens =
          jsonDecode(File('design/screens.json').readAsStringSync()) as Map;
      final drift =
          ((screens['frames'] as Map)['graph_timeline_window']
                  as Map)['knownDrift']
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
