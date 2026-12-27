import 'dart:typed_data';

import 'package:anthorum/pdf/pdf_convert.dart';
import 'package:anthorum_core/book_import.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';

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

  test('the pages of a PDF become pages of text', () async {
    final told = <(int, int)>[];
    final book = await convertPdf(
      _Document([
        _Page(1, ['The harbour', 'Ships lie at the long wall.']),
        _Page(2, ['The stairs', 'Forty steps lead to the town.']),
      ]),
      title: 'Harbour',
      id: 'harbour',
      onPage: (page, pages) => told.add((page, pages)),
    );
    final text = book.chapters.map((chapter) => chapter.body).join();
    expect(text, contains('Ships lie at the long wall.'));
    expect(text, contains('Forty steps lead to the town.'));
    expect(told, [(1, 2), (2, 2)]);
  });

  test('a PDF of pictures says that it holds no text', () async {
    await expectLater(
      convertPdf(_Document([_Page(1, [])]), title: 'Scan', id: 'scan'),
      throwsA(isA<BookProblem>()),
    );
  });
}

class _Document extends Fake implements PdfDocument {
  _Document(this.pages);

  @override
  final List<PdfPage> pages;

  @override
  Future<List<PdfOutlineNode>> loadOutline() async => [
    for (final page in pages.cast<_Page>())
      if (page.lines.isNotEmpty)
        PdfOutlineNode(
          title: page.lines.first,
          dest: PdfDest(page.pageNumber, PdfDestCommand.fit, null),
          children: const [],
        ),
  ];
}

/// Lines of letters ten points wide and high, the first one near the top.
class _Page extends Fake implements PdfPage {
  _Page(this.pageNumber, this.lines);

  @override
  final int pageNumber;
  final List<String> lines;

  @override
  double get width => 400;
  @override
  double get height => 600;

  /// A part without letters is blank here.
  @override
  Future<PdfImage?> render({
    int x = 0,
    int y = 0,
    int? width,
    int? height,
    double? fullWidth,
    double? fullHeight,
    int? backgroundColor,
    PdfPageRotation? rotationOverride,
    PdfAnnotationRenderingMode annotationRenderingMode =
        PdfAnnotationRenderingMode.annotationAndForms,
    int flags = PdfPageRenderFlags.none,
    PdfPageRenderCancellationToken? cancellationToken,
  }) async => null;

  @override
  Future<PdfPageRawText?> loadText() async => PdfPageRawText(lines.join('\n'), [
    for (final (row, line) in lines.indexed)
      for (var i = 0; i < line.length + (row < lines.length - 1 ? 1 : 0); i++)
        PdfRect(40 + i * 6, 520 - row * 40, 46 + i * 6, 510 - row * 40),
  ]);
}
