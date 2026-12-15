import 'dart:math' as math;
import 'dart:typed_data';

/// A point in image pixels.
class Pt {
  const Pt(this.x, this.y);
  final double x;
  final double y;

  Pt operator -(Pt o) => Pt(x - o.x, y - o.y);
  Pt scale(double s) => Pt(x * s, y * s);
  double distanceTo(Pt o) =>
      math.sqrt((x - o.x) * (x - o.x) + (y - o.y) * (y - o.y));

  @override
  String toString() => '(${x.toStringAsFixed(1)}, ${y.toStringAsFixed(1)})';
}

/// A page outline: top-left, top-right, bottom-right, bottom-left.
class Quad {
  const Quad(this.tl, this.tr, this.br, this.bl);

  /// The whole frame, the fallback when no page is found.
  factory Quad.frame(int width, int height) => Quad(
    const Pt(0, 0),
    Pt(width - 1.0, 0),
    Pt(width - 1.0, height - 1.0),
    Pt(0, height - 1.0),
  );

  final Pt tl;
  final Pt tr;
  final Pt br;
  final Pt bl;

  List<Pt> get points => [tl, tr, br, bl];

  /// Each axis scaled on its own (pixels <-> frame-relative 0..1).
  Quad scaleXY(double sx, double sy) => Quad(
    Pt(tl.x * sx, tl.y * sy),
    Pt(tr.x * sx, tr.y * sy),
    Pt(br.x * sx, br.y * sy),
    Pt(bl.x * sx, bl.y * sy),
  );

  Quad scale(double s) =>
      Quad(tl.scale(s), tr.scale(s), br.scale(s), bl.scale(s));

  Quad withPoint(int index, Pt p) {
    final list = points..[index] = p;
    return Quad(list[0], list[1], list[2], list[3]);
  }

  /// Shoelace area.
  double get area {
    final p = points;
    var sum = 0.0;
    for (var i = 0; i < 4; i++) {
      final a = p[i], b = p[(i + 1) % 4];
      sum += a.x * b.y - b.x * a.y;
    }
    return sum.abs() / 2;
  }

  /// Every turn goes the same way: a page outline, not a bow tie.
  bool get isConvex {
    final p = points;
    int? sign;
    for (var i = 0; i < 4; i++) {
      final a = p[i], b = p[(i + 1) % 4], c = p[(i + 2) % 4];
      final cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x);
      if (cross.abs() < 1e-9) return false;
      final s = cross > 0 ? 1 : -1;
      if (sign != null && s != sign) return false;
      sign = s;
    }
    return true;
  }

  /// The largest corner movement between two outlines, as a share of the
  /// frame's longer side; a steady outline lets the camera take the page.
  double driftFrom(Quad other, int width, int height) {
    var most = 0.0;
    for (var i = 0; i < 4; i++) {
      most = math.max(most, points[i].distanceTo(other.points[i]));
    }
    return most / math.max(width, height);
  }

  /// The flat page's size: the longer of each pair of opposite sides.
  (int, int) get flatSize {
    final width = math.max(tl.distanceTo(tr), bl.distanceTo(br));
    final height = math.max(tl.distanceTo(bl), tr.distanceTo(br));
    return (math.max(1, width.round()), math.max(1, height.round()));
  }

  @override
  String toString() => 'Quad($tl, $tr, $br, $bl)';
}

/// Orders four corners as top-left, top-right, bottom-right, bottom-left.
Quad orderCorners(List<Pt> corners) {
  if (corners.length != 4) throw ArgumentError('four corners needed');
  final bySum = [...corners]..sort((a, b) => (a.x + a.y).compareTo(b.x + b.y));
  final tl = bySum.first, br = bySum.last;
  final rest = [bySum[1], bySum[2]]
    ..sort((a, b) => (a.x - a.y).compareTo(b.x - b.y));
  return Quad(tl, rest.last, br, rest.first);
}

/// Otsu's threshold of an 8-bit grey image.
int otsuThreshold(Uint8List gray) {
  final histogram = List<int>.filled(256, 0);
  for (final v in gray) {
    histogram[v]++;
  }
  final total = gray.length;
  var sumAll = 0.0;
  for (var i = 0; i < 256; i++) {
    sumAll += i * histogram[i];
  }
  var sumBack = 0.0, weightBack = 0, best = 0.0, threshold = 127;
  for (var t = 0; t < 256; t++) {
    weightBack += histogram[t];
    if (weightBack == 0) continue;
    final weightFore = total - weightBack;
    if (weightFore == 0) break;
    sumBack += t * histogram[t];
    final meanBack = sumBack / weightBack;
    final meanFore = (sumAll - sumBack) / weightFore;
    final between =
        weightBack * weightFore * (meanBack - meanFore) * (meanBack - meanFore);
    if (between > best) {
      best = between;
      threshold = t;
    }
  }
  return threshold;
}

/// The homography that maps [from] onto [to] (row-major 3x3, h33 = 1).
List<double> homography(Quad from, Quad to) {
  final a = List.generate(8, (_) => List<double>.filled(9, 0));
  final src = from.points, dst = to.points;
  for (var i = 0; i < 4; i++) {
    final x = src[i].x, y = src[i].y, u = dst[i].x, v = dst[i].y;
    a[2 * i].setAll(0, [x, y, 1, 0, 0, 0, -u * x, -u * y, u]);
    a[2 * i + 1].setAll(0, [0, 0, 0, x, y, 1, -v * x, -v * y, v]);
  }
  // Gaussian elimination with partial pivoting.
  for (var col = 0; col < 8; col++) {
    var pivot = col;
    for (var row = col + 1; row < 8; row++) {
      if (a[row][col].abs() > a[pivot][col].abs()) pivot = row;
    }
    if (a[pivot][col].abs() < 1e-12) throw StateError('degenerate outline');
    final swap = a[col];
    a[col] = a[pivot];
    a[pivot] = swap;
    for (var row = 0; row < 8; row++) {
      if (row == col) continue;
      final factor = a[row][col] / a[col][col];
      if (factor == 0) continue;
      for (var k = col; k < 9; k++) {
        a[row][k] -= factor * a[col][k];
      }
    }
  }
  return [for (var i = 0; i < 8; i++) a[i][8] / a[i][i], 1];
}

Pt applyHomography(List<double> h, Pt p) {
  final w = h[6] * p.x + h[7] * p.y + h[8];
  return Pt(
    (h[0] * p.x + h[1] * p.y + h[2]) / w,
    (h[3] * p.x + h[4] * p.y + h[5]) / w,
  );
}

/// Flattens the page inside [quad] of an RGBA image into a [outWidth] x
/// [outHeight] RGBA image (bilinear sampling).
Uint8List warpPage(
  Uint8List rgba,
  int width,
  int height,
  Quad quad, {
  int? outWidth,
  int? outHeight,
}) {
  final (fw, fh) = quad.flatSize;
  final ow = outWidth ?? fw, oh = outHeight ?? fh;
  final target = Quad(
    const Pt(0, 0),
    Pt(ow - 1.0, 0),
    Pt(ow - 1.0, oh - 1.0),
    Pt(0, oh - 1.0),
  );
  final h = homography(target, quad); // output pixel -> source pixel
  final out = Uint8List(ow * oh * 4);
  final maxX = width - 1, maxY = height - 1;
  for (var y = 0; y < oh; y++) {
    for (var x = 0; x < ow; x++) {
      final w = h[6] * x + h[7] * y + h[8];
      var sx = (h[0] * x + h[1] * y + h[2]) / w;
      var sy = (h[3] * x + h[4] * y + h[5]) / w;
      sx = sx.clamp(0, maxX).toDouble();
      sy = sy.clamp(0, maxY).toDouble();
      final x0 = sx.floor(), y0 = sy.floor();
      final x1 = math.min(x0 + 1, maxX), y1 = math.min(y0 + 1, maxY);
      final fx = sx - x0, fy = sy - y0;
      final i00 = (y0 * width + x0) * 4, i10 = (y0 * width + x1) * 4;
      final i01 = (y1 * width + x0) * 4, i11 = (y1 * width + x1) * 4;
      final o = (y * ow + x) * 4;
      for (var c = 0; c < 4; c++) {
        final top = rgba[i00 + c] + (rgba[i10 + c] - rgba[i00 + c]) * fx;
        final bottom = rgba[i01 + c] + (rgba[i11 + c] - rgba[i01 + c]) * fx;
        out[o + c] = (top + (bottom - top) * fy).round();
      }
    }
  }
  return out;
}

/// A small copy of a photo for page detection: luma plus the two chroma
/// planes (Cb, Cr), each small pixel the average of its block.
class SmallFrame {
  const SmallFrame(this.luma, this.cb, this.cr, this.width, this.height);
  final Uint8List luma;
  final Uint8List cb;
  final Uint8List cr;
  final int width;
  final int height;
}

/// [SmallFrame] of an RGBA image, its long side about [longSide] px, plus
/// its scale (small pixels -> full pixels).
(SmallFrame, double) smallFrame(
  Uint8List rgba,
  int width,
  int height, {
  int longSide = 320,
}) {
  final scale = math.max(width, height) / longSide;
  final factor = scale < 1 ? 1.0 : scale;
  final w = math.max(1, (width / factor).floor());
  final h = math.max(1, (height / factor).floor());
  final luma = Uint8List(w * h), cb = Uint8List(w * h), cr = Uint8List(w * h);
  final sr = Int32List(w), sg = Int32List(w), sb = Int32List(w);
  final counts = Int32List(w);
  final step = factor.ceil();
  for (var y = 0; y < h; y++) {
    sr.fillRange(0, w, 0);
    sg.fillRange(0, w, 0);
    sb.fillRange(0, w, 0);
    counts.fillRange(0, w, 0);
    final y0 = (y * factor).floor();
    final y1 = math.min(height, y0 + step);
    for (var sy = y0; sy < y1; sy++) {
      final row = sy * width;
      for (var x = 0; x < w; x++) {
        final x0 = (x * factor).floor();
        final x1 = math.min(width, x0 + step);
        var r = 0, g = 0, b = 0;
        for (var sx = x0; sx < x1; sx++) {
          final i = (row + sx) * 4;
          r += rgba[i];
          g += rgba[i + 1];
          b += rgba[i + 2];
        }
        sr[x] += r;
        sg[x] += g;
        sb[x] += b;
        counts[x] += x1 - x0;
      }
    }
    for (var x = 0; x < w; x++) {
      final n = math.max(1, counts[x]);
      final r = sr[x] / n, g = sg[x] / n, b = sb[x] / n;
      final yv = 0.299 * r + 0.587 * g + 0.114 * b;
      final o = y * w + x;
      luma[o] = yv.round().clamp(0, 255);
      cb[o] = (128 + 0.564 * (b - yv)).round().clamp(0, 255);
      cr[o] = (128 + 0.713 * (r - yv)).round().clamp(0, 255);
    }
  }
  return (SmallFrame(luma, cb, cr, w, h), factor);
}

/// A small grey copy of an RGBA image, plus its scale.
(Uint8List, int, int, double) grayPreview(
  Uint8List rgba,
  int width,
  int height, {
  int longSide = 320,
}) {
  final (frame, scale) = smallFrame(rgba, width, height, longSide: longSide);
  return (frame.luma, frame.width, frame.height, scale);
}
