// frame: w64_whiteboard_frame_menu
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum/widgets/whiteboard_frames.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../design/support/frame_digest.dart';
import '../design/support/screen_compare.dart';
import '../support/temp_dir.dart';

const _frame = BoardFrame(
  id: 'f',
  title: 'Ancestors',
  x: 400,
  y: 100,
  w: 400,
  h: 300,
);

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('wb-frames');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  Future<dynamic> open(
    WidgetTester tester, {
    List<BoardCard> cards = const [],
    List<BoardStroke> strokes = const [],
    BoardFrame frame = _frame,
    Size size = const Size(1000, 700),
    Brightness brightness = Brightness.light,
    String title = 'Frames',
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(brightness),
        home: Whiteboard(
          board: Board(
            id: 'f',
            title: title,
            layout: 'free',
            cards: cards,
            strokes: strokes,
            frames: [frame],
            // Not the never viewed view, so the board is not moved to fit.
            viewport: const BoardViewport(x: 1),
          ),
          storage: storage,
          index: null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.state(find.byType(Whiteboard)) as dynamic;
  }

  Future<void> drag(WidgetTester tester, String key, Offset by) async {
    await tester.drag(
      find.byKey(ValueKey(key)),
      by,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String item) async {
    await tester.tap(find.byKey(const ValueKey('frame-f')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(item));
    await tester.pumpAndSettle();
  }

  /// Lets the delayed save run.
  Future<void> finish(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 2));

  const outside = BoardCard(
    id: 'a',
    type: 'text',
    text: 'Alpha',
    x: 40,
    y: 160,
    w: 160,
    h: 80,
  );
  const inside = BoardCard(
    id: 'a',
    type: 'text',
    text: 'Alpha',
    x: 480,
    y: 200,
    w: 160,
    h: 80,
  );

  testWidgets('a card dropped into a frame joins it, dragged out leaves', (
    tester,
  ) async {
    final state = await open(tester, cards: const [outside]);
    Board board() => state.board as Board;

    await drag(tester, 'board-card-a', const Offset(480, 40));
    expect(board().cards.single.frame, 'f');
    state.undo();
    await tester.pump();
    expect(board().cards.single.frame, isNull);
    state.redo();
    await tester.pump();
    expect(board().cards.single.frame, 'f');

    // The frame takes its card along, and the card stays in it.
    final from = board().cards.single;
    await drag(tester, 'frame-f', const Offset(0, 160));
    expect(board().cards.single.y, greaterThan(from.y));
    expect(board().cards.single.frame, 'f');

    await drag(tester, 'board-card-a', const Offset(-480, 0));
    expect(board().cards.single.frame, isNull);
    await finish(tester);
  });

  testWidgets('a frame takes the pen strokes inside it along; deleting it '
      'keeps them', (tester) async {
    final state = await open(
      tester,
      strokes: const [
        BoardStroke(id: 'in', points: [InkPoint(450, 200), InkPoint(600, 300)]),
        BoardStroke(
          id: 'held',
          points: [InkPoint(450, 220), InkPoint(600, 320)],
          locked: true,
        ),
        // Half outside: it is not the frame's.
        BoardStroke(
          id: 'out',
          points: [InkPoint(350, 200), InkPoint(450, 300)],
        ),
      ],
    );
    Board board() => state.board as Board;
    List<num> ys(String id) => [
      for (final p in board().strokes.firstWhere((s) => s.id == id).points) p.y,
    ];

    await drag(tester, 'frame-f', const Offset(0, 160));
    final by = board().frames.single.y - 100;
    expect(by, greaterThan(100));
    expect(ys('in'), [200 + by, 300 + by]);
    expect(ys('held'), [220, 320]);
    expect(ys('out'), [200, 300]);
    state.undo();
    await tester.pump();
    expect(ys('in'), [200, 300]);
    expect(board().frames.single.y, 100);

    await choose(tester, 'Delete frame');
    expect(board().frames, isEmpty);
    expect(board().strokes, hasLength(3));
    await finish(tester);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('deleting a frame keeps its cards, and Undo puts it back', (
    tester,
  ) async {
    final state = await open(tester, cards: const [inside]);
    Board board() => state.board as Board;
    state.change(joinFrames(const Board(id: 'f', title: ''), board()));
    await tester.pump();
    expect(board().cards.single.frame, 'f');

    await choose(tester, 'Delete frame');
    expect(board().frames, isEmpty);
    expect(board().cards.single.frame, isNull);
    expect((board().cards.single.x, board().cards.single.y), (480, 200));
    expect(find.text('Alpha'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(board().frames.single.title, 'Ancestors');
    expect(board().cards.single.frame, 'f');
    await finish(tester);
  });

  testWidgets('a frame is renamed, coloured and resized', (tester) async {
    final state = await open(tester, cards: const [inside]);
    Board board() => state.board as Board;

    await choose(tester, 'Rename frame');
    await tester.enterText(find.byType(TextFormField), 'Family');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(board().frames.single.title, 'Family');

    await choose(tester, 'Frame colour');
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<String>, 'Green'),
    );
    await tester.pumpAndSettle();
    expect(board().frames.single.extra['color'], frameColours['Green']);
    await choose(tester, 'Frame colour');
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<String>, 'No colour'),
    );
    await tester.pumpAndSettle();
    expect(board().frames.single.extra, isNot(contains('color')));

    // Made smaller than where the card lies: the card leaves.
    await drag(tester, 'resize-frame-f', const Offset(-300, -200));
    expect(board().frames.single.w, lessThan(400));
    expect(board().cards.single.frame, isNull);
    await finish(tester);
  });

  for (final brightness in Brightness.values) {
    testWidgets('w64_whiteboard_frame_menu ${brightness.name} frame', (
      tester,
    ) async {
      await open(
        tester,
        size: const Size(360, 800),
        brightness: brightness,
        title: 'Byron family',
        frame: const BoardFrame(
          id: 'f',
          title: 'Ancestors',
          x: 16,
          y: 16,
          w: 320,
          h: 240,
        ),
      );
      await tester.tap(find.byKey(const ValueKey('frame-f')));
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/w64_whiteboard_frame_menu_${brightness.name}.json',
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
