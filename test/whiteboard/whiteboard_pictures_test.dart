// frame: w64_whiteboard_crop
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum/widgets/whiteboard_pictures.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../design/support/frame_digest.dart';
import '../design/support/screen_compare.dart';
import '../support/temp_dir.dart';

/// A real PNG of one grey level, [w] by [h] pixels.
Uint8List png(int w, int h, {int level = 128}) {
  final table = List<int>.generate(256, (n) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = c.isOdd ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
    return c;
  });
  List<int> chunk(String type, List<int> data) {
    final body = [...ascii.encode(type), ...data];
    var crc = 0xFFFFFFFF;
    for (final b in body) {
      crc = table[(crc ^ b) & 0xFF] ^ (crc >> 8);
    }
    crc ^= 0xFFFFFFFF;
    List<int> four(int v) => [
      v >> 24 & 255,
      v >> 16 & 255,
      v >> 8 & 255,
      v & 255,
    ];
    return [...four(data.length), ...body, ...four(crc)];
  }

  List<int> four(int v) => [
    v >> 24 & 255,
    v >> 16 & 255,
    v >> 8 & 255,
    v & 255,
  ];
  final rows = [
    for (var y = 0; y < h; y++) ...[0, ...List.filled(w, level)],
  ];
  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
    ...chunk('IHDR', [...four(w), ...four(h), 8, 0, 0, 0, 0]),
    ...chunk('IDAT', zlib.encode(rows)),
    ...chunk('IEND', const []),
  ]);
}

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('wb-pictures');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  const empty = Board(id: 'mood', title: 'Mood board', layout: 'free');
  // Three pictures as they would be on a saved board: named out of order.
  const three = Board(
    id: 'mood',
    title: 'Mood board',
    layout: 'free',
    cards: [
      BoardCard(
        id: '1700000000000003',
        type: 'asset',
        ref: 'assets/boards/mood/cc.png',
        x: 0,
        y: 0,
        w: 240,
        h: 120,
        extra: {'name': 'cedar.png'},
      ),
      BoardCard(
        id: '1700000000000001',
        type: 'asset',
        ref: 'assets/boards/mood/aa.png',
        x: 40,
        y: 40,
        w: 120,
        h: 240,
        extra: {'name': 'Birch.png'},
      ),
      BoardCard(
        id: '1700000000000002',
        type: 'asset',
        ref: 'assets/boards/mood/bb.png',
        x: 80,
        y: 80,
        w: 240,
        h: 240,
        extra: {'name': 'alder.png'},
      ),
    ],
  );
  Finder key(String id) => find.byKey(ValueKey('selection-$id'));
  Board again(Board board) => parseBoard(jsonEncode(board.toJson()));
  Rect box(BoardCard c) => Rect.fromLTWH(
    c.x.toDouble(),
    c.y.toDouble(),
    c.w.toDouble(),
    c.h.toDouble(),
  );
  void expectApart(List<BoardCard> cards) {
    for (var i = 0; i < cards.length; i++) {
      for (var j = i + 1; j < cards.length; j++) {
        expect(
          box(cards[i]).overlaps(box(cards[j])),
          isFalse,
          reason: '${cards[i].id} lies on ${cards[j].id}',
        );
      }
    }
  }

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
      if (find.byType(LoadingIndicator).evaluate().isEmpty) return;
    }
    fail('the pictures did not load');
  }

  Future<void> choose(WidgetTester tester, String menu, String entry) async {
    await tester.tap(key(menu));
    await step(tester);
    await tester.tap(key(entry));
    await step(tester);
  }

  Future<void> selectAll(WidgetTester tester, dynamic state) async {
    state.selectAll();
    await tester.pump();
  }

  test('reads the size of a picture from its first bytes', () {
    expect(pictureSize(png(40, 20)), const Size(40, 20));
    final gif = Uint8List.fromList([...ascii.encode('GIF89a'), 30, 0, 7, 1]);
    expect(pictureSize(gif), const Size(30, 263));
    final jpeg = Uint8List.fromList([
      0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 1, 2, //
      0xFF, 0xC0, 0, 11, 8, 0, 50, 0, 100, 1, 1, 0x11, 0,
    ]);
    expect(pictureSize(jpeg), const Size(100, 50));
    expect(pictureSize(Uint8List.fromList([1, 2, 3, 4])), isNull);
  });

  testWidgets('a turned phone photo has the size it is shown in', (
    tester,
  ) async {
    // 40 by 30 in the file's header; its EXIF orientation (6) stands it up.
    final bytes = File('test/fixtures/turned_photo.jpg').readAsBytesSync();
    expect(pictureSize(bytes), const Size(30, 40));
    await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(bytes);
      final image = (await codec.getNextFrame()).image;
      expect((image.width, image.height), (30, 40));
      image.dispose();
      codec.dispose();
    });
    final (board, _) = addPictureCards(
      const Board(id: 'b', title: 'B', layout: 'free'),
      [(ref: 'a.jpg', name: 'a.jpg', size: pictureSize(bytes))],
      Offset.zero,
      1,
    );
    expect(board.cards.single.h, greaterThan(board.cards.single.w));
  });

  testWidgets('three pictures added at once are three cards that do not '
      'overlap', (tester) async {
    final state = await open(tester, empty);
    await tester.runAsync(
      () =>
          state.addPictures(<PictureFile>[
                (name: 'oak.png', bytes: png(40, 20)),
                (name: 'ash.png', bytes: png(20, 40, level: 60)),
                (name: 'elm.png', bytes: png(30, 30, level: 200)),
                (name: 'no ending', bytes: png(8, 8)),
              ])
              as Future<void>,
    );
    await tester.pump();
    final cards = (state.board as Board).cards;
    expect(cards, hasLength(3));
    expect({for (final c in cards) c.type}, {'asset'});
    expectApart(cards);
    // In the picture's proportions, and in the order they were chosen.
    expect(
      [for (final c in cards) (c.w, c.h)],
      [(240, 120), (120, 240), (240, 240)],
    );
    expect(
      [for (final c in cards) c.extra['name']],
      ['oak.png', 'ash.png', 'elm.png'],
    );
    expect([
      for (final c in cards) int.parse(c.id),
    ], orderedEquals([for (final c in cards) int.parse(c.id)]..sort()));
    expect({for (final c in cards) c.id}, hasLength(3));
    // The files are whole in the vault, and the cards are the selection.
    for (final c in cards) {
      expect(File('${dir.path}/${c.ref}').existsSync(), isTrue);
    }
    expect(state.selection.cards, {for (final c in cards) c.id});
    expect(key('picture'), findsOneWidget);
    await loaded(tester);
    expect(find.byType(Image), findsNWidgets(3));

    // One step back takes all three away.
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expect((state.board as Board).cards, isEmpty);
    await close(tester);
  });

  testWidgets('grey, flip and crop are kept on the card; undo takes the flip '
      'back', (tester) async {
    await tester.runAsync(() async {
      for (final (name, bytes) in [
        ('aa', png(20, 40)),
        ('bb', png(30, 30)),
        ('cc', png(40, 20)),
      ]) {
        final file = File('${dir.path}/assets/boards/mood/$name.png');
        await file.create(recursive: true);
        await file.writeAsBytes(bytes);
      }
    });
    final state = await open(tester, three);
    Board board() => state.board as Board;
    BoardCard first() => board().cards.first;
    await loaded(tester);
    // The first card alone, with its bar (as after a long press).
    state.selection.all(['1700000000000003']);
    tester.element(find.byType(Whiteboard)).markNeedsBuild();
    await tester.pump();

    await choose(tester, 'picture', 'picture-grey');
    expect(first().extra['grey'], isTrue);
    await choose(tester, 'picture', 'picture-flip');
    expect(first().extra['flip'], isTrue);
    expect(board().cards[1].extra.containsKey('flip'), isFalse);
    expect(
      find.byKey(const ValueKey('picture-grey-1700000000000003')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('picture-flip-1700000000000003')),
      findsOneWidget,
    );

    // The sheet shows the picture as seen; the card keeps the crop in the
    // file's own left and right, so a flipped picture stores it mirrored.
    await choose(tester, 'picture', 'picture-crop');
    expect(find.text('Crop'), findsWidgets);
    tester.widget<RangeSlider>(find.byKey(const Key('crop-across'))).onChanged!(
      const RangeValues(0.5, 1),
    );
    await tester.pump();
    expect(find.text('50% – 100%'), findsOneWidget);
    // The picture itself is above the sliders, and its frame follows them.
    await loaded(tester);
    final picture = find.byKey(const Key('crop-picture'));
    expect(
      (tester.widget<CustomPaint>(picture).foregroundPainter!
              as PictureCropPainter)
          .part,
      const Rect.fromLTRB(0.5, 0, 1, 1),
    );
    expect(tester.getSize(picture).aspectRatio, closeTo(2, 0.01));
    expect(
      tester.getBottomLeft(picture).dy,
      lessThan(tester.getTopLeft(find.byKey(const Key('crop-across'))).dy),
    );
    await tester.tap(find.byKey(const Key('crop-done')));
    await step(tester);
    expect(first().extra['crop'], [0.0, 0.0, 0.5, 1.0]);
    // Half as wide a part in the same width: twice the height.
    expect((first().w, first().h), (240, 240));
    expect(
      find.byKey(const ValueKey('picture-crop-1700000000000003')),
      findsOneWidget,
    );

    final read = again(board()).cards.first;
    expect(read.extra['grey'], isTrue);
    expect(read.extra['flip'], isTrue);
    expect(pictureCrop(read), const Rect.fromLTRB(0, 0, 0.5, 1));
    expect(read.ref, 'assets/boards/mood/cc.png');
    expect(read.extra['name'], 'cedar.png');

    // Undo: the crop goes, then the flip.
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expect(first().extra.containsKey('crop'), isFalse);
    expect(first().h, 120);
    expect(first().extra['flip'], isTrue);
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expect(first().extra.containsKey('flip'), isFalse);
    expect(again(board()).cards.first.extra.containsKey('flip'), isFalse);
    expect(
      find.byKey(const ValueKey('picture-flip-1700000000000003')),
      findsNothing,
    );
    expect(first().extra['grey'], isTrue);
    await tester.tap(find.byTooltip('Redo'));
    await tester.pump();
    expect(first().extra['flip'], isTrue);

    // "Full colour" takes the grey off again.
    await choose(tester, 'picture', 'picture-grey');
    expect(first().extra.containsKey('grey'), isFalse);
    await close(tester);
  });

  testWidgets('tidy by name and by order added', (tester) async {
    final state = await open(tester, three);
    Board board() => state.board as Board;
    List<String?> inReadingOrder() {
      final cards = [...board().cards]
        ..sort((a, b) => a.y != b.y ? a.y.compareTo(b.y) : a.x.compareTo(b.x));
      return [for (final c in cards) c.extra['name'] as String?];
    }

    await selectAll(tester, state);
    await choose(tester, 'tidy-menu', 'by-name');
    expect(inReadingOrder(), ['alder.png', 'Birch.png', 'cedar.png']);
    expectApart(board().cards);
    // The file keeps its own order of cards: only the places change.
    expect(board().cards.first.id, '1700000000000003');

    await choose(tester, 'tidy-menu', 'by-added');
    expect(inReadingOrder(), ['Birch.png', 'alder.png', 'cedar.png']);
    expectApart(board().cards);

    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expect(inReadingOrder(), ['alder.png', 'Birch.png', 'cedar.png']);
    await close(tester);
  });

  testWidgets('a narrow bar has the two in Arrange; cards that are not '
      'pictures have no Picture menu', (tester) async {
    final state = await open(
      tester,
      const Board(
        id: 'mood',
        title: 'Mood board',
        layout: 'free',
        cards: [
          BoardCard(id: '2', type: 'text', text: 'Walnut', x: 0, y: 0),
          BoardCard(id: '1', type: 'text', text: 'Maple', x: 16, y: 16),
        ],
      ),
      size: const Size(360, 800),
    );
    await selectAll(tester, state);
    expect(key('picture'), findsNothing);
    await choose(tester, 'arrange', 'by-name');
    final cards = (state.board as Board).cards;
    // Maple now comes before Walnut, reading across and then down.
    expect(
      cards.last.y < cards.first.y ||
          (cards.last.y == cards.first.y && cards.last.x < cards.first.x),
      isTrue,
    );
    expectApart(cards);
    await close(tester);
  });

  test('a locked picture stays as it is', () {
    final locked = three.setLocked({'1700000000000003'}, true);
    final ids = {for (final c in three.cards) c.id};
    final next = cropPictures(
      flipPictures(greyPictures(locked, ids, true), ids),
      ids,
      const Rect.fromLTRB(0, 0, 1, 0.5),
    );
    expect(next.cards.first.toJson(), locked.cards.first.toJson());
    expect(next.cards[1].extra['flip'], isTrue);
    expect(pictureCrop(next.cards[1]), const Rect.fromLTRB(0, 0, 1, 0.5));
    // No crop is no key in the file.
    final whole = cropPictures(next, ids, null);
    expect(whole.cards[1].extra.containsKey('crop'), isFalse);
    expect(whole.cards[1].h, three.cards[1].h);
  });

  test('a picture is called by its file name, never by its stored path', () {
    BoardCard card(String ref, [String? name]) => BoardCard(
      id: '1700000000000009',
      type: 'asset',
      ref: ref,
      extra: {'name': ?name},
    );
    expect(
      pictureName(card('assets/boards/mood/0a1b2c3d.png', 'Cedar.png')),
      'Cedar.png',
    );
    expect(pictureName(card('assets/boards/mood/0a1b2c3d.png')), '');
    expect(
      pictureName(card('assets/boards/mood/cedar-0a1b2c3d.png')),
      'cedar.png',
    );
    expect(pictureName(card('assets/photos/harbour.jpg')), 'harbour.jpg');
  });

  testWidgets('a picture card is read as its file name', (tester) async {
    final handle = tester.ensureSemantics();
    await open(
      tester,
      Board(
        id: 'mood',
        title: 'Mood board',
        layout: 'free',
        cards: [
          three.cards.first,
          const BoardCard(
            id: '1700000000000007',
            type: 'asset',
            ref: 'assets/boards/mood/0a1b2c3d.png',
            x: 300,
            y: 0,
            w: 240,
            h: 120,
          ),
        ],
      ),
    );
    expect(find.bySemanticsLabel('Picture cedar.png'), findsOneWidget);
    expect(find.bySemanticsLabel('Picture'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('assets/|1700000000')), findsNothing);
    handle.dispose();
    await close(tester);
  });

  for (final brightness in Brightness.values) {
    testWidgets('w64_whiteboard_crop ${brightness.name} frame', (tester) async {
      final state = await open(
        tester,
        Board(
          id: 'mood',
          title: 'Mood board',
          layout: 'free',
          cards: [three.cards.first],
        ),
        size: const Size(360, 800),
        brightness: brightness,
      );
      await selectAll(tester, state);
      await choose(tester, 'picture', 'picture-crop');
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/w64_whiteboard_crop_${brightness.name}.json',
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
      await tester.tap(find.byKey(const Key('crop-whole')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('crop-done')));
      await step(tester);
      expect((state.board as Board).cards.single.extra['crop'], isNull);
      await close(tester);
    });
  }
}
