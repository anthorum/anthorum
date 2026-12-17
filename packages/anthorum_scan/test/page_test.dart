import 'dart:math' as math;
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:anthorum_scan/anthorum_scan.dart';

/// A dark table with a white, tilted sheet and a black bar near its top.
RgbaImage photo({int width = 800, int height = 600}) {
  final k = width / 800;
  final sheet = Quad(
    Pt(230 * k, 40 * k),
    Pt(580 * k, 70 * k),
    Pt(560 * k, 560 * k),
    Pt(200 * k, 540 * k),
  );
  final h = homography(sheet, Quad.frame(1000, 1414));
  final bytes = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final o = (y * width + x) * 4;
      final p = applyHomography(h, Pt(x.toDouble(), y.toDouble()));
      final inside = p.x >= 0 && p.x <= 999 && p.y >= 0 && p.y <= 1413;
      final ink = inside && p.y > 100 && p.y < 200 && p.x > 100 && p.x < 900;
      final v = !inside ? 40 : (ink ? 10 : 235);
      bytes[o] = v;
      bytes[o + 1] = v;
      bytes[o + 2] = inside ? v : 60;
      bytes[o + 3] = 255;
    }
  }
  return RgbaImage(bytes, width, height);
}

void main() {
  test('orderCorners and convexity', () {
    final q = orderCorners([
      const Pt(10, 90),
      const Pt(90, 10),
      const Pt(5, 5),
      const Pt(95, 95),
    ]);
    expect(q.tl.x, 5);
    expect(q.tr.x, 90);
    expect(q.br.x, 95);
    expect(q.bl.x, 10);
    expect(q.isConvex, isTrue);
    expect(Quad(q.tl, q.br, q.tr, q.bl).isConvex, isFalse);
    expect(Quad.frame(10, 10).area, 81);
  });

  test('homography maps corners', () {
    final from = Quad(
      const Pt(10, 20),
      const Pt(300, 5),
      const Pt(320, 400),
      const Pt(0, 380),
    );
    final h = homography(from, Quad.frame(200, 300));
    final to = Quad.frame(200, 300).points;
    for (var i = 0; i < 4; i++) {
      final p = applyHomography(h, from.points[i]);
      expect(p.distanceTo(to[i]), lessThan(1e-6));
    }
  });

  test('detects a tilted sheet and flattens it', () {
    final image = photo();
    final (quad, found) = findPage(image);
    expect(found, isTrue);
    const expected = [Pt(230, 40), Pt(580, 70), Pt(560, 560), Pt(200, 540)];
    for (var i = 0; i < 4; i++) {
      expect(
        quad.points[i].distanceTo(expected[i]),
        lessThan(14),
        reason: 'corner $i: $quad',
      );
    }
    final page = flattenPage(image, quad);
    expect(page.width, lessThan(page.height));
    // The black bar lies flat across the page's upper part.
    final rowAt = (page.height * 150 / 1414).round();
    final row = [
      for (var x = page.width ~/ 5; x < page.width * 4 ~/ 5; x++)
        page.bytes[(rowAt * page.width + x) * 4],
    ];
    expect(row.reduce(math.max), lessThan(80));
    final paperAt = (page.height * 0.7).round();
    expect(
      page.bytes[(paperAt * page.width + page.width ~/ 2) * 4],
      greaterThan(200),
    );
  });

  test('no page in an even frame', () {
    final gray = Uint8List(100 * 80)..fillRange(0, 8000, 128);
    expect(detectPage(gray, 100, 80), isNull);
    final (quad, found) = findPage(RgbaImage(Uint8List(40 * 30 * 4), 40, 30));
    expect(found, isFalse);
    expect(quad.flatSize, (39, 29));
  });

  test('drift', () {
    final a = Quad.frame(100, 100);
    final b = a.withPoint(2, const Pt(104, 99));
    expect(b.driftFrom(a, 100, 100), closeTo(0.05, 0.001));
  });

  test('view filter: grey, contrast and gamma', () {
    const w = 128, h = 128;
    final rgba = Uint8List(w * h * 4);
    bool ink(int i) => (i ~/ w) % 10 == 0; // faint pencil lines
    for (var i = 0; i < w * h; i++) {
      final v = ink(i) ? 175 : 200;
      rgba.setAll(i * 4, [v, v, v + 10, 255]);
    }
    int gap(Uint8List out) => out[(5 * w) * 4] - out[0];
    final plain = applyViewFilter(
      rgba,
      w,
      h,
      const ViewFilter(contrast: 0, levels: false),
    );
    final strong = applyViewFilter(rgba, w, h, const ViewFilter());
    for (var i = 0; i < strong.length; i += 4) {
      expect(strong[i], strong[i + 1]);
      expect(strong[i + 3], 255);
    }
    expect(gap(strong), greaterThan(gap(plain) * 2));
    final dark = applyViewFilter(
      rgba,
      w,
      h,
      const ViewFilter(contrast: 0, gamma: 2, levels: false),
    );
    expect(dark[0], lessThan(plain[0]));
  });

  test('processPhoto encodes a flat page', () {
    final image = photo(width: 400, height: 300);
    final jpeg = encodeJpeg(image);
    final result = processPhoto(jpeg);
    expect(result.found, isTrue);
    expect(result.original, same(jpeg));
    final page = decodePhoto(result.page);
    expect(page.height, greaterThan(page.width));
  });

  test('text bounds: the box around the ink, null on a blank page', () {
    const w = 200, h = 300;
    final page = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 235);
    for (var y = 60; y < 240; y += 6) {
      for (var x = 40; x < 150; x++) {
        page.setAll((y * w + x) * 4, [30, 30, 30, 255]);
      }
    }
    final box = textBounds(page, w, h, margin: 0)!;
    expect(box.$1, closeTo(40 / w, 0.01));
    expect(box.$2, closeTo(60 / h, 0.01));
    expect(box.$3, closeTo(150 / w, 0.01));
    expect(box.$4, closeTo(235 / h, 0.01));
    final blank = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 235);
    expect(textBounds(blank, w, h), isNull);
  });
}
