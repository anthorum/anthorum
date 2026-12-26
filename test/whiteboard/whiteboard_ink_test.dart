// frame: whiteboard_ink
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum/widgets/whiteboard_ink.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../design/support/frame_digest.dart';
import '../design/support/screen_compare.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('wb-ink');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  const empty = Board(id: 'ink', title: 'Sketch', layout: 'free', cards: []);

  Board saved() =>
      parseBoard(File('${dir.path}/${boardPath(empty.id)}').readAsStringSync());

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
    final transform =
        (tester.state(find.byType(Whiteboard)) as dynamic).transform
            as TransformationController;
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
    // Nearly straight: the hold makes it one line.
    await gesture.moveBy(const Offset(50, 3));
    await gesture.moveBy(const Offset(50, -3));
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

  testWidgets('a rest in the middle of a curve keeps the curve', (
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
    await gesture.moveBy(const Offset(40, 40));
    await gesture.up();
    await tester.pump();
    expect(shown(tester).strokes.single.points, hasLength(4));
    await tester.pump(const Duration(seconds: 1));
    await close(tester);
  });

  testWidgets('a board whose saved zoom is 0 opens', (tester) async {
    await open(
      tester,
      Board.fromJson({
        ...empty.toJson(),
        'viewport': {'x': 0, 'y': 0, 'zoom': 0},
      }),
    );
    expect(tester.takeException(), isNull);
    final state = tester.state(find.byType(Whiteboard)) as dynamic;
    final transform = state.transform as TransformationController;
    expect(transform.value.getMaxScaleOnAxis(), greaterThanOrEqualTo(0.1));
    await close(tester);
  });

  testWidgets('pen on, no stylus: a palm on a long line keeps the line', (
    tester,
  ) async {
    await open(tester, empty);
    await penOn(tester);
    final first = await tester.startGesture(
      const Offset(80, 300),
      kind: PointerDeviceKind.touch,
    );
    for (var i = 0; i < 30; i++) {
      await first.moveBy(const Offset(6, 0));
    }
    final palm = await tester.startGesture(
      const Offset(300, 420),
      kind: PointerDeviceKind.touch,
    );
    await tester.pump();
    await palm.up();
    await first.up();
    await tester.pump();
    final strokes = shown(tester).strokes;
    expect(strokes, hasLength(1));
    expect(strokes.single.points.last.x - strokes.single.points.first.x, 180);
    await tester.pump(const Duration(seconds: 1));
    await close(tester);
  });

  testWidgets('pen on, no stylus: a second finger drops the line and the two '
      'zoom the board', (tester) async {
    await open(tester, empty);
    await penOn(tester);
    final state = tester.state(find.byType(Whiteboard)) as dynamic;
    final transform = state.transform as TransformationController;
    final before = transform.value.getMaxScaleOnAxis();
    final moved = transform.value.clone();

    final first = await tester.startGesture(
      const Offset(120, 300),
      kind: PointerDeviceKind.touch,
    );
    await first.moveBy(const Offset(20, 0));
    final second = await tester.startGesture(
      const Offset(240, 300),
      kind: PointerDeviceKind.touch,
    );
    await second.moveBy(const Offset(60, 0));
    await first.moveBy(const Offset(-60, 0));
    await tester.pump();
    expect(transform.value.getMaxScaleOnAxis(), greaterThan(before * 1.5));
    // The first finger alone goes on moving the board, and draws nothing.
    await second.up();
    final zoomed = transform.value.clone();
    await first.moveBy(const Offset(0, 40));
    await first.up();
    await tester.pump();
    expect(transform.value, isNot(zoomed));
    expect(transform.value, isNot(moved));
    expect(shown(tester).strokes, isEmpty);
    expect(state.canUndo, isFalse);

    // One finger draws as before.
    await draw(tester, const Offset(120, 300), const [
      Offset(40, 0),
    ], kind: PointerDeviceKind.touch);
    expect(shown(tester).strokes, hasLength(1));
    await tester.pump(const Duration(seconds: 1));
    await close(tester);
  });

  testWidgets('text under a highlight stays readable in the dark', (
    tester,
  ) async {
    final theme = anthorumTheme(Brightness.dark);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: BoardInkSurface(
            pen: BoardPen({}),
            board: empty.copyWith(
              strokes: const [
                BoardStroke(
                  id: 'h',
                  tool: 'highlighter',
                  width: 24,
                  points: [InkPoint(10, 40), InkPoint(190, 40)],
                ),
              ],
            ),
            transform: TransformationController(),
            origin: 0,
            onChange: (_) {},
            onClose: () {},
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    final painter = tester
        .widget<CustomPaint>(find.byKey(const Key('board-ink')))
        .painter!;
    // A letter (the theme's text colour) on a card, both under the stroke.
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..drawColor(theme.colorScheme.surfaceContainerLow, BlendMode.src)
      ..drawRect(
        const Rect.fromLTWH(80, 30, 20, 20),
        Paint()..color = theme.colorScheme.onSurface,
      );
    painter.paint(canvas, const Size(200, 80));
    late double contrast;
    await tester.runAsync(() async {
      final image = await recorder.endRecording().toImage(200, 80);
      final data = (await image.toByteData())!;
      double light(int x) {
        final i = (40 * 200 + x) * 4;
        return Color.fromARGB(
          255,
          data.getUint8(i),
          data.getUint8(i + 1),
          data.getUint8(i + 2),
        ).computeLuminance();
      }

      contrast = (light(90) + 0.05) / (light(140) + 0.05);
      image.dispose();
    });
    expect(contrast, greaterThan(4.5));
  });

  testWidgets('the eraser leaves a locked stroke', (tester) async {
    await open(
      tester,
      empty.copyWith(
        strokes: const [
          BoardStroke(
            id: 'kept',
            points: [InkPoint(100, 100), InkPoint(300, 100)],
            locked: true,
          ),
          BoardStroke(
            id: 'free',
            points: [InkPoint(100, 140), InkPoint(300, 140)],
          ),
        ],
      ),
    );
    await penOn(tester);
    final state = tester.state(find.byType(Whiteboard)) as dynamic;
    final at =
        tester.getTopLeft(find.byType(InteractiveViewer)) +
        MatrixUtils.transformPoint(
          (state.transform as TransformationController).value,
          const Offset(50200, 50080),
        );
    for (final tool in ['ink-eraser', null]) {
      if (tool != null) {
        await tester.tap(find.byKey(Key(tool)));
        await tester.pump();
      } else {
        await tester.tap(find.byKey(const Key('ink-tool')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Erase part of a stroke'));
        await tester.pumpAndSettle();
      }
      await draw(tester, at, const [Offset(0, 40), Offset(0, 40)]);
      expect(shown(tester).strokes.map((s) => s.id), ['kept']);
      expect(shown(tester).strokes.single.points, hasLength(2));
    }
    await tester.pump(const Duration(seconds: 1));
    await close(tester);
  });

  testWidgets('the bar: the eraser in one tap, every button with a tooltip', (
    tester,
  ) async {
    await open(tester, empty, size: const Size(360, 800));
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Draw'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final bar = tester.widget<BoardInkBar>(find.byType(BoardInkBar));
    expect(find.byTooltip('Tool: Pen'), findsOneWidget);
    expect(find.byTooltip('Colour: Ink'), findsOneWidget);
    expect(find.byTooltip('Width: Thin'), findsOneWidget);
    expect(find.byTooltip('Saved pens'), findsOneWidget);
    expect(find.byTooltip('Stop drawing'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ink-eraser')));
    await tester.pump();
    expect(bar.pen.brush.tool, 'eraser');
    expect(find.byTooltip('Tool: Eraser'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ink-eraser')));
    await tester.pump();
    expect(bar.pen.brush.tool, 'pen');

    // A highlighter with no colour of its own shows its yellow, not the ink.
    bar.pen.brush = bar.pen.pens[1];
    bar.onChanged();
    await tester.pump();
    final dot = tester.widget<DecoratedBox>(
      find.byKey(const Key('ink-colour-dot')),
    );
    expect(
      (dot.decoration as BoxDecoration).color,
      isNot(anthorumColorScheme(Brightness.light).onSurface),
    );
    // One row inside a phone's width.
    expect(tester.getSize(find.byType(BoardInkBar)).width, lessThan(360));
    expect(tester.getSize(find.byType(BoardInkBar)).height, lessThan(80));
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
