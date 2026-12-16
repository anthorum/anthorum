import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:anthorum_scan/anthorum_scan.dart';

Quad page([double dx = 0]) => Quad(
  Pt(0.15 + dx, 0.2),
  Pt(0.85 + dx, 0.2),
  Pt(0.85 + dx, 0.8),
  Pt(0.15 + dx, 0.8),
);

/// A 120 x 160 frame with a sheet whose "writing" depends on [seed].
(Uint8List, Quad) sheet(int seed, {double shift = 0}) {
  const w = 120, h = 160;
  final gray = Uint8List(w * h)..fillRange(0, w * h, 90);
  final quad = Quad(
    Pt(20 + shift, 20),
    Pt(100 + shift, 22),
    Pt(98 + shift, 140),
    Pt(18 + shift, 138),
  );
  final inv = homography(quad, Quad.frame(80, 120));
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = applyHomography(inv, Pt(x.toDouble(), y.toDouble()));
      if (p.x < 0 || p.y < 0 || p.x > 79 || p.y > 119) continue;
      final line = (p.y ~/ 10 + seed) % 3 == 0 && p.x < 20 + (p.y * seed) % 50;
      gray[y * w + x] = line ? 40 : 220;
    }
  }
  return (gray, quad);
}

Float32List sig(int seed, {double shift = 0}) {
  final (gray, quad) = sheet(seed, shift: shift);
  return pageSignature(gray, 120, 160, quad);
}

void main() {
  test('takes the page once it holds still', () {
    final live = AutoCapture();
    final takes = [for (var i = 0; i < 4; i++) live.add(page())];
    expect(takes, [false, false, false, true]);
  });

  test('signatures: same sheet moved matches, another sheet does not', () {
    expect(signatureMatch(sig(1), sig(1, shift: 6)), greaterThan(0.8));
    expect(signatureMatch(sig(1), sig(2)), lessThan(AutoCapture.samePage));
  });

  test('the page just taken is not taken again, even after it was lost', () {
    final live = AutoCapture();
    for (var i = 0; i < 4; i++) {
      live.add(page(), signature: sig(1));
    }
    live.taken();
    // Hand-held: the outline is lost for a while, then the same sheet
    // comes back elsewhere in the frame.
    for (var i = 0; i < 40; i++) {
      live.add(null);
    }
    for (var i = 0; i < 20; i++) {
      expect(live.add(page(0.1), signature: sig(1, shift: 6)), isFalse);
    }
  });

  test('a different sheet re-arms', () {
    final live = AutoCapture();
    for (var i = 0; i < 4; i++) {
      live.add(page(), signature: sig(1));
    }
    live.taken();
    final takes = [
      for (var i = 0; i < 4; i++) live.add(page(), signature: sig(2)),
    ];
    expect(takes.last, isTrue);
  });

  test('one jumpy frame does not re-arm', () {
    final live = AutoCapture();
    for (var i = 0; i < 4; i++) {
      live.add(page(), signature: sig(1));
    }
    live.taken();
    for (var round = 0; round < 10; round++) {
      // A half-found outline reads as another page for one frame...
      expect(live.add(page(), signature: sig(2)), isFalse);
      // ...then the same sheet again, steady.
      for (var i = 0; i < 4; i++) {
        expect(live.add(page(), signature: sig(1)), isFalse);
      }
    }
    expect(live.armed, isFalse);
  });

  test('without signatures, the page must leave the view for a while', () {
    final live = AutoCapture();
    for (var i = 0; i < 4; i++) {
      live.add(page());
    }
    live.taken();
    for (var i = 0; i < AutoCapture.goneFrames - 1; i++) {
      live.add(null);
    }
    expect(live.armed, isFalse);
    live.add(null);
    expect(live.armed, isTrue);
  });

  test('one missed frame keeps the outline; small moves are smoothed', () {
    final live = AutoCapture();
    live.add(page());
    live.add(null);
    expect(live.shown, isNotNull);
    live.add(page(0.02));
    expect(live.shown!.tl.x, closeTo(0.16, 1e-9));
  });
}
