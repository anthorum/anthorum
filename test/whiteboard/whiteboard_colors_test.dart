// frame: whiteboard_colors
// frame: whiteboard_palette
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum/widgets/whiteboard_colors.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../design/support/frame_digest.dart';
import '../design/support/screen_compare.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';

/// A real PNG, [height] pixels high, of vertical stripes: each is a colour
/// (0xRRGGBB) and its width in pixels.
Uint8List png(int height, List<(int, int)> stripes) {
  final table = List<int>.generate(256, (n) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = c.isOdd ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
    return c;
  });
  List<int> four(int v) => [
    v >> 24 & 255,
    v >> 16 & 255,
    v >> 8 & 255,
    v & 255,
  ];
  List<int> chunk(String type, List<int> data) {
    final body = [...ascii.encode(type), ...data];
    var crc = 0xFFFFFFFF;
    for (final b in body) {
      crc = table[(crc ^ b) & 0xFF] ^ (crc >> 8);
    }
    return [...four(data.length), ...body, ...four(crc ^ 0xFFFFFFFF)];
  }

  final row = [
    0,
    for (final (colour, width) in stripes)
      for (var x = 0; x < width; x++) ...[
        colour >> 16 & 255,
        colour >> 8 & 255,
        colour & 255,
      ],
  ];
  final width = stripes.fold(0, (sum, stripe) => sum + stripe.$2);
  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
    ...chunk('IHDR', [...four(width), ...four(height), 8, 2, 0, 0, 0]),
    ...chunk('IDAT', zlib.encode([for (var y = 0; y < height; y++) ...row])),
    ...chunk('IEND', const []),
  ]);
}

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('wb-colors');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  const ref = 'assets/boards/mood/harbour.png';
  const picture = BoardCard(
    id: '1700000000000001',
    type: 'asset',
    ref: ref,
    x: 0,
    y: 0,
    w: 240,
    h: 120,
    extra: {'name': 'harbour.png'},
  );
  const mood = Board(
    id: 'mood',
    title: 'Mood board',
    layout: 'free',
    cards: [picture],
  );
  // Five stripes, the widest first: the order a palette of five comes in.
  const five = [
    (0x1e88e5, 50),
    (0xfdd835, 40),
    (0xe53935, 30),
    (0x43a047, 20),
    (0x8e24aa, 10),
  ];
  const fiveHex = ['#1e88e5', '#fdd835', '#e53935', '#43a047', '#8e24aa'];

  Future<void> store(WidgetTester tester, Uint8List bytes) =>
      tester.runAsync(() async {
        final file = File('${dir.path}/$ref');
        await file.create(recursive: true);
        await file.writeAsBytes(bytes);
      });

  Board saved() =>
      parseBoard(File('${dir.path}/${boardPath(mood.id)}').readAsStringSync());

  // A picture still loading spins for ever: these tests never pumpAndSettle.
  Future<void> step(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<dynamic> open(
    WidgetTester tester,
    Board board, {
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
    await tester.pump();
    return tester.state(find.byType(Whiteboard)) as dynamic;
  }

  /// Ends a test: lets the save timer run, then takes the board down.
  Future<void> close(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }

  /// Reading a picture is real file work: gives it real time.
  Future<void> loaded(WidgetTester tester) async {
    for (var i = 0; i < 50; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      // Read, and (for a picture on the board) decoded too.
      if (find.byType(LoadingIndicator).evaluate().isEmpty &&
          tester
              .widgetList<RawImage>(find.byType(RawImage))
              .every((picture) => picture.image != null)) {
        return;
      }
    }
    fail('the pictures did not load');
  }

  /// Turns the droplet on from More, as a narrow window has it.
  Future<void> dropletOn(WidgetTester tester) async {
    await tester.tap(find.byTooltip('More'));
    await step(tester);
    await tester.tap(find.text('Pick colour'));
    await step(tester);
  }

  /// A tap on the board, and the real time reading its pixels takes.
  Future<void> pick(WidgetTester tester, dynamic state, Offset at) async {
    await tester.tapAt(at);
    await tester.runAsync(() => state.colors.reading as Future<void>);
    await tester.pump();
  }

  Future<void> swatch(WidgetTester tester, String hex, String entry) async {
    await tester.tap(find.byKey(ValueKey('palette-$hex')));
    await step(tester);
    await tester.tap(find.byKey(Key('palette-$entry')));
    await step(tester);
  }

  Map<String, Object?> spec(String frame, Brightness brightness) =>
      (jsonDecode(
                File(
                  'design/figcraft/specs/${frame}_${brightness.name}.json',
                ).readAsStringSync(),
              )
              as Map)
          .cast<String, Object?>();

  testWidgets('with the droplet on, a second finger drops the pick and the '
      'two zoom the board', (tester) async {
    final state = await open(tester, mood);
    await dropletOn(tester);
    final transform = state.transform as TransformationController;
    final before = transform.value.getMaxScaleOnAxis();

    final first = await tester.startGesture(const Offset(120, 300));
    final second = await tester.startGesture(const Offset(240, 300));
    await second.moveBy(const Offset(60, 0));
    await first.moveBy(const Offset(-60, 0));
    await second.up();
    await first.up();
    await tester.runAsync(() => state.colors.reading as Future<void>);
    await tester.pump();
    expect(transform.value.getMaxScaleOnAxis(), greaterThan(before * 1.5));
    expect((state.board as Board).palette, isEmpty);
    // One finger picks as before.
    await pick(tester, state, const Offset(120, 300));
    expect((state.board as Board).palette, hasLength(1));
    await close(tester);
  });

  testWidgets('the droplet picks a picture\'s colour into the palette; it is '
      'there after a reload, and Undo takes it out', (tester) async {
    await store(tester, png(20, [(0x1e88e5, 40)]));
    await tester.runAsync(() => writeBoard(storage, mood));
    final state = await open(tester, mood);
    Board board() => state.board as Board;
    await settleUntil(tester, () => state.fileExists == true);
    await loaded(tester);
    await dropletOn(tester);
    expect(find.text('Tap the whiteboard to pick a colour'), findsOneWidget);

    // The pixels are read from what is drawn: nothing is replaced here.
    await pick(tester, state, tester.getCenter(find.byType(Image)));
    expect(board().palette, ['#1e88e5']);
    expect(find.text('#1e88e5'), findsOneWidget);
    expect(find.byKey(const ValueKey('palette-#1e88e5')), findsOneWidget);
    // A tap picks; it does not select the card under it.
    expect(state.selection.isEmpty, isTrue);
    // The empty board gives the colour of the page.
    await pick(tester, state, const Offset(40, 600));
    final page = anthorumTheme(Brightness.light).scaffoldBackgroundColor;
    final pageHex =
        '#${(page.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    expect(board().palette, [pageHex, '#1e88e5']);

    await tester.pump(const Duration(seconds: 1));
    await settleUntil(tester, () => saved().palette.length == 2);
    expect(saved().palette, [pageHex, '#1e88e5']);

    // Undo, one pick at a time; the file follows.
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expect(board().palette, ['#1e88e5']);
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expect(board().palette, isEmpty);
    expect(board().toJson().containsKey('palette'), isFalse);
    await tester.tap(find.byTooltip('Redo'));
    await tester.pump();
    expect(board().palette, ['#1e88e5']);
    await tester.pump(const Duration(seconds: 1));
    await settleUntil(tester, () => saved().palette.length == 1);
    await close(tester);

    // Left and opened again: the colour is in the file and in the bar.
    final again = saved();
    expect(again.palette, ['#1e88e5']);
    final reopened = await open(tester, again);
    await dropletOn(tester);
    expect(find.byKey(const ValueKey('palette-#1e88e5')), findsOneWidget);
    // Escape leaves the tool.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(reopened.colors.on, isFalse);
    expect(find.byKey(const Key('palette-close')), findsNothing);
    await close(tester);
  });

  testWidgets('a swatch has one menu: copy, the selection, the pen, remove', (
    tester,
  ) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final start = const Board(
      id: 'mood',
      title: 'Mood board',
      layout: 'free',
      cards: [
        BoardCard(id: 'note', type: 'text', text: 'Quay at dusk', x: 0, y: 0),
      ],
    ).addPaletteColors(['#1e88e5', '#fdd835']);
    final state = await open(tester, start);
    Board board() => state.board as Board;
    await dropletOn(tester);

    // Nothing selected: the menu does not offer the selection.
    await tester.tap(find.byKey(const ValueKey('palette-#fdd835')));
    await step(tester);
    expect(find.byKey(const Key('palette-selection')), findsNothing);
    await tester.tap(find.byKey(const Key('palette-copy')));
    await step(tester);
    expect(copied, ['#fdd835']);

    state.selectAll();
    await tester.pump();
    await swatch(tester, '#fdd835', 'selection');
    expect(board().cards.single.color, '#fdd835');
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expect(board().cards.single.color, isNull);

    await swatch(tester, '#1e88e5', 'remove');
    expect(board().palette, ['#fdd835']);
    // The snackbar before it goes first; then this one comes in.
    await step(tester);
    await step(tester);
    expect(find.text('Removed #1e88e5'), findsOneWidget);
    // A colour picked meanwhile stays.
    state.change(board().addPaletteColor('#8e24aa'));
    await tester.tap(find.text('Undo'));
    await step(tester);
    expect(board().palette, ['#1e88e5', '#8e24aa', '#fdd835']);

    // The pen takes the colour and is on; the droplet is off.
    await swatch(tester, '#1e88e5', 'pen');
    expect(state.pen.on, isTrue);
    expect(state.pen.brush.color, '#1e88e5');
    expect(state.colors.on, isFalse);
    expect(find.byKey(const Key('palette-close')), findsNothing);
    expect(find.byKey(const Key('ink-close')), findsOneWidget);
    await close(tester);
  });

  testWidgets('Picture > Palette with 5 puts five colour cards on the board, '
      'or adds the colours to the palette', (tester) async {
    await store(tester, png(20, five));
    final state = await open(tester, mood);
    Board board() => state.board as Board;
    await loaded(tester);
    Future<void> palette() async {
      // The picture alone, with its bar (as after a long press).
      state.selection.all([picture.id]);
      tester.element(find.byType(Whiteboard)).markNeedsBuild();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('selection-picture')));
      await step(tester);
      await tester.tap(find.byKey(const ValueKey('selection-picture-palette')));
      await step(tester);
      await loaded(tester);
    }

    await palette();
    for (final hex in fiveHex) {
      expect(find.text(hex), findsOneWidget);
    }
    await tester.tap(find.byKey(const Key('palette-cards')));
    await step(tester);
    final cards = board().cards.skip(1).toList();
    expect([for (final c in cards) c.text], fiveHex);
    expect([for (final c in cards) c.color], fiveHex);
    expect({for (final c in cards) c.type}, {'text'});
    // A tidy row under the picture, no card on another.
    expect({for (final c in cards) c.y}, {136});
    expect([for (final c in cards) c.x], [0, 104, 208, 312, 416]);
    expect({for (final c in board().cards) c.id}, hasLength(6));
    expect(board().palette, isEmpty);
    // One step back takes all five away.
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expect(board().cards, hasLength(1));

    // Three colours, kept in the board's palette.
    await palette();
    await tester.tap(find.text('3'));
    await tester.pump();
    expect(find.text('#8e24aa'), findsNothing);
    await tester.tap(find.byKey(const Key('palette-keep')));
    await step(tester);
    expect(board().palette, hasLength(3));
    expect(board().cards, hasLength(1));
    await close(tester);
  });

  testWidgets('the droplet is beside Draw on a wide top bar and under More '
      'on a narrow one; no bar overflows', (tester) async {
    for (final width in [360.0, 800.0, 959.0, 960.0, 1100.0]) {
      final state = await open(
        tester,
        // A full palette, and a change so Undo and Redo are in the bar.
        mood.withPalette([
          for (var i = 0; i < boardPaletteMax; i++)
            '#${(i * 10 + 16).toRadixString(16)}80c0',
        ]),
        size: Size(width, 700),
      );
      state.selectAll();
      state.duplicateSelected();
      await tester.pump();
      if (width < 960) {
        expect(find.byTooltip('Pick colour'), findsNothing);
        await dropletOn(tester);
      } else {
        await tester.tap(find.byTooltip('Pick colour'));
        await tester.pump();
        expect(find.byTooltip('Stop picking colours'), findsNWidgets(2));
      }
      expect(tester.takeException(), isNull, reason: 'at $width');
      // The swatches scroll sideways inside the bar; the way out stays.
      final bar = tester.getRect(
        find.ancestor(
          of: find.byKey(const Key('palette-close')),
          matching: find.byType(Card),
        ),
      );
      expect(bar.left, greaterThanOrEqualTo(0), reason: 'at $width');
      expect(bar.right, lessThanOrEqualTo(width), reason: 'at $width');
      expect(bar.height, lessThan(64), reason: 'one row at $width');
      await tester.tap(find.byKey(const Key('palette-close')));
      await tester.pump();
      expect(state.colors.on, isFalse);
      await close(tester);
    }
  });

  for (final brightness in Brightness.values) {
    testWidgets('whiteboard_colors ${brightness.name} frame', (tester) async {
      final state = await open(
        tester,
        const Board(
          id: 'sketch',
          title: 'Sketch',
          layout: 'free',
        ).addPaletteColors(['#1e88e5', '#fdd835', '#e53935']),
        size: const Size(360, 800),
        brightness: brightness,
      );
      await dropletOn(tester);
      // As after a pick, without the Undo it puts in the top bar.
      state.colors.last = '#1e88e5';
      tester.element(find.byType(Whiteboard)).markNeedsBuild();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('palette-#1e88e5')));
      await step(tester);
      final result = compareScreen(
        tester,
        frameDigest(spec('whiteboard_colors', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      await tester.tap(find.byKey(const Key('palette-copy')));
      await step(tester);
      await close(tester);
    });

    testWidgets('whiteboard_palette ${brightness.name} frame', (tester) async {
      await store(tester, png(20, five));
      final state = await open(
        tester,
        mood,
        size: const Size(360, 800),
        brightness: brightness,
      );
      await loaded(tester);
      state.selectAll();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('selection-picture')));
      await step(tester);
      await tester.tap(find.byKey(const ValueKey('selection-picture-palette')));
      await step(tester);
      await loaded(tester);
      final result = compareScreen(
        tester,
        frameDigest(spec('whiteboard_palette', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('palette-keep')));
      await step(tester);
      expect((state.board as Board).palette, fiveHex);
      await close(tester);
    });
  }
  test('colour cards go below a card that lies under the picture', () {
    const board = Board(
      id: 'b',
      title: 'B',
      layout: 'free',
      cards: [
        BoardCard(id: 'pic', type: 'asset', ref: 'a.png', w: 240, h: 160),
        BoardCard(id: 'under', type: 'text', text: 'x', y: 168, w: 240, h: 120),
      ],
    );
    final next = addColourCards(board, 'pic', ['#ff0000', '#00ff00'], 1);
    final made = next.cards.where((c) => c.extra['swatch'] == true).toList();
    expect(made, hasLength(2));
    expect(made.every((c) => c.y >= 168 + 120), isTrue);
  });
}
