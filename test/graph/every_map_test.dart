// Every map of the graph screen with 64 made-up pages, on a phone and a
// computer, light and dark. With RENDER_DIR set it also saves the pictures:
//
//   RENDER_DIR=/tmp/maps flutter test test/graph/every_map_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:anthorum/voronoi_view.dart';
import 'package:anthorum/widgets/atlas_bar.dart';
import 'package:anthorum_core/anthorum_core.dart' show NoteRef, VaultIndex;
import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/graph.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/made_up_box.dart';
import '../support/material_fonts.dart';
import '../support/settle.dart';

void main() {
  final renderDir = Platform.environment['RENDER_DIR'];
  final shot = GlobalKey();
  final index = madeUpBox();
  final communities = computeCommunities(index);
  // The box of somebody who started last week: a few tags, most pages alone.
  final smallBox = VaultIndex(
    notesByPath: {
      for (var i = 0; i < 30; i++)
        'notes/new-$i.typ': NoteRef(
          id: 'new-$i',
          path: 'notes/new-$i.typ',
          title: 'New page $i',
          outgoingLinks: const [],
          tags: [
            if (i < 2) 'garden',
            if (i >= 2 && i < 5) 'books',
            if (i >= 4 && i < 6) 'study',
          ],
        ),
    },
    backlinksByTarget: const {},
  );
  final readDays = {
    for (final n in index.notes.where((n) => n.kind == 'article'))
      n.path: n.date!,
  };

  setUpAll(() async {
    await loadMaterialFonts();
    // Painted text that names no font gets Roboto too, not test blocks.
    if (renderDir != null) await loadMaterialFonts(family: 'FlutterTest');
  });

  Future<void> save(WidgetTester tester, String name) async {
    if (renderDir == null) return;
    await tester.runAsync(() async {
      final boundary =
          shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$renderDir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
  }

  Future<void> show(
    WidgetTester tester,
    String map,
    Size size,
    Brightness brightness, {
    String? current,
    VaultIndex? box,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final atlas = AtlasState(map: map);
    final graph = boundGraphForLayout(
      buildAtlasMap(
        atlas,
        box ?? index,
        focusPath: current,
        readDays: readDays,
      ),
      currentPath: current,
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: shot,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: anthorumTheme(brightness),
          home: Scaffold(
            body: Column(
              children: [
                AtlasBar(
                  atlas: atlas,
                  onChanged: (_) {},
                  kinds: const {},
                  origins: const {},
                ),
                Expanded(
                  child: map == 'voronoi'
                      ? VoronoiView(
                          index: index,
                          communities: communities,
                          indexRevision: 1,
                          onOpenPath: (_) {},
                        )
                      : GraphView(
                          graph: graph,
                          atlas: atlas,
                          communities: box == null
                              ? communities
                              : computeCommunities(box),
                          currentPath: current,
                          onOpenPath: (_) {},
                          onExportSvg: (_, _) async {},
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await settleUntil(
      tester,
      () =>
          find.byKey(const Key('voronoi-fit')).evaluate().isNotEmpty ||
          find.byKey(const Key('graph-fit')).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    for (var i = 0; map == 'voronoi' && i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pumpAndSettle();
    }
  }

  GraphPainter painterOf(WidgetTester tester) =>
      tester
              .widget<CustomPaint>(
                find.byWidgetPredicate(
                  (w) => w is CustomPaint && w.painter is GraphPainter,
                ),
              )
              .painter!
          as GraphPainter;

  /// A list opens at a size that can be read, one page per line.
  void readableList(WidgetTester tester) {
    final view = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    expect(
      view.transformationController!.value.getMaxScaleOnAxis(),
      greaterThan(0.9),
    );
    final painter = painterOf(tester);
    final lines = [
      for (final n in painter.graph.nodes)
        if (n.kind == GraphNodeKind.note) painter.positions[n.path]!.dy,
    ];
    expect(lines.toSet(), hasLength(lines.length));
  }

  /// Every day drawn has as many pages beside it as it counts.
  void daysHavePages(WidgetTester tester) {
    final painter = painterOf(tester);
    final beside = <String, int>{};
    for (final day in timelineNewestDays(painter.graph.edges).values) {
      beside.update(day, (count) => count + 1, ifAbsent: () => 1);
    }
    for (final n in painter.graph.nodes) {
      if (n.kind != GraphNodeKind.day) continue;
      expect(n.count, beside[n.path] ?? 0, reason: n.title);
      expect(
        painter.positions.containsKey(n.path),
        n.count > 0,
        reason: n.title,
      );
    }
  }

  /// No two zones of the map from afar lie on each other.
  void zonesApart(WidgetTester tester) {
    final painter = painterOf(tester);
    final zones = clusterAggregates(
      painter.graph,
      painter.positions,
      communities,
    );
    expect(zones.length, greaterThan(1));
    for (final (i, a) in zones.indexed) {
      for (final b in zones.skip(i + 1)) {
        expect(
          (a.core - b.core).distance,
          greaterThan(a.radius + b.radius),
          reason: '${a.label} lies on ${b.label}',
        );
      }
    }
  }

  /// Every dot is inside the map and, where no zones are drawn, clear of the
  /// others.
  void wholeDots(WidgetTester tester, String map) {
    final paint = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is GraphPainter,
    );
    final painter = tester.widget<CustomPaint>(paint).painter! as GraphPainter;
    final canvas = tester.renderObject<RenderBox>(paint);
    final area = tester.getRect(find.byType(InteractiveViewer));
    final bar = find.byKey(const Key('graph-open'));
    final bottom = bar.evaluate().isEmpty
        ? area.bottom
        : tester.getRect(bar).top;
    final dots = [
      for (final n in painter.graph.nodes)
        Rect.fromCircle(
          center: canvas.localToGlobal(painter.positions[n.path]!),
          radius: n.kind == GraphNodeKind.note ? 12 : 22,
        ),
    ];
    for (final (i, dot) in dots.indexed) {
      final name = painter.graph.nodes[i].title;
      expect(dot.left, greaterThanOrEqualTo(area.left), reason: name);
      expect(dot.right, lessThanOrEqualTo(area.right), reason: name);
      expect(dot.top, greaterThanOrEqualTo(area.top), reason: name);
      expect(dot.bottom, lessThanOrEqualTo(bottom), reason: name);
      if (map == 'allFiles') continue;
      for (final other in dots.skip(i + 1)) {
        expect(
          (dot.center - other.center).distance,
          greaterThan((dot.width + other.width) / 2 - 1),
          reason: '$name lies on another dot',
        );
      }
    }
  }

  testWidgets('Network of a small box keeps its dots apart', (tester) async {
    await show(
      tester,
      'allFiles',
      const Size(360, 700),
      Brightness.light,
      box: smallBox,
    );
    wholeDots(tester, 'small box');
    await save(tester, 'allFiles_small_box');
  });

  for (final map in atlasMaps.keys) {
    for (final (where, size) in const [
      ('phone', Size(390, 760)),
      ('desktop', Size(1200, 760)),
    ]) {
      for (final brightness in Brightness.values) {
        testWidgets('$map $where ${brightness.name}', (tester) async {
          debugDisableShadows = false;
          await show(
            tester,
            map,
            size,
            brightness,
            current: map == 'local' ? 'notes/garden-0.typ' : null,
          );
          if (layoutOf(map) == GraphLayout.force && map != 'voronoi') {
            wholeDots(tester, map);
          }
          if (map == 'timeline' || map == 'structure') readableList(tester);
          if (map == 'timeline') daysHavePages(tester);
          if (map == 'allFiles') zonesApart(tester);
          await save(tester, '${map}_${where}_${brightness.name}');
          debugDisableShadows = true;
        });
      }
    }
  }
}
