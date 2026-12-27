// frame: whiteboard_shapes
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum/widgets/whiteboard_shapes.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../design/support/frame_digest.dart';
import '../design/support/screen_compare.dart';
import '../support/temp_dir.dart';
import '../support/settle.dart';

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('wb-shapes');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  Future<dynamic> open(WidgetTester tester, Board board) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Whiteboard(
          key: UniqueKey(),
          board: board,
          storage: storage,
          index: null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.state(find.byType(Whiteboard)) as dynamic;
  }

  testWidgets('an ellipse with its text is there after a reload', (
    tester,
  ) async {
    final state = await open(
      tester,
      const Board(id: 's', title: 'Shapes', layout: 'free'),
    );
    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shape'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ellipse'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Harvest');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final id = (state.board as Board).cards.single.id;
    expect(find.byKey(ValueKey('shape-$id')), findsOneWidget);

    // The delayed save, then the file itself.
    await tester.pump(const Duration(seconds: 2));
    Board? saved;
    await settleUntilAsync(tester, () async {
      try {
        saved = await readBoard(storage, 's');
        return saved?.cards.isNotEmpty == true;
      } on FileSystemException {
        return false;
      } on FormatException {
        return false;
      }
    }, pump: const Duration(milliseconds: 50));
    expect(saved, isNotNull);
    await open(tester, saved!);
    expect(cardShape(saved!.cards.single), 'ellipse');
    expect(find.byKey(ValueKey('shape-$id')), findsOneWidget);
    expect(find.text('Harvest'), findsOneWidget);
  });

  test('outline changes shapes only, and arrows end on the outline', () {
    const board = Board(
      id: 's',
      title: '',
      layout: 'free',
      cards: [
        BoardCard(id: 'a', type: 'text', extra: {'shape': 'ellipse'}),
        BoardCard(id: 'b', type: 'text'),
      ],
    );
    // A colour brings back an outline that was taken away.
    final bare = outlineShapes(board, {'a', 'b'}, 'strokeWidth', 0);
    expect(bare.cards.first.extra['strokeWidth'], 0);
    final red = outlineShapes(bare, {'a', 'b'}, 'stroke', '#cc0000');
    expect(red.cards.first.extra['stroke'], '#cc0000');
    expect(red.cards.first.extra.containsKey('strokeWidth'), isFalse);

    final next = outlineShapes(board, {'a', 'b'}, 'strokeWidth', 4);
    expect(next.cards.first.extra['strokeWidth'], 4);
    expect(next.cards.last.extra, isEmpty);

    const from = (x: 0.0, y: 0.0, w: 100.0, h: 100.0);
    const to = (x: 300.0, y: 300.0, w: 100.0, h: 100.0);
    const edge = BoardEdge(id: 'e', from: 'a', to: 'b');
    final round = edgeRoute(edge, from, to, fromShape: 'ellipse')!;
    expect(round.first.$1, closeTo(50 + 50 / 1.41421356, 0.01));
    final pointed = edgeRoute(edge, from, to, toShape: 'triangle')!;
    // The left side of the triangle, on the way from the top left.
    expect(pointed.last.$1, closeTo(350 - 50 / 3, 0.01));
    expect(pointed.last.$2, closeTo(350 - 50 / 3, 0.01));
  });

  for (final brightness in Brightness.values) {
    testWidgets('whiteboard_shapes ${brightness.name} frame', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late BuildContext page;
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Builder(
            builder: (context) {
              page = context;
              return const Scaffold();
            },
          ),
        ),
      );
      unawaited(
        showAppSheet<String>(page, builder: (_) => const BoardShapeSheet()),
      );
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/whiteboard_shapes_${brightness.name}.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final result = compareScreen(
        tester,
        frameDigest(spec),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }
}
