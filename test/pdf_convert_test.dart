import 'dart:typed_data';

import 'package:anthorum/pdf/pdf_convert.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Uint8List white(int width, int height) =>
      Uint8List(width * height * 4)..fillRange(0, width * height * 4, 255);

  void ink(Uint8List pixels, int width, int x, int y) =>
      pixels.fillRange((y * width + x) * 4, (y * width + x) * 4 + 3, 0);

  test('a picture of a page part loses its white edges', () {
    final pixels = white(200, 100);
    for (var i = 0; i < 60; i++) {
      ink(pixels, 200, 50 + i, 20 + i);
    }
    final cut = trimBlank(pixels, 200, 100)!;
    expect((cut.width, cut.height), (68, 68));
    // The first dark dot is four in from the corner.
    expect(cut.pixels[(4 * 68 + 4) * 4], 0);
    expect(cut.pixels[0], 255);
  });

  test('a blank part and a single line give no picture', () {
    expect(trimBlank(white(200, 100), 200, 100), isNull);
    final line = white(200, 100);
    for (var x = 10; x < 190; x++) {
      ink(line, 200, x, 50);
    }
    expect(trimBlank(line, 200, 100), isNull);
  });

  test('a file that only has the name of a PDF does not open', () async {
    expect(await isReadablePdf(Uint8List(0)), isFalse);
    expect(
      await isReadablePdf(Uint8List.fromList('<html>'.codeUnits)),
      isFalse,
    );
  });
}
