import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

/// [width] by [height] pixels in vertical stripes of [colours] (0xRRGGBB).
Uint8List stripes(int width, int height, List<int> colours) {
  final rgba = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final colour = colours[x * colours.length ~/ width];
      rgba.setAll((y * width + x) * 4, [
        colour >> 16 & 255,
        colour >> 8 & 255,
        colour & 255,
        255,
      ]);
    }
  }
  return rgba;
}

void main() {
  // As this version writes a new, empty whiteboard.
  final plain = jsonEncode(
    const Board(id: 'mood', title: 'Mood board', layout: 'free').toJson(),
  );

  test('three equal stripes of red, green and blue give those three', () {
    final rgba = stripes(30, 10, [0xff0000, 0x00ff00, 0x0000ff]);
    expect(
      paletteFromPixels(rgba, 30, 10, 3),
      unorderedEquals(['#ff0000', '#00ff00', '#0000ff']),
    );
    // A large picture is sampled, and still gives the same.
    final large = stripes(600, 300, [0xff0000, 0x00ff00, 0x0000ff]);
    expect(
      paletteFromPixels(large, 600, 300, 3),
      unorderedEquals(['#ff0000', '#00ff00', '#0000ff']),
    );
  });

  test(
    'the colour that covers most comes first; clear pixels do not count',
    () {
      final rgba = stripes(40, 4, [0x102030, 0x102030, 0x102030, 0xf0e0d0]);
      expect(paletteFromPixels(rgba, 40, 4, 2), ['#102030', '#f0e0d0']);
      // Fewer colours in the picture than asked for: no made-up ones.
      expect(paletteFromPixels(rgba, 40, 4, 8), ['#102030', '#f0e0d0']);
      for (var i = 3; i < rgba.length; i += 4) {
        rgba[i] = 0;
      }
      expect(paletteFromPixels(rgba, 40, 4, 3), isEmpty);
      expect(paletteFromPixels(Uint8List(0), 0, 0, 3), isEmpty);
    },
  );

  test('four flat bands asked for three give only colours of the picture', () {
    const bands = [0xd94f30, 0x2a6f97, 0xf2c14e, 0x4a7c59];
    final rgba = stripes(80, 20, bands);
    final colours = paletteFromPixels(rgba, 80, 20, 3);
    expect(colours, hasLength(3));
    expect(colours.toSet(), hasLength(3));
    expect(const [
      '#d94f30',
      '#2a6f97',
      '#f2c14e',
      '#4a7c59',
    ], containsAll(colours));
    // Unequal bands too: the wider colour of a part stands for it.
    final uneven = stripes(50, 4, [
      0xd94f30,
      0xd94f30,
      0x2a6f97,
      0xf2c14e,
      0x4a7c59,
    ]);
    expect(const [
      '#d94f30',
      '#2a6f97',
      '#f2c14e',
      '#4a7c59',
    ], containsAll(paletteFromPixels(uneven, 50, 4, 2)));
  });

  test('every count the app offers gives that many colours', () {
    final rgba = Uint8List(64 * 64 * 4);
    for (var i = 0; i < 64 * 64; i++) {
      rgba.setAll(i * 4, [i % 64 * 4, i ~/ 64 * 4, (i * 7) % 256, 255]);
    }
    for (final count in [3, 4, 5, 6, 8]) {
      final colours = paletteFromPixels(rgba, 64, 64, count);
      expect(colours, hasLength(count));
      expect(colours.toSet(), hasLength(count));
      expect(colours.every((c) => paletteHex(c) == c), isTrue);
    }
  });

  test('the history keeps the newest first, no duplicates, at most 24', () {
    var board = parseBoard(plain);
    expect(board.palette, isEmpty);
    board = board.addPaletteColor('#111111').addPaletteColor('#222222');
    expect(board.palette, ['#222222', '#111111']);
    // Picked again: it moves to the front, in small letters.
    board = board.addPaletteColor('#111111').addPaletteColor('#ABCDEF');
    expect(board.palette, ['#abcdef', '#111111', '#222222']);
    // Not a colour: nothing changes.
    expect(identical(board.addPaletteColor('red'), board), isTrue);
    board = board.addPaletteColors(['#000001', '#000002', '#000001']);
    expect(board.palette.take(3), ['#000001', '#000002', '#abcdef']);
    for (var i = 0; i < 40; i++) {
      board = board.addPaletteColor('#${(i + 16).toRadixString(16)}0000');
    }
    expect(board.palette, hasLength(boardPaletteMax));
    expect(board.palette.first, '#370000');
    expect(board.palette, isNot(contains('#abcdef')));
    board = board.removePaletteColor('#370000');
    expect(board.palette, hasLength(boardPaletteMax - 1));
    expect(board.palette.first, '#360000');
    expect(identical(board.removePaletteColor('#370000'), board), isTrue);
  });

  test('a board without a palette writes byte-equal', () {
    expect(jsonEncode(parseBoard(plain).toJson()), plain);
    // The last colour removed: no key is left behind.
    final board = parseBoard(plain).addPaletteColor('#123456');
    expect(jsonEncode(board.removePaletteColor('#123456').toJson()), plain);
  });

  test('a board with a palette round-trips', () {
    final board = parseBoard(plain).addPaletteColors(['#123456', '#fedcba']);
    final text = jsonEncode(board.toJson());
    expect(text, contains('"palette":["#123456","#fedcba"]'));
    final again = parseBoard(text);
    expect(again.palette, ['#123456', '#fedcba']);
    expect(jsonEncode(again.toJson()), text);
    // Cards and strokes change; the palette stays.
    final drawn = again.addCard(const BoardCard(id: 'a', type: 'text'));
    expect(drawn.palette, ['#123456', '#fedcba']);
  });
}
