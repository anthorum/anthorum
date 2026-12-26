import 'dart:math' as math;
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:anthorum_scan/anthorum_scan.dart';

import '../../anthorum_core/test/support/timing.dart';

/// A synthetic copy of the P30 failure (a notebook page on a white desk
/// under a dark keyboard): the page is only a little brighter and bluer
/// than the desk, the light falls off towards the top, the page carries a
/// faint grid and handwriting, and the keyboard's lower edge is a strong
/// line parallel to the page's top. The real photos stay off the repo (they
/// show personal details).
const _sheet = [Pt(0.14, 0.19), Pt(0.87, 0.20), Pt(0.88, 0.80), Pt(0.12, 0.81)];

RgbaImage whiteDesk({
  int width = 1080,
  int height = 1920,
  bool withPage = true,
  int seed = 7,
}) {
  final rnd = math.Random(seed);
  final sheet = Quad(
    Pt(_sheet[0].x * width, _sheet[0].y * height),
    Pt(_sheet[1].x * width, _sheet[1].y * height),
    Pt(_sheet[2].x * width, _sheet[2].y * height),
    Pt(_sheet[3].x * width, _sheet[3].y * height),
  );
  final h = homography(sheet, Quad.frame(1000, 1414));
  final bytes = Uint8List(width * height * 4);
  final keyboardEnd = (height * 0.11).round();
  for (var y = 0; y < height; y++) {
    // Light falls off towards the top of the frame.
    final light = 0.93 + 0.07 * y / height;
    for (var x = 0; x < width; x++) {
      final o = (y * width + x) * 4;
      double r, g, b;
      if (y < keyboardEnd) {
        // Keys: dark squares with lighter gaps.
        final gap = (x % 90) < 8 || (y % 90) < 8;
        r = g = b = gap ? 70 : 45;
      } else {
        final p = applyHomography(h, Pt(x.toDouble(), y.toDouble()));
        final inside =
            withPage && p.x >= 0 && p.x <= 999 && p.y >= 0 && p.y <= 1413;
        if (inside) {
          // Bluish paper, 6 levels brighter than the desk, faint grid,
          // a few handwritten lines.
          r = 160;
          g = 164;
          b = 170;
          if (p.x % 50 < 2 || p.y % 50 < 2) {
            r -= 8;
            g -= 8;
            b -= 6;
          }
          final line = (p.y - 200) % 120;
          if (p.y > 150 &&
              p.y < 1200 &&
              line < 6 &&
              p.x > 120 &&
              p.x < 120 + (p.y * 7) % 700) {
            r -= 90;
            g -= 90;
            b -= 80;
          }
        } else {
          // Warm white desk.
          r = 158;
          g = 155;
          b = 150;
        }
      }
      final noise = rnd.nextInt(7) - 3;
      bytes[o] = (r * light + noise).round().clamp(0, 255);
      bytes[o + 1] = (g * light + noise).round().clamp(0, 255);
      bytes[o + 2] = (b * light + noise).round().clamp(0, 255);
      bytes[o + 3] = 255;
    }
  }
  return RgbaImage(bytes, width, height);
}

double _worstCorner(Quad found, int width, int height) {
  final rel = found.scaleXY(1 / width, 1 / height);
  var worst = 0.0;
  for (var i = 0; i < 4; i++) {
    worst = math.max(worst, rel.points[i].distanceTo(_sheet[i]));
  }
  return worst;
}

void main() {
  final photo = whiteDesk();

  test('finds a white page on a white desk in a still photo', () {
    final (quad, found) = findPage(photo);
    expect(found, isTrue);
    expect(_worstCorner(quad, photo.width, photo.height), lessThan(0.01));
  });

  test('finds it in a live-size frame, and ignores the keyboard edge', () {
    final (small, _) = smallFrame(
      photo.bytes,
      photo.width,
      photo.height,
      longSide: detectionSide,
    );
    final quad = detectPage(
      small.luma,
      small.width,
      small.height,
      cb: small.cb,
      cr: small.cr,
    );
    expect(quad, isNotNull);
    expect(_worstCorner(quad!, small.width, small.height), lessThan(0.02));
  });

  test('a desk with no page gives no outline', () {
    final desk = whiteDesk(withPage: false);
    final (small, _) = smallFrame(
      desk.bytes,
      desk.width,
      desk.height,
      longSide: detectionSide,
    );
    expect(
      detectPage(
        small.luma,
        small.width,
        small.height,
        cb: small.cb,
        cr: small.cr,
      ),
      isNull,
    );
  });

  test('the last outline steadies the next frame', () {
    final (small, _) = smallFrame(
      photo.bytes,
      photo.width,
      photo.height,
      longSide: detectionSide,
    );
    final first = detectPage(
      small.luma,
      small.width,
      small.height,
      cb: small.cb,
      cr: small.cr,
    )!;
    final next = detectPage(
      small.luma,
      small.width,
      small.height,
      cb: small.cb,
      cr: small.cr,
      previous: first,
    )!;
    expect(next.driftFrom(first, small.width, small.height), lessThan(0.005));
  });

  test('a live frame is fast enough for several frames a second', () {
    final (small, _) = smallFrame(
      photo.bytes,
      photo.width,
      photo.height,
      longSide: detectionSide,
    );
    detectPage(
      small.luma,
      small.width,
      small.height,
      cb: small.cb,
      cr: small.cr,
    );
    final watch = Stopwatch()..start();
    for (var i = 0; i < 5; i++) {
      detectPage(
        small.luma,
        small.width,
        small.height,
        cb: small.cb,
        cr: small.cr,
      );
    }
    // On a laptop it is about 20 ms.
    expect(
      watch.elapsed ~/ 5,
      lessThan(timeLimit(const Duration(milliseconds: 150))),
    );
  });
}
