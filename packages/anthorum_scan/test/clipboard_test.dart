import 'dart:math' as math;
import 'dart:typed_data';
import 'package:anthorum_scan/anthorum_scan.dart';
import 'package:test/test.dart';

/// A 240x320 frame: grey desk, darker board, white paper inside, clip on top.
(Uint8List, Uint8List, Uint8List) frame({
  int board = 95,
  int desk = 150,
  bool clip = true,
  int seed = 1,
}) {
  const w = 240, h = 320;
  final r = math.Random(seed);
  final g = Uint8List(w * h), cb = Uint8List(w * h), cr = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var v = desk.toDouble(), b = 128.0, c = 134.0;
      if (x >= 20 && x < 220 && y >= 15 && y < 305) {
        v = board.toDouble();
        b = 120;
        c = 140;
      } // board
      if (x >= 35 && x < 205 && y >= 45 && y < 290) {
        v = 225;
        b = 130;
        c = 127;
      } // paper
      if (clip && x >= 85 && x < 155 && y >= 25 && y < 65) {
        v = 70;
        b = 128;
        c = 128;
      } // clip
      final i = y * w + x;
      g[i] = (v + r.nextDouble() * 6 - 3).round().clamp(0, 255);
      cb[i] = (b + r.nextDouble() * 2 - 1).round().clamp(0, 255);
      cr[i] = (c + r.nextDouble() * 2 - 1).round().clamp(0, 255);
    }
  }
  return (g, cb, cr);
}

void main() {
  // The game design loan forms (2026-12-17) were scanned on a clipboard:
  // the board's outline won, and the clip's band was saved as a grey strip.
  for (final (board, desk, clip) in [
    (95, 150, true),
    (95, 150, false),
    (60, 160, true),
    (180, 120, true),
  ]) {
    test('a page on a clipboard (board $board, desk $desk, clip $clip)', () {
      final (g, cb, cr) = frame(board: board, desk: desk, clip: clip);
      final quad = detectPage(g, 240, 320, cb: cb, cr: cr)!;
      for (final (p, x, y) in [
        (quad.tl, 35, 45),
        (quad.tr, 205, 45),
        (quad.br, 205, 290),
        (quad.bl, 35, 290),
      ]) {
        expect((p.x - x).abs(), lessThan(4), reason: '$quad');
        expect((p.y - y).abs(), lessThan(4), reason: '$quad');
      }
    });
  }
}
