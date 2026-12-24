// frame: whiteboard_ink
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'design/support/frame_digest.dart';
import 'design/support/screen_compare.dart';
import 'support/settle.dart';
import 'support/temp_dir.dart';

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('wb-ink');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  const empty = Board(
    id: 'ink',
    title: 'Sketch',
    layout: 'free',
    cards: [],
  );

  Board saved() => parseBoard(
    File('${dir.path}/${boardPath(empty.id)}').readAsStringSync(),
  );

  Future<void> open(
    WidgetTester tester,
    Board board, {
    Size size = const Size(1100, 700),
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(brightness),
        home: Whiteboard(board: board, storage: storage, index: null),
      ),
    );
    await tester.pump();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }

  Future<void> draw(
    WidgetTester tester,
    Offset from,
    List<Offset> moves, {
    PointerDeviceKind kind = PointerDeviceKind.mouse,
  }) async {
    final gesture = await tester.startGesture(from, kind: kind);
    for (final move in moves) {
      await gesture.moveBy(move);
    }
    await gesture.up();
    await tester.pump();
  }

  Future<void> penOn(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Draw'));
    await tester.pump();
  }

  Board shown(WidgetTester tester) =>
      (tester.state(find.byType(Whiteboard)) as dynamic).board as Board;

  testWidgets('a stroke is there after the board is left and opened', (
    tester,
  ) async {
    await tester.runAsync(() => writeBoard(storage, empty));
    await open(tester, empty);
    await settleUntil(
      tester,
      () =>
          (tester.state(find.byType(Whiteboard)) as dynamic).fileExists == true,
    );
    await penOn(tester);
    await draw(tester, const Offset(200, 200), const [
      Offset(40, 30),
      Offset(40, -30),
    ]);
    await tester.pump(const Duration(seconds: 1));
    await settleUntil(tester, () => saved().strokes.isNotEmpty);
    await close(tester);

    final again = saved();
    expect(again.strokes.single.points.length, 3);
    await open(tester, again);
    expect(shown(tester).strokes, hasLength(1));
    expect(find.byKey(const Key('board-ink')), findsOneWidget);
    await close(tester);
  });

  testWidgets('a stylus draws with the pen off while a finger pans', (
    tester,
  ) async {
    await open(tester, empty);
    await draw(tester, const Offset(200, 200), const [Offset(60, 0)]);
    expect(shown(tester).strokes, isEmpty);

    final pen = await tester.startGesture(
      const Offset(200, 200),
      kind: PointerDeviceKind.stylus,
    );
    await pen.moveBy(const Offset(30, 0));
    final transform = (tester.state(find.byType(Whiteboard)) as dynamic)
        .transform as TransformationController;
    final before = transform.value.clone();
    await draw(tester, const Offset(500, 400), const [
      Offset(40, 0),
      Offset(40, 0),
    ], kind: PointerDeviceKind.touch);
    expect(transform.value, isNot(before));
    await pen.moveBy(const Offset(30, 0));
    await pen.up();
    await tester.pump();
    expect(shown(tester).strokes, hasLength(1));
    await close(tester);
  });

  testWidgets('a long hold makes a straight line; erase and undo', (
    tester,
  ) async {
    await open(tester, empty);
    await penOn(tester);
    final gesture = await tester.startGesture(
      const Offset(200, 200),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(50, 40));
    await gesture.moveBy(const Offset(50, -40));
    await tester.pump(const Duration(milliseconds: 700));
    await gesture.up();
    await tester.pump();
    expect(shown(tester).strokes.single.points, hasLength(2));

    Future<void> pick(String tool) async {
      await tester.tap(find.byKey(const Key('ink-tool')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(tool));
      await tester.pumpAndSettle();
    }

    await pick('Erase part of a stroke');
    await draw(tester, const Offset(250, 180), const [Offset(0, 40)]);
    expect(shown(tester).strokes, hasLength(2));
    await pick('Eraser');
    await draw(tester, const Offset(220, 180), const [Offset(0, 40)]);
    expect(shown(tester).strokes, hasLength(1));
    for (final left in [2, 1, 0]) {
      await tester.tap(find.byTooltip('Undo'));
      await tester.pump();
      expect(shown(tester).strokes, hasLength(left));
    }
    await tester.pump(const Duration(seconds: 1));
    await close(tester);
  });

  for (final brightness in Brightness.values) {
    testWidgets('whiteboard_ink ${brightness.name} frame', (tester) async {
      await open(
        tester,
        empty,
        size: const Size(360, 800),
        brightness: brightness,
      );
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Draw'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('ink-tool')));
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/whiteboard_ink_${brightness.name}.json',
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
