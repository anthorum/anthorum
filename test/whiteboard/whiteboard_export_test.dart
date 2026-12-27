import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:anthorum/board_pdf.dart';
import 'package:anthorum/widgets/whiteboard_export.dart';
import 'package:anthorum/widgets/whiteboard_paint.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A real colour PNG, [w] by [h]: [left] on its left half, [right] on the
/// other.
Uint8List colourPng(int w, int h, int left, [int? right]) {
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

  List<int> rgb(int c) => [c >> 16 & 255, c >> 8 & 255, c & 255];
  final rows = [
    for (var y = 0; y < h; y++) ...[
      0,
      for (var x = 0; x < w; x++) ...rgb(x < w / 2 ? left : right ?? left),
    ],
  ];
  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
    ...chunk('IHDR', [...four(w), ...four(h), 8, 2, 0, 0, 0]),
    ...chunk('IDAT', zlib.encode(rows)),
    ...chunk('IEND', const []),
  ]);
}

const red = 0xC81E1E, blue = 0x1E1EC8;

BoardCard picture(
  String id,
  String file,
  num x, [
  Map<String, Object?>? extra,
]) => BoardCard(
  id: id,
  type: 'asset',
  ref: 'assets/boards/mood/$file',
  x: x,
  y: 0,
  w: 200,
  h: 120,
  extra: extra ?? const {},
);

final board = Board(
  id: 'mood',
  title: 'Mood board',
  layout: 'free',
  cards: [
    picture('plain', 'red.png', 0),
    picture('flip', 'halves.png', 220, {'flip': true}),
    picture('grey', 'red.png', 440, {'grey': true}),
    picture('crop', 'halves.png', 660, {
      'crop': [0.5, 0, 1, 1],
    }),
    const BoardCard(
      id: 'ellipse',
      type: 'text',
      text: 'Round',
      x: 0,
      y: 200,
      w: 200,
      h: 144,
      color: '#1565c0',
      extra: {'shape': 'ellipse'},
    ),
    const BoardCard(
      id: 'triangle',
      type: 'text',
      text: 'Peak',
      x: 220,
      y: 200,
      w: 200,
      h: 144,
      color: '#1565c0',
      extra: {'shape': 'triangle'},
    ),
    const BoardCard(
      id: 'swatch',
      type: 'text',
      text: '#102030',
      x: 440,
      y: 200,
      w: 200,
      h: 144,
      color: '#102030',
      extra: {'swatch': true},
    ),
  ],
);

void main() {
  final files = {
    'assets/boards/mood/red.png': colourPng(40, 24, red),
    'assets/boards/mood/halves.png': colourPng(40, 24, red, blue),
  };

  Future<BoardLook> lookOf(WidgetTester tester, Board board) async {
    late BoardLook look;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            look = BoardLook.of(context, board);
            return const SizedBox();
          },
        ),
      ),
    );
    return look;
  }

  testWidgets('the exported picture shows pictures, shapes and colour cards as '
      'the board does', (tester) async {
    final look = await lookOf(tester, board);
    await tester.runAsync(() async {
      final bytes = await boardPngBytes(
        board,
        look,
        titleOf: (_) => 'A file path',
        readPicture: (path) async => files[path],
      );
      final codec = await ui.instantiateImageCodec(bytes!);
      final image = (await codec.getNextFrame()).image;
      final data = (await image.toByteData())!;
      // Board units to the picture: a 24 unit margin, two pixels a unit.
      int at(num x, num y) {
        final i =
            (((y + 24) * 2).round() * image.width + ((x + 24) * 2).round()) * 4;
        return data.getUint8(i) << 16 |
            data.getUint8(i + 1) << 8 |
            data.getUint8(i + 2);
      }

      bool near(int a, int b) =>
          [16, 8, 0].every((s) => ((a >> s & 255) - (b >> s & 255)).abs() <= 6);
      final surface = look.colors.surface.toARGB32() & 0xFFFFFF;
      expect(near(at(100, 60), red), isTrue, reason: 'a picture, not a box');
      expect(near(at(30, 60), red), isTrue);
      expect(near(at(170, 60), red), isTrue);
      // Flipped: the blue right half is on the left.
      expect(near(at(220 + 40, 60), blue), isTrue, reason: 'flipped');
      expect(near(at(220 + 160, 60), red), isTrue, reason: 'flipped');
      // Grey: the three channels are the same, and not the card's own fill.
      final grey = at(440 + 100, 60);
      expect((grey >> 16 & 255) - (grey & 255), inInclusiveRange(-2, 2));
      expect((grey >> 8 & 255) - (grey & 255), inInclusiveRange(-2, 2));
      expect(grey & 255, inInclusiveRange(50, 80), reason: 'the grey of red');
      // Cropped to its right half: blue from side to side.
      expect(near(at(660 + 30, 60), blue), isTrue, reason: 'cropped');
      expect(near(at(660 + 170, 60), blue), isTrue, reason: 'cropped');
      // An ellipse and a triangle leave their corners empty.
      final fill = look.fills['ellipse']!.toARGB32() & 0xFFFFFF;
      expect(at(8, 208), surface, reason: 'the corner of an ellipse');
      expect(at(192, 336), surface, reason: 'the corner of an ellipse');
      expect(near(at(100, 215), fill), isTrue, reason: 'inside the ellipse');
      expect(at(228, 208), surface, reason: 'beside the top of a triangle');
      expect(at(412, 208), surface, reason: 'beside the top of a triangle');
      expect(near(at(320, 330), fill), isTrue, reason: 'inside the triangle');
      // A palette colour in its true colour, with white text on the dark.
      expect(at(450, 330), 0x102030);
      var light = false;
      for (var x = 452; x < 560 && !light; x++) {
        for (var y = 212; y < 232 && !light; y++) {
          light = (at(x, y) >> 8 & 255) > 200;
        }
      }
      expect(light, isTrue, reason: 'readable text on a dark colour card');
      image.dispose();
      codec.dispose();
    });
  });

  testWidgets('a diamond keeps its word, arrows end where they show and '
      'labels lie above the cards', (tester) async {
    BoardCard note(String id, num x, num y, [String? shape, String? text]) =>
        BoardCard(
          id: id,
          type: 'note',
          text: text ?? '',
          x: x,
          y: y,
          w: 200,
          h: 120,
          extra: {'shape': ?shape},
        );
    final linked = Board(
      id: 'linked',
      title: 'Linked',
      layout: 'free',
      cards: [
        note('a', 0, 0),
        note('round', 400, 300, 'ellipse'),
        note('left', 0, 500),
        note('right', 220, 500),
        note('choice', 600, 0, 'diamond', 'Decision'),
      ],
      edges: const [
        BoardEdge(id: 'e', from: 'a', to: 'round'),
        BoardEdge(id: 'f', from: 'left', to: 'right', label: 'Approves'),
      ],
    );
    final look = await lookOf(tester, linked);
    await tester.runAsync(() async {
      final bytes = await boardPngBytes(
        linked,
        look,
        titleOf: (id) => id == 'choice' ? 'Decision' : '',
      );
      final codec = await ui.instantiateImageCodec(bytes!);
      final image = (await codec.getNextFrame()).image;
      final data = (await image.toByteData())!;
      int at(num x, num y) {
        final i =
            (((y + 24) * 2).round() * image.width + ((x + 24) * 2).round()) * 4;
        return data.getUint8(i) << 16 |
            data.getUint8(i + 1) << 8 |
            data.getUint8(i + 2);
      }

      // Some ink of the text within a few units.
      bool words(num x, num y) => [
        for (var dx = -8; dx <= 8; dx++)
          for (var dy = -6; dy <= 6; dy++) at(x + dx, y + dy),
      ].any((c) => (c >> 8 & 255) < 60);

      expect(words(700, 60), isTrue, reason: 'the word in the middle');
      // Beside the line, inside the head of the arrow.
      expect(
        at(411.8, 297.6),
        look.colors.outline.toARGB32() & 0xFFFFFF,
        reason: 'the head of the arrow',
      );
      expect(words(250, 560), isTrue, reason: 'the label over the card');
      image.dispose();
      codec.dispose();
    });
  });

  testWidgets('the print shows a picture, not the path of its file', (
    tester,
  ) async {
    late String shown;
    late Map<String, Uint8List> sent;
    var unread = 0;
    await tester.runAsync(
      () => boardPdfBytes(
        Board(
          id: 'mood',
          title: 'Mood board',
          layout: 'free',
          cards: [
            picture('plain', 'red.png', 0),
            picture('gone', 'gone.png', 300),
          ],
        ),
        files: const {},
        onUnread: (cards) => unread = cards,
        titleOf: (ref) => ref,
        readPicture: (path) async => files[path],
        compile: ({required source, required files, paper = 'a4'}) async {
          shown = source;
          sent = files;
          return Uint8List(0);
        },
      ),
    );
    expect(unread, 1);
    expect(shown, isNot(contains('assets/boards')));
    expect(shown, contains('pictures: ("plain": read('));
    expect(sent.values.single.sublist(1, 4), ascii.encode('PNG'));
  });

  testWidgets('a big photograph is decoded at about the size it is drawn', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final big = colourPng(1200, 900, red);
      final card = picture('big', 'big.png', 0);
      final image = (await decodeBoardPicture(big, card, 2))!;
      // 172 by 92 board units at two pixels each, filled by a 4:3 picture.
      expect(image.width, inInclusiveRange(344, 348));
      expect(image.height, inInclusiveRange(258, 262));
      image.dispose();
      final small = (await decodeBoardPicture(big, card, 2, maxSide: 64))!;
      expect(small.width, 64);
      small.dispose();
      expect(
        await decodeBoardPicture(Uint8List.fromList([1, 2, 3]), card, 2),
        isNull,
      );
    });
  });

  testWidgets('the preview in a note reads only a few of many pictures', (
    tester,
  ) async {
    final many = Board(
      id: 'many',
      title: 'Many',
      layout: 'free',
      cards: [
        for (var i = 0; i < 40; i++)
          BoardCard(
            id: 'p$i',
            type: 'asset',
            ref: 'assets/boards/many/$i.png',
            x: i % 8 * 210,
            y: i ~/ 8 * 130,
            w: 200,
            h: 120,
          ),
      ],
    );
    final read = <String>[];
    final bytes = colourPng(40, 24, red);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BoardPreview(
            id: 'many',
            title: 'Many',
            fallback: const Text('link'),
            load: (path) async {
              read.add(path);
              return path == boardPath('many')
                  ? Uint8List.fromList(utf8.encode(jsonEncode(many.toJson())))
                  : bytes;
            },
          ),
        ),
      ),
    );
    for (var i = 0; i < 20 && read.length <= kPreviewPictures; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('board-preview-many')), findsOneWidget);
    expect(read.where((p) => p.endsWith('.png')), hasLength(kPreviewPictures));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a slow read of the board does not replace a newer one', (
    tester,
  ) async {
    Uint8List board(String text) => Uint8List.fromList(
      utf8.encode(
        jsonEncode(
          Board(
            id: 'b',
            title: 'B',
            layout: 'free',
            cards: [
              BoardCard(
                type: 'text',
                id: 'c',
                x: 0,
                y: 0,
                w: 200,
                h: 120,
                text: text,
              ),
            ],
          ).toJson(),
        ),
      ),
    );
    final reads = <Completer<Uint8List?>>[];
    Widget page(String id) => MaterialApp(
      home: Scaffold(
        body: BoardPreview(
          id: id,
          title: 'B',
          fallback: const Text('link'),
          load: (_) => (reads..add(Completer())).last.future,
        ),
      ),
    );
    await tester.pumpWidget(page('a'));
    await tester.pumpWidget(page('b'));
    reads.last.complete(board('new'));
    await tester.pumpAndSettle();
    expect(find.text('link'), findsNothing);
    reads.first.complete(null);
    await tester.pump();
    expect(find.text('link'), findsNothing);
  });
}
