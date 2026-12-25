import 'dart:async';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:anthorum_core/book_import.dart';
import 'package:pdfrx/pdfrx.dart';

/// [document] as pages of text that reflow (ID.48); [title] and [id] are those
/// of the page it belongs to. [onPage] is told each page as it is read.
///
/// Throws [BookProblem] when the PDF holds no text.
Future<BookPages> convertPdf(
  PdfDocument document, {
  required String title,
  required String id,
  String author = '',
  void Function(int page, int pages)? onPage,
}) async {
  final pages = <PdfPageLetters>[];
  for (final (at, page) in document.pages.indexed) {
    onPage?.call(at + 1, document.pages.length);
    final raw = await page.loadText();
    pages.add((
      width: page.width,
      height: page.height,
      text: raw?.fullText ?? '',
      boxes: [
        for (final box in raw?.charRects ?? const <PdfRect>[])
          (left: box.left, top: box.top, right: box.right, bottom: box.bottom),
      ],
    ));
  }
  final outline = <PdfOutlineEntry>[];
  void walk(List<PdfOutlineNode> nodes, int depth) {
    for (final node in nodes) {
      final page = node.dest?.pageNumber;
      if (page != null) {
        outline.add((title: node.title, page: page - 1, depth: depth));
      }
      walk(node.children, depth + 1);
    }
  }

  walk(await document.loadOutline(), 0);
  final read = await _reflow(pages, outline);
  final pictures = <String, Uint8List>{};
  for (final region in read.regions) {
    final picture = await _picture(document.pages[region.page], region.box);
    if (picture != null) pictures[region.key] = picture;
  }
  return _pages(
    BookSource(
      title: title,
      author: author,
      docs: read.docs,
      toc: read.toc,
      pictures: pictures,
    ),
    id,
  );
}

/// Whether [bytes] open as a PDF with at least one page. One with a password
/// does: the reader asks for it.
Future<bool> isReadablePdf(Uint8List bytes) async {
  // Readers allow some bytes before the mark, so this does too.
  final start = String.fromCharCodes(bytes.take(1024));
  if (!start.contains('%PDF-')) return false;
  await pdfrxFlutterInitialize();
  try {
    final document = await PdfDocument.openData(bytes);
    try {
      return document.pages.isNotEmpty;
    } finally {
      await document.dispose();
    }
  } on PdfPasswordException {
    return true;
  } on PdfException {
    return false;
  }
}

// On their own, so that an isolate gets only what they name.

Future<PdfReflow> _reflow(
  List<PdfPageLetters> pages,
  List<PdfOutlineEntry> outline,
) => Isolate.run(() => reflowPdf(pages, outline: outline));

Future<BookPages> _pages(BookSource source, String id) {
  // An isolate starts with the helper's old name.
  final helper = helperName;
  return Isolate.run(() {
    helperName = helper;
    return bookPages(source, id: id);
  });
}

/// Twice the size of the page, so that small print stays readable.
const _scale = 2.0;

/// What stands in [box] as a PNG without its white edges; null for a blank
/// part or a single line.
Future<Uint8List?> _picture(PdfPage page, PdfBox box) async {
  final width = ((box.right - box.left) * _scale).round();
  final height = ((box.top - box.bottom) * _scale).round();
  if (width < 8 || height < 8) return null;
  final image = await page.render(
    x: (box.left * _scale).round(),
    y: ((page.height - box.top) * _scale).round(),
    width: width,
    height: height,
    fullWidth: page.width * _scale,
    fullHeight: page.height * _scale,
    backgroundColor: 0xFFFFFFFF,
  );
  if (image == null) return null;
  try {
    final cut = trimBlank(image.pixels, image.width, image.height);
    if (cut == null) return null;
    final buffer = await ui.ImmutableBuffer.fromUint8List(cut.pixels);
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: cut.width,
      height: cut.height,
      pixelFormat: ui.PixelFormat.bgra8888,
    );
    final codec = await descriptor.instantiateCodec();
    final frame = (await codec.getNextFrame()).image;
    final png = await frame.toByteData(format: ui.ImageByteFormat.png);
    frame.dispose();
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    return png?.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

/// The part of [pixels] (four bytes each) that isn't white, with a small edge;
/// null when nothing taller than a line of text is there.
({Uint8List pixels, int width, int height})? trimBlank(
  Uint8List pixels,
  int width,
  int height,
) {
  var left = width, right = -1, top = height, bottom = -1;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final at = (y * width + x) * 4;
      if (pixels[at] > 244 && pixels[at + 1] > 244 && pixels[at + 2] > 244) {
        continue;
      }
      left = min(left, x);
      right = max(right, x);
      top = min(top, y);
      bottom = y;
    }
  }
  if (bottom - top < 14 * _scale || right - left < 14 * _scale) return null;
  left = max(0, left - 4);
  top = max(0, top - 4);
  right = min(width - 1, right + 4);
  bottom = min(height - 1, bottom + 4);
  final wide = right - left + 1, high = bottom - top + 1;
  final out = Uint8List(wide * high * 4);
  for (var y = 0; y < high; y++) {
    final from = ((top + y) * width + left) * 4;
    out.setRange(y * wide * 4, (y + 1) * wide * 4, pixels, from);
  }
  return (pixels: out, width: wide, height: high);
}
