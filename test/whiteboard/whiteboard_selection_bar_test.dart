// frame: w64_whiteboard_selection
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../design/support/frame_digest.dart';
import '../design/support/screen_compare.dart';
import '../support/temp_dir.dart';

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('wb-bar');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  const three = Board(
    id: 'three',
    title: 'Kitchen plan',
    layout: 'free',
    cards: [
      BoardCard(id: 'a', type: 'text', text: 'Tiles', x: 40, y: 96, w: 104),
      BoardCard(id: 'b', type: 'text', text: 'Paint', x: 96, y: 240, w: 104),
      BoardCard(id: 'c', type: 'text', text: 'Lamps', x: 152, y: 384, w: 104),
    ],
  );
  Finder card(String id) => find.byKey(ValueKey('board-card-$id'));
  Finder key(String id) => find.byKey(ValueKey('selection-$id'));

  Future<dynamic> pump(
    WidgetTester tester, {
    Board board = three,
    Size size = const Size(900, 700),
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
    await tester.pumpAndSettle();
    return tester.state(find.byType(Whiteboard)) as dynamic;
  }

  Future<void> choose(WidgetTester tester, String menu, String entry) async {
    await tester.tap(key(menu));
    await tester.pumpAndSettle();
    await tester.tap(key(entry));
    await tester.pumpAndSettle();
  }

  Future<void> drag(
    WidgetTester tester,
    Offset from,
    Offset by, {
    PointerDeviceKind kind = PointerDeviceKind.mouse,
  }) async {
    final gesture = await tester.startGesture(from, kind: kind);
    for (var i = 0; i < 4; i++) {
      await gesture.moveBy(by / 4);
    }
    await gesture.up();
    await tester.pumpAndSettle();
  }

  List<num> xs(dynamic state) => [
    for (final c in (state.board as Board).cards) c.x,
  ];

  testWidgets('aligns three cards left, groups them, one drag moves all', (
    tester,
  ) async {
    final state = await pump(tester);
    await tester.tap(card('a'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(card('b'));
    await tester.tap(card('c'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    await choose(tester, 'align', 'align-left');
    expect(xs(state), [40, 40, 40]);
    await choose(tester, 'group', 'group-make');
    final groups = {for (final c in (state.board as Board).cards) c.group};
    expect(groups.single, isNotNull);

    state.selection.clear();
    await drag(tester, tester.getCenter(card('c')), const Offset(160, 0));
    final moved = xs(state);
    expect(moved.toSet().single, greaterThan(40));
    expect(state.selection.cards, {'a', 'b', 'c'});
    await tester.pump(const Duration(milliseconds: 600));
  });

  // The every-button walk comes to these only by luck, so each is pressed here.
  testWidgets('every entry of Align, Distribute, Same size, Tidy and Group '
      'does what it says', (tester) async {
    const board = Board(
      id: 'three',
      title: 'Kitchen plan',
      layout: 'free',
      cards: [
        BoardCard(id: 'a', type: 'text', text: 'A', x: 40, y: 96, w: 104),
        BoardCard(
          id: 'b',
          type: 'text',
          text: 'B',
          x: 330,
          y: 150,
          w: 160,
          h: 160,
        ),
        BoardCard(id: 'c', type: 'text', text: 'C', x: 520, y: 420, w: 208),
      ],
    );
    final state = await pump(tester, board: board);
    await tester.tap(card('a'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(card('b'));
    await tester.tap(card('c'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();

    void same(String what, double Function(Rect) of) {
      final all = [
        for (final id in ['a', 'b', 'c']) of(tester.getRect(card(id))),
      ];
      expect(all[1], moreOrLessEquals(all[0], epsilon: 1), reason: what);
      expect(all[2], moreOrLessEquals(all[0], epsilon: 1), reason: what);
    }

    void evenGaps(
      String what,
      double Function(Rect) start,
      double Function(Rect) end,
    ) {
      final all = [
        for (final id in ['a', 'b', 'c']) tester.getRect(card(id)),
      ]..sort((a, b) => start(a).compareTo(start(b)));
      expect(
        start(all[1]) - end(all[0]),
        moreOrLessEquals(start(all[2]) - end(all[1]), epsilon: 1),
        reason: what,
      );
    }

    final entries = <(String, String, void Function(String))>[
      ('align', 'align-left', (w) => same(w, (r) => r.left)),
      ('align', 'align-centre', (w) => same(w, (r) => r.center.dx)),
      ('align', 'align-right', (w) => same(w, (r) => r.right)),
      ('align', 'align-top', (w) => same(w, (r) => r.top)),
      ('align', 'align-middle', (w) => same(w, (r) => r.center.dy)),
      ('align', 'align-bottom', (w) => same(w, (r) => r.bottom)),
      (
        'distribute',
        'distribute-across',
        (w) => evenGaps(w, (r) => r.left, (r) => r.right),
      ),
      (
        'distribute',
        'distribute-down',
        (w) => evenGaps(w, (r) => r.top, (r) => r.bottom),
      ),
      ('size', 'same-width', (w) => same(w, (r) => r.width)),
      ('size', 'same-height', (w) => same(w, (r) => r.height)),
      (
        'size',
        'same-size',
        (w) {
          same(w, (r) => r.width);
          same(w, (r) => r.height);
        },
      ),
    ];
    Object places() => [
      for (final c in (state.board as Board).cards) (c.x, c.y, c.w, c.h),
    ];
    final first = places();
    for (final (menu, entry, check) in entries) {
      await choose(tester, menu, entry);
      expect(places(), isNot(first), reason: entry);
      check(entry);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(places(), first, reason: 'Undo of $entry');
      expect(state.selection.cards, {'a', 'b', 'c'}, reason: entry);
    }

    await choose(tester, 'tidy-menu', 'tidy');
    final tidied = [
      for (final id in ['a', 'b', 'c']) tester.getRect(card(id)),
    ];
    expect(places(), isNot(first));
    for (final (i, one) in tidied.indexed) {
      for (final other in tidied.skip(i + 1)) {
        expect(one.overlaps(other), isFalse, reason: 'tidy');
      }
    }

    Set<String?> groups() => {
      for (final c in (state.board as Board).cards) c.group,
    };
    await choose(tester, 'group', 'group-make');
    expect(groups().single, isNotNull);
    await choose(tester, 'group', 'ungroup');
    expect(groups(), {null});
    await tester.pump(const Duration(milliseconds: 600));
  });

  testWidgets('selected: a primary outline; locked: a lock; a group: one box', (
    tester,
  ) async {
    final state = await pump(
      tester,
      board: three.setLocked({'c'}, true).groupItems({'a', 'b'}),
    );
    final primary = anthorumColorScheme(Brightness.light).primary;
    BorderSide? side(String id) {
      final shape = tester
          .widget<Card>(
            find.descendant(of: card(id), matching: find.byType(Card)),
          )
          .shape;
      return shape is OutlinedBorder ? shape.side : null;
    }

    expect(side('a')?.color, isNot(primary));
    expect(find.byKey(const ValueKey('lock-c')), findsOneWidget);
    expect(find.byKey(const ValueKey('lock-a')), findsNothing);
    expect(find.byKey(const ValueKey('resize-c')), findsNothing);

    // One of a group selects both, with one box around them.
    await tester.tap(card('a'));
    await tester.pump();
    expect(side('a'), BorderSide(color: primary, width: 2));
    expect(side('b'), BorderSide(color: primary, width: 2));
    final group = (state.board as Board).cards.first.group;
    final box = tester.getRect(find.byKey(ValueKey('board-group-$group')));
    expect(box.contains(tester.getRect(card('a')).topLeft), isTrue);
    expect(box.contains(tester.getRect(card('b')).bottomRight), isTrue);

    // A menu of the bar opens under its button.
    state.selection.bar = true;
    await tester.pump();
    final button = tester.getRect(key('align'));
    await tester.tap(key('align'));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(key('align-left')).top,
      greaterThanOrEqualTo(button.bottom),
    );
  });

  testWidgets('a mouse drag moves the board, Shift drag draws a box', (
    tester,
  ) async {
    final state = await pump(tester);
    final before = tester.getTopLeft(card('a'));
    await drag(tester, const Offset(600, 500), const Offset(80, 40));
    expect(tester.getTopLeft(card('a')).dx, greaterThan(before.dx));
    expect(state.selection.cards, isEmpty);
    expect(xs(state), [40, 96, 152]);

    final panned = tester.getTopLeft(card('a'));
    final from = panned - const Offset(16, 16);
    final to = tester.getCenter(card('b'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await drag(tester, from, to - from);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(state.selection.cards, {'a', 'b'});
    expect(tester.getTopLeft(card('a')), panned);
  });

  testWidgets('phone: one row, and a finger draws a box under Select more', (
    tester,
  ) async {
    final state = await pump(tester, size: const Size(360, 800));
    final before = tester.getTopLeft(card('a'));
    await drag(
      tester,
      const Offset(300, 700),
      const Offset(-32, 0),
      kind: PointerDeviceKind.touch,
    );
    expect(tester.getTopLeft(card('a')).dx, lessThan(before.dx));
    expect(state.selection.cards, isEmpty);

    await tester.longPress(card('a'));
    await tester.pump();
    await tester.tap(find.text('Select more'));
    await tester.pump();
    final from = tester.getBottomRight(card('c')) + const Offset(24, 24);
    await drag(
      tester,
      from,
      tester.getCenter(card('b')) - from,
      kind: PointerDeviceKind.touch,
    );
    expect(state.selection.cards, {'a', 'b', 'c'});
    expect(state.selection.more, isTrue);
    expect({
      for (final id in ['more', 'arrange', 'layers', 'colour', 'edit'])
        tester.getCenter(key(id)).dy,
    }, hasLength(1));
    await choose(tester, 'colour', 'colour-blue');
    expect(
      {for (final c in (state.board as Board).cards) c.color},
      {'#1e88e5'},
    );
    await tester.pump(const Duration(milliseconds: 600));
  });

  Offset onScreen(WidgetTester tester, dynamic state, Offset boardPoint) =>
      tester.getTopLeft(find.byType(InteractiveViewer)) +
      MatrixUtils.transformPoint(
        (state.transform as TransformationController).value,
        boardPoint + const Offset(50000, 50000),
      );

  const line = BoardStroke(
    id: 's',
    points: [InkPoint(400, 96, 0.5), InkPoint(480, 176, 0.5)],
  );

  testWidgets('a locked card and stroke stay when deleted, coloured or '
      'grouped, and one snack says so', (tester) async {
    final state = await pump(
      tester,
      board: three.copyWith(strokes: const [line]).setLocked({'c', 's'}, true),
    );
    Board board() => state.board as Board;
    state.selectAll();
    await tester.pump();
    await choose(tester, 'colour', 'colour-red');
    expect(board().cards.map((c) => c.color), ['#e53935', '#e53935', null]);
    expect(board().strokes.single.color, isNull);
    await choose(tester, 'group', 'group-make');
    expect(board().cards.last.group, isNull);
    expect(board().strokes.single.group, isNull);
    expect(board().cards.first.group, isNotNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(board().cards.map((c) => c.id), ['c']);
    expect(board().strokes.single.id, 's');
    expect(find.text('Removed 2 cards, 2 locked items stay'), findsOneWidget);
    // What stayed is still selected: Unlock is one step away.
    expect(state.selection.every, {'c', 's'});

    final before = board();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(encodeBoard(board()), encodeBoard(before));

    await choose(tester, 'lock', 'lock-off');
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(board().cards, isEmpty);
    expect(board().strokes, isEmpty);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a Shift drag box and a tap select a pen stroke, which then '
      'moves, takes a colour and goes', (tester) async {
    final state = await pump(
      tester,
      board: three.copyWith(strokes: const [line]),
    );
    Board board() => state.board as Board;
    // The box only touches the stroke's bounds.
    final from = onScreen(tester, state, const Offset(520, 60));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await drag(tester, from, const Offset(-60, 60));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(state.selection.strokes, {'s'});
    expect(state.selection.cards, isEmpty);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(state.selection.isEmpty, isTrue);

    // A tap beside the line does nothing; one on it selects it.
    await tester.tapAt(onScreen(tester, state, const Offset(470, 110)));
    await tester.pump();
    expect(state.selection.isEmpty, isTrue);
    await tester.tapAt(onScreen(tester, state, const Offset(442, 136)));
    await tester.pump();
    expect(state.selection.strokes, {'s'});
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(card('a'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(state.selection.every, {'a', 's'});
    await tester.tapAt(onScreen(tester, state, const Offset(442, 136)));
    await tester.pump();
    expect(state.selection.every, {'s'});

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(board().strokes.single.points.first.x, 408);
    // A drag that starts on the selected stroke moves it.
    await drag(
      tester,
      onScreen(tester, state, const Offset(448, 136)),
      const Offset(80, 0),
    );
    expect(board().strokes.single.points.first.x, 488);
    expect(xs(state), [40, 96, 152]);
    state.undo();
    await tester.pump();
    expect(board().strokes.single.points.first.x, 408);

    await choose(tester, 'colour', 'colour-blue');
    expect(board().strokes.single.color, '#1e88e5');
    await tester.tap(find.byTooltip('Duplicate selection'));
    await tester.pump();
    expect(board().strokes, hasLength(2));
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(board().strokes.single.id, 's');
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('Select all takes frames and strokes; delete and undo', (
    tester,
  ) async {
    final state = await pump(
      tester,
      board: Board.fromJson({
        ...three
            .copyWith(
              strokes: const [
                BoardStroke(
                  id: 's',
                  points: [InkPoint(400, 96, 0.5), InkPoint(440, 136, 0.5)],
                ),
              ],
            )
            .toJson(),
        'frames': [
          const BoardFrame(
            id: 'f',
            title: 'Room',
            x: 0,
            y: 40,
            w: 320,
            h: 480,
          ).toJson(),
        ],
      }),
    );
    state.selectAll();
    await tester.pump();
    expect(state.selection.strokes, {'s'});
    expect(state.selection.frames, {'f'});

    await tester.tap(find.byTooltip('Duplicate selection'));
    await tester.pump();
    var board = state.board as Board;
    expect(board.cards, hasLength(6));
    expect(board.strokes, hasLength(2));
    expect(board.frames, hasLength(2));

    state.selectAll();
    await tester.pump();
    await tester.tap(find.byTooltip('Delete selection'));
    await tester.pump();
    board = state.board as Board;
    expect(board.cards, isEmpty);
    expect(board.strokes, isEmpty);
    expect(board.frames, isEmpty);
    state.undo();
    await tester.pump();
    board = state.board as Board;
    expect(board.cards, hasLength(6));
    expect(board.strokes, hasLength(2));
    expect(board.frames, hasLength(2));
    await tester.pump(const Duration(seconds: 10));
  });

  for (final brightness in Brightness.values) {
    testWidgets('w64_whiteboard_selection ${brightness.name} frame', (
      tester,
    ) async {
      final state = await pump(
        tester,
        size: const Size(360, 800),
        brightness: brightness,
      );
      state.selectAll();
      state.change(
        (state.board as Board).alignCards({'a', 'b', 'c'}, BoardAlign.left),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Undo'), findsOneWidget);
      expect(find.byTooltip('Redo'), findsOneWidget);
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/w64_whiteboard_selection_${brightness.name}.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final screens =
          jsonDecode(File('design/screens.json').readAsStringSync()) as Map;
      final drift =
          ((screens['frames'] as Map)['w64_whiteboard_selection']
                  as Map)['knownDrift']
              as List;
      final result = compareScreen(
        tester,
        frameDigest(spec),
        brightness: brightness,
        knownDrift: drift.cast<String>().toSet(),
      );
      expect(result.ok, isTrue, reason: result.toString());
      await tester.pump(const Duration(milliseconds: 600));
    });
  }

  testWidgets('Lock and Unlock show only when they change something', (
    tester,
  ) async {
    final state = await pump(tester, board: three.setLocked({'c'}, true));
    final lock = find.byKey(const ValueKey('selection-lock-on'));
    final unlock = find.byKey(const ValueKey('selection-lock-off'));
    Future<(int, int)> offered() async {
      await tester.tap(key('lock'));
      await tester.pumpAndSettle();
      return (lock.evaluate().length, unlock.evaluate().length);
    }

    state.selectAll();
    await tester.pumpAndSettle();
    expect(await offered(), (1, 1));
    await tester.tap(lock);
    await tester.pumpAndSettle();
    expect(await offered(), (0, 1));
    await tester.tap(unlock);
    await tester.pumpAndSettle();
    expect(await offered(), (1, 0));
  });
}
