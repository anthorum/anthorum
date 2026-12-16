import 'dart:math' as math;
import 'dart:typed_data';

/// The black-and-white view of a page (DS.6): grey, local contrast (CLAHE)
/// and gamma. It is only a view and print filter: the reader gets the colour
/// page, because a hard black and white loses faint pencil.
class ViewFilter {
  const ViewFilter({
    this.contrast = 2.0,
    this.gamma = 1.0,
    this.tiles = 8,
    this.levels = true,
  });

  /// Stretch the darkest 1% to black and the lightest 1% to white first,
  /// so pale ink on grey paper becomes dark on white.
  final bool levels;

  /// CLAHE clip limit; 0 turns local contrast off.
  final double contrast;

  /// Below 1 darkens the mid tones (faint ink), above 1 lightens them.
  final double gamma;

  /// Tiles across and down for the local contrast.
  final int tiles;

  ViewFilter copyWith({double? contrast, double? gamma, bool? levels}) =>
      ViewFilter(
        contrast: contrast ?? this.contrast,
        gamma: gamma ?? this.gamma,
        tiles: tiles,
        levels: levels ?? this.levels,
      );
}

/// Grey values of an RGBA image (BT.601 weights).
Uint8List toGray(Uint8List rgba) {
  final out = Uint8List(rgba.length ~/ 4);
  for (var i = 0, o = 0; o < out.length; i += 4, o++) {
    out[o] = (rgba[i] * 77 + rgba[i + 1] * 150 + rgba[i + 2] * 29) >> 8;
  }
  return out;
}

/// Contrast-limited adaptive histogram equalisation of a grey image.
Uint8List clahe(
  Uint8List gray,
  int width,
  int height, {
  double clip = 2.0,
  int tiles = 8,
}) {
  if (clip <= 0) return Uint8List.fromList(gray);
  final tx = math.max(1, math.min(tiles, width)),
      ty = math.max(1, math.min(tiles, height));
  final tileW = width / tx, tileH = height / ty;
  final maps = List.generate(tx * ty, (_) => Uint8List(256));
  for (var j = 0; j < ty; j++) {
    for (var i = 0; i < tx; i++) {
      final x0 = (i * tileW).floor(), x1 = ((i + 1) * tileW).floor();
      final y0 = (j * tileH).floor(), y1 = ((j + 1) * tileH).floor();
      final histogram = List<int>.filled(256, 0);
      var count = 0;
      for (var y = y0; y < y1; y++) {
        for (var x = x0; x < x1; x++) {
          histogram[gray[y * width + x]]++;
          count++;
        }
      }
      if (count == 0) continue;
      final limit = math.max(1, (clip * count / 256).round());
      var excess = 0;
      for (var b = 0; b < 256; b++) {
        if (histogram[b] > limit) {
          excess += histogram[b] - limit;
          histogram[b] = limit;
        }
      }
      final share = excess ~/ 256, rest = excess % 256;
      var cdf = 0;
      final map = maps[j * tx + i];
      for (var b = 0; b < 256; b++) {
        cdf += histogram[b] + share + (b < rest ? 1 : 0);
        map[b] = math.min(255, (cdf * 255 / count).round());
      }
    }
  }
  // Bilinear blend of the four nearest tile maps. The column weights are
  // the same on every row, so they are worked out once (DS.16: a 3000 px
  // page took minutes on the Windows PC with this inside the pixel loop).
  final col0 = Int32List(width), col1 = Int32List(width);
  final colW = Float64List(width);
  for (var x = 0; x < width; x++) {
    final gx = (x + 0.5) / tileW - 0.5;
    col0[x] = gx.floor().clamp(0, tx - 1);
    col1[x] = (gx.floor() + 1).clamp(0, tx - 1);
    colW[x] = gx < 0 || gx > tx - 1 ? 0.0 : (gx - gx.floor()).clamp(0.0, 1.0);
  }
  final out = Uint8List(gray.length);
  for (var y = 0; y < height; y++) {
    final gy = (y + 0.5) / tileH - 0.5;
    final j0 = gy.floor().clamp(0, ty - 1),
        j1 = (gy.floor() + 1).clamp(0, ty - 1);
    final fy = (gy - gy.floor()).clamp(0.0, 1.0);
    final wy = gy < 0 || gy > ty - 1 ? 0.0 : fy;
    final row = y * width;
    for (var x = 0; x < width; x++) {
      final wx = colW[x];
      final v = gray[row + x];
      final i0 = col0[x], i1 = col1[x];
      final top = maps[j0 * tx + i0][v] * (1 - wx) + maps[j0 * tx + i1][v] * wx;
      final bottom =
          maps[j1 * tx + i0][v] * (1 - wx) + maps[j1 * tx + i1][v] * wx;
      out[row + x] = (top * (1 - wy) + bottom * wy).round();
    }
  }
  return out;
}

/// Stretches a grey image (in place) so the [low] share of pixels is black
/// and the [high] share is white or lighter.
void autoLevels(Uint8List gray, {double low = 0.01, double high = 0.99}) {
  if (gray.isEmpty) return;
  final histogram = List<int>.filled(256, 0);
  for (final v in gray) {
    histogram[v]++;
  }
  int at(double share) {
    final target = share * gray.length;
    var seen = 0;
    for (var v = 0; v < 256; v++) {
      seen += histogram[v];
      if (seen >= target) return v;
    }
    return 255;
  }

  final lo = at(low), hi = at(high);
  if (hi <= lo) return;
  final table = Uint8List(256);
  for (var v = 0; v < 256; v++) {
    table[v] = ((v - lo) * 255 / (hi - lo)).round().clamp(0, 255);
  }
  for (var i = 0; i < gray.length; i++) {
    gray[i] = table[gray[i]];
  }
}

/// Gamma on a grey image (in place) through a lookup table.
void applyGamma(Uint8List gray, double gamma) {
  if (gamma == 1.0) return;
  final table = Uint8List(256);
  for (var v = 0; v < 256; v++) {
    table[v] = (math.pow(v / 255, gamma) * 255).round().clamp(0, 255);
  }
  for (var i = 0; i < gray.length; i++) {
    gray[i] = table[gray[i]];
  }
}

/// The filtered page as RGBA (grey in all three channels, opaque).
Uint8List applyViewFilter(
  Uint8List rgba,
  int width,
  int height,
  ViewFilter filter,
) {
  final grey = toGray(rgba);
  if (filter.levels) autoLevels(grey);
  final gray = clahe(
    grey,
    width,
    height,
    clip: filter.contrast,
    tiles: filter.tiles,
  );
  applyGamma(gray, filter.gamma);
  final out = Uint8List(gray.length * 4);
  for (var i = 0, o = 0; i < gray.length; i++, o += 4) {
    out[o] = out[o + 1] = out[o + 2] = gray[i];
    out[o + 3] = 255;
  }
  return out;
}

/// Where the writing sits on a page: the box around rows and columns that
/// hold enough ink (pixels well darker than the paper), with a small
/// margin, as fractions 0..1 (left, top, right, bottom). Null when the page
/// looks blank. Used by the review's Crop to text (DS.18); [rgba] is a small
/// copy of the page (a few hundred pixels across is enough).
(double, double, double, double)? textBounds(
  Uint8List rgba,
  int width,
  int height, {
  double margin = 0.02,
}) {
  if (width < 4 || height < 4) return null;
  final grey = toGray(rgba);
  final histogram = List<int>.filled(256, 0);
  for (final v in grey) {
    histogram[v]++;
  }
  var seen = 0, paper = 255;
  for (var v = 0; v < 256; v++) {
    seen += histogram[v];
    if (seen >= grey.length * 0.6) {
      paper = v;
      break;
    }
  }
  final ink = paper - 50;
  if (ink <= 0) return null;
  final rows = List<int>.filled(height, 0), cols = List<int>.filled(width, 0);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (grey[y * width + x] < ink) {
        rows[y]++;
        cols[x]++;
      }
    }
  }
  // A row or column counts once 1% of it is ink; ignore the outer 1% of the
  // page, where a flattened edge or a table shadow can stay dark.
  int first(List<int> counts, int length, int across) {
    final edge = (length * 0.01).ceil();
    for (var i = edge; i < length - edge; i++) {
      if (counts[i] >= across * 0.01) return i;
    }
    return -1;
  }

  int last(List<int> counts, int length, int across) {
    final edge = (length * 0.01).ceil();
    for (var i = length - 1 - edge; i >= edge; i--) {
      if (counts[i] >= across * 0.01) return i;
    }
    return -1;
  }

  final top = first(rows, height, width), bottom = last(rows, height, width);
  final left = first(cols, width, height), right = last(cols, width, height);
  if (top < 0 || left < 0 || bottom <= top || right <= left) return null;
  return (
    math.max(0.0, left / width - margin),
    math.max(0.0, top / height - margin),
    math.min(1.0, (right + 1) / width + margin),
    math.min(1.0, (bottom + 1) / height + margin),
  );
}
