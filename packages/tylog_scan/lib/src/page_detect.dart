import 'dart:math' as math;
import 'dart:typed_data';

import 'page_geometry.dart';

/// Page detection from edges and straight lines, so a white page on a white
/// desk is found as well as one on a dark table.
///
/// Steps (on a small frame, [detectionSide] px on the long side):
/// 1. light blur, Sobel gradients of luma and, when given, chroma; each
///    channel is scaled to its own noise, so a faint colour step (bluish
///    paper on a warm desk) counts as much as a clear brightness step;
/// 2. thin edges (non-maximum suppression) above twice the noise;
/// 3. a Hough transform where each edge pixel votes only near its own
///    gradient direction (cheap, and text barely forms lines);
/// 4. every pair of roughly parallel lines times every other pair makes a
///    candidate outline; each is scored by how much of its four sides runs
///    along edges that step the same way all along (keyboards, text and
///    grid lines step both ways), whether each side reaches its corners (a
///    desk edge crossing the page's sides does not), by its size, and by
///    how close it is to the last frame's outline;
/// 5. the winner's sides are refitted to their edge pixels for sub-pixel
///    corners; [refinePage] repeats this on a larger copy of a photo.
///
/// Tuned on P30 photos of a notebook on a white desk and on phone photos of
/// sheets on dark and wooden tables; [detectionSide] is the size where all
/// of them are found (240 loses faint edges, 480 splits them).
///
/// The bright-region outline (Otsu) is kept as one more candidate, so a
/// sheet with clean contrast still wins when its lines are short.

/// Detection settings and the scores behind a result, for tests and tuning.
class PageDetection {
  const PageDetection(this.quad, this.score, this.candidates);

  /// The page outline in frame pixels, or null when no outline scored well.
  final Quad? quad;
  final double score;

  /// How many candidate outlines were scored.
  final int candidates;
}

/// The long side, in pixels, of the frame [detectPage] works best on.
const detectionSide = 320;

const _thetaBins = 180; // 1 degree
const _voteSpread = 6; // degrees either side of an edge's own direction

/// Finds a sheet of paper in a small grey frame. Null when no clear page is
/// in view. [previous] (same pixel space) is the last frame's outline: an
/// outline near it is preferred, which keeps the live overlay steady.
/// [cb] and [cr] are optional chroma planes of the same size: paper and a
/// desk of the same brightness usually differ a little in colour (paper is
/// bluish), which is often the clearest sign of a white page's edge.
Quad? detectPage(
  Uint8List gray,
  int width,
  int height, {
  Uint8List? cb,
  Uint8List? cr,
  Quad? previous,
}) => detectPageDetailed(
  gray,
  width,
  height,
  cb: cb,
  cr: cr,
  previous: previous,
).quad;

PageDetection detectPageDetailed(
  Uint8List gray,
  int width,
  int height, {
  Uint8List? cb,
  Uint8List? cr,
  Quad? previous,
}) {
  final n = width * height;
  if (gray.length != n || width < 16 || height < 16) {
    return const PageDetection(null, 0, 0);
  }
  final chroma = [
    if (cb != null && cb.length == n) cb,
    if (cr != null && cr.length == n) cr,
  ];
  final edges = _EdgeMap.compute(gray, width, height, chroma);
  final lines = _houghLines(edges);
  final shortSide = math.min(width, height).toDouble();
  final frameArea = width * height.toDouble();

  final candidates = <Quad>[];
  // Pairs of roughly parallel lines far enough apart to be opposite sides.
  final pairs = <(int, int)>[];
  for (var i = 0; i < lines.length; i++) {
    for (var j = i + 1; j < lines.length; j++) {
      if (_angleGap(lines[i].theta, lines[j].theta) > 30) continue;
      final gap = _lineGap(lines[i], lines[j], width, height);
      if (gap < shortSide * 0.25) continue;
      pairs.add((i, j));
    }
  }
  for (var p = 0; p < pairs.length; p++) {
    for (var q = p + 1; q < pairs.length; q++) {
      final (a, b) = pairs[p];
      final (c, d) = pairs[q];
      if (a == c || a == d || b == c || b == d) continue;
      final across = _angleGap(
        _meanTheta(lines[a].theta, lines[b].theta),
        _meanTheta(lines[c].theta, lines[d].theta),
      );
      if (across < 50) continue;
      final corners = <Pt>[];
      for (final (u, v) in [(a, c), (c, b), (b, d), (d, a)]) {
        final pt = _intersect(lines[u], lines[v]);
        if (pt == null) break;
        corners.add(pt);
      }
      if (corners.length != 4) continue;
      final quad = _framedQuad(corners, width, height);
      if (quad != null) candidates.add(quad);
    }
  }
  final region = _regionQuad(gray, width, height);
  if (region != null) candidates.add(region);

  Quad? best;
  var bestScore = 0.0;
  for (final quad in candidates) {
    final area = quad.area / frameArea;
    if (area < 0.12 || area > 0.985) continue;
    final support = _support(edges, quad);
    if (support == null) continue;
    var score = support * (0.6 + 0.4 * math.sqrt(area));
    if (previous != null) {
      final drift = quad.driftFrom(previous, width, height);
      if (drift < 0.06) score *= 1.15 - drift * 2.5;
    }
    if (score > bestScore) {
      bestScore = score;
      best = quad;
    }
  }
  if (best == null || bestScore < 0.42) {
    return PageDetection(null, bestScore, candidates.length);
  }
  return PageDetection(_refine(edges, best), bestScore, candidates.length);
}

/// Sharpens [quad] (in [frame]'s pixels, usually scaled up from a
/// [detectPage] result on a smaller copy) by refitting each side to the
/// edges of [frame] within [band] px.
Quad refinePage(SmallFrame frame, Quad quad, {double band = 6}) {
  final edges = _EdgeMap.compute(frame.luma, frame.width, frame.height, [
    frame.cb,
    frame.cr,
  ]);
  var out = quad;
  for (final b in [band, band / 3]) {
    out = _refine(edges, out, band: b);
  }
  return out;
}

// ---------------------------------------------------------------- edges ---

class _EdgeMap {
  _EdgeMap(
    this.width,
    this.height,
    this.gx,
    this.gy,
    this.mag,
    this.edge,
    this.low,
  );

  final int width;
  final int height;
  final Int16List gx;
  final Int16List gy;
  final Uint16List mag; // |gx| + |gy|
  final Uint8List edge; // thinned edge pixels
  final int low; // weakest gradient that counts as an edge

  /// Gradient units after each channel is scaled to its own noise: a
  /// pixel counts as an edge at [_unit], twice its channel's median
  /// gradient (the median is mostly sensor noise and paper texture, not the
  /// keyboard or table edges that would hide a faint page edge).
  static const _unit = 64;

  static _EdgeMap compute(
    Uint8List gray,
    int w,
    int h, [
    List<Uint8List> chroma = const [],
  ]) {
    final n = w * h;
    final gx = Int16List(n), gy = Int16List(n);
    final mag = Uint16List(n);
    final channels = [gray, ...chroma];
    final sxs = Int16List(n), sys = Int16List(n);
    final histogram = Int32List(2048);
    for (var c = 0; c < channels.length; c++) {
      final ch = _blur3(channels[c], w, h);
      histogram.fillRange(0, 2048, 0);
      var counted = 0;
      for (var y = 1; y < h - 1; y++) {
        for (var x = 1; x < w - 1; x++) {
          final i = y * w + x;
          final a = ch[i - w - 1], b = ch[i - w], cc = ch[i - w + 1];
          final d = ch[i - 1], f = ch[i + 1];
          final g = ch[i + w - 1], hh = ch[i + w], k = ch[i + w + 1];
          final sx = (cc + 2 * f + k) - (a + 2 * d + g);
          final sy = (g + 2 * hh + k) - (a + 2 * b + cc);
          sxs[i] = sx;
          sys[i] = sy;
          histogram[math.min(sx.abs() + sy.abs(), 2047)]++;
          counted++;
        }
      }
      var seen = 0, median = 0;
      for (var m = 0; m < 2048; m++) {
        seen += histogram[m];
        if (seen >= counted * 0.5) {
          median = m;
          break;
        }
      }
      // Floors keep flat frames quiet: luma noise below 4 levels and chroma
      // below 2 is JPEG and rounding, not edges.
      final noise = math.max(c == 0 ? 8 : 4, median * 2);
      final scale = _unit / noise;
      for (var y = 1; y < h - 1; y++) {
        for (var x = 1; x < w - 1; x++) {
          final i = y * w + x;
          final m = ((sxs[i].abs() + sys[i].abs()) * scale).round();
          if (c > 0 && m <= mag[i]) continue;
          gx[i] = (sxs[i] * scale).round().clamp(-32767, 32767);
          gy[i] = (sys[i] * scale).round().clamp(-32767, 32767);
          mag[i] = math.min(m, 65535);
        }
      }
    }
    const low = _unit;
    final edge = Uint8List(n);
    for (var y = 2; y < h - 2; y++) {
      for (var x = 2; x < w - 2; x++) {
        final i = y * w + x;
        final m = mag[i];
        if (m < low) continue;
        final ax = gx[i].abs(), ay = gy[i].abs();
        int n1, n2;
        if (ay * 5 < ax * 2) {
          n1 = i - 1;
          n2 = i + 1;
        } else if (ax * 5 < ay * 2) {
          n1 = i - w;
          n2 = i + w;
        } else if ((gx[i] > 0) == (gy[i] > 0)) {
          n1 = i - w - 1;
          n2 = i + w + 1;
        } else {
          n1 = i - w + 1;
          n2 = i + w - 1;
        }
        if (m >= mag[n1] && m > mag[n2]) edge[i] = 1;
      }
    }
    return _EdgeMap(w, h, gx, gy, mag, edge, low);
  }
}

Uint8List _blur3(Uint8List src, int w, int h) {
  final tmp = Uint8List(src.length), out = Uint8List(src.length);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      final l = src[row + (x > 0 ? x - 1 : x)];
      final r = src[row + (x < w - 1 ? x + 1 : x)];
      tmp[row + x] = (l + 2 * src[row + x] + r) >> 2;
    }
  }
  for (var y = 0; y < h; y++) {
    final up = (y > 0 ? y - 1 : y) * w, down = (y < h - 1 ? y + 1 : y) * w;
    final row = y * w;
    for (var x = 0; x < w; x++) {
      out[row + x] = (tmp[up + x] + 2 * tmp[row + x] + tmp[down + x]) >> 2;
    }
  }
  return out;
}

// ---------------------------------------------------------------- lines ---

/// A line x·cos(theta) + y·sin(theta) = rho, theta in degrees 0..179.
class _Line {
  const _Line(this.theta, this.rho, this.votes);
  final double theta;
  final double rho;
  final int votes;

  double get _rad => theta * math.pi / 180;
  double get cosT => math.cos(_rad);
  double get sinT => math.sin(_rad);
}

final _cos = Float64List.fromList(
  List.generate(_thetaBins, (t) => math.cos(t * math.pi / _thetaBins)),
);
final _sin = Float64List.fromList(
  List.generate(_thetaBins, (t) => math.sin(t * math.pi / _thetaBins)),
);

List<_Line> _houghLines(_EdgeMap e) {
  final w = e.width, h = e.height;
  final diag = math.sqrt(w * w + h * h).ceil();
  final rhoBins = 2 * diag + 1;
  final acc = Int32List(_thetaBins * rhoBins);
  for (var y = 2; y < h - 2; y++) {
    for (var x = 2; x < w - 2; x++) {
      final i = y * w + x;
      if (e.edge[i] == 0) continue;
      // The line runs across the gradient: its normal is the gradient.
      var deg = (math.atan2(e.gy[i], e.gx[i]) * 180 / math.pi).round();
      if (deg < 0) deg += 180;
      if (deg >= 180) deg -= 180;
      for (var d = -_voteSpread; d <= _voteSpread; d++) {
        var t = deg + d;
        if (t < 0) t += _thetaBins;
        if (t >= _thetaBins) t -= _thetaBins;
        final rho = (x * _cos[t] + y * _sin[t]).round() + diag;
        acc[t * rhoBins + rho]++;
      }
    }
  }
  // Peaks: local maxima over ±4° and ±4 px (theta wraps with rho mirrored).
  final minVotes = math.max(10, (math.min(w, h) * 0.15).round());
  final peaks = <_Line>[];
  for (var t = 0; t < _thetaBins; t++) {
    for (var r = 0; r < rhoBins; r++) {
      final v = acc[t * rhoBins + r];
      if (v < minVotes) continue;
      var isPeak = true;
      for (var dt = -4; dt <= 4 && isPeak; dt++) {
        var tt = t + dt, rr = r;
        if (tt < 0) {
          tt += _thetaBins;
          rr = 2 * diag - r;
        } else if (tt >= _thetaBins) {
          tt -= _thetaBins;
          rr = 2 * diag - r;
        }
        for (var dr = -4; dr <= 4; dr++) {
          final r2 = rr + dr;
          if (r2 < 0 || r2 >= rhoBins || (dt == 0 && dr == 0)) continue;
          final o = acc[tt * rhoBins + r2];
          if (o > v || (o == v && (dt < 0 || (dt == 0 && dr < 0)))) {
            isPeak = false;
            break;
          }
        }
      }
      if (isPeak) peaks.add(_Line(t.toDouble(), (r - diag).toDouble(), v));
    }
  }
  peaks.sort((a, b) => b.votes.compareTo(a.votes));
  // Refit each peak to its own edge pixels (1-degree bins rarely hit a
  // slightly tilted page side exactly), then drop near-duplicates.
  final lines = <_Line>[];
  for (final peak in peaks.take(30)) {
    var line = peak;
    for (var pass = 0; pass < 2; pass++) {
      line = _refit(e, line, pass == 0 ? 2.5 : 1.5) ?? line;
    }
    final dup = lines.any(
      (l) =>
          _angleGap(l.theta, line.theta) < 2 &&
          (_signedRho(l, line.theta) - line.rho).abs() < 3,
    );
    if (!dup) lines.add(line);
    if (lines.length == 24) break;
  }
  return lines;
}

/// [l]'s rho expressed for a normal at [theta] (theta wraps at 180 with rho
/// mirrored).
double _signedRho(_Line l, double theta) =>
    (l.theta - theta).abs() > 90 ? -l.rho : l.rho;

/// Total least squares fit of the edge pixels within [band] px of [line]
/// whose gradient is square to it.
_Line? _refit(_EdgeMap e, _Line line, double band) {
  final c = line.cosT, s = line.sinT;
  var sw = 0.0, sx = 0.0, sy = 0.0;
  final xs = <double>[], ys = <double>[], ws = <double>[];
  // Walk along the line across the frame.
  final w = e.width, h = e.height;
  final steps = (w + h) * 2;
  final x0 = c * line.rho, y0 = s * line.rho; // foot of the normal
  final dx = -s, dy = c;
  final reach = math.sqrt(w * w + h * h);
  for (var k = 0; k <= steps; k++) {
    final t = -reach + 2 * reach * k / steps;
    final px = x0 + dx * t, py = y0 + dy * t;
    if (px < 2 || py < 2 || px >= w - 2 || py >= h - 2) continue;
    for (var o = -band; o <= band; o += 1) {
      final x = (px + c * o).round(), y = (py + s * o).round();
      if (x < 2 || y < 2 || x >= w - 2 || y >= h - 2) continue;
      final i = y * w + x;
      if (e.edge[i] == 0) continue;
      final m = e.mag[i];
      if ((e.gx[i] * c + e.gy[i] * s).abs() < 0.8 * m) continue;
      xs.add(x.toDouble());
      ys.add(y.toDouble());
      ws.add(m.toDouble());
      sw += m;
      sx += m * x;
      sy += m * y;
    }
  }
  if (xs.length < 8) return null;
  final mx = sx / sw, my = sy / sw;
  var cxx = 0.0, cyy = 0.0, cxy = 0.0;
  for (var i = 0; i < xs.length; i++) {
    final ddx = xs[i] - mx, ddy = ys[i] - my;
    cxx += ws[i] * ddx * ddx;
    cyy += ws[i] * ddy * ddy;
    cxy += ws[i] * ddx * ddy;
  }
  // The normal is the eigenvector of the smaller eigenvalue.
  final angle = 0.5 * math.atan2(2 * cxy, cxx - cyy); // direction of spread
  final nAngle = angle + math.pi / 2;
  var nx = math.cos(nAngle), ny = math.sin(nAngle);
  if (nx * c + ny * s < 0) {
    nx = -nx;
    ny = -ny;
  }
  var theta = math.atan2(ny, nx) * 180 / math.pi;
  var rho = mx * nx + my * ny;
  if (theta < 0) {
    theta += 180;
    rho = -rho;
  }
  if (theta >= 180) {
    theta -= 180;
    rho = -rho;
  }
  if (_angleGap(theta, line.theta) > 4) return null;
  return _Line(theta, rho, line.votes);
}

double _angleGap(double a, double b) {
  final d = (a - b).abs() % 180;
  return d > 90 ? 180 - d : d;
}

double _meanTheta(double a, double b) {
  if ((a - b).abs() > 90) {
    final m = (a + b + 180) / 2;
    return m >= 180 ? m - 180 : m;
  }
  return (a + b) / 2;
}

/// The distance between two near-parallel lines, measured at the frame's
/// centre along the first line's normal.
double _lineGap(_Line a, _Line b, int w, int h) {
  final cx = w / 2, cy = h / 2;
  final da = cx * a.cosT + cy * a.sinT - a.rho;
  final db = cx * b.cosT + cy * b.sinT - b.rho;
  // Signed distances of the centre; opposite sides are on opposite sides.
  final sameDir = a.cosT * b.cosT + a.sinT * b.sinT >= 0;
  return (da - (sameDir ? db : -db)).abs();
}

Pt? _intersect(_Line a, _Line b) {
  final det = a.cosT * b.sinT - a.sinT * b.cosT;
  if (det.abs() < 1e-6) return null;
  return Pt(
    (a.rho * b.sinT - b.rho * a.sinT) / det,
    (b.rho * a.cosT - a.rho * b.cosT) / det,
  );
}

/// Orders the corners and keeps outlines whose corners are in (or barely
/// outside) the frame, clamped into it.
Quad? _framedQuad(List<Pt> corners, int w, int h) {
  final mx = w * 0.04, my = h * 0.04;
  for (final p in corners) {
    if (p.x < -mx || p.y < -my || p.x > w - 1 + mx || p.y > h - 1 + my) {
      return null;
    }
  }
  final clamped = [
    for (final p in corners)
      Pt(p.x.clamp(0, w - 1).toDouble(), p.y.clamp(0, h - 1).toDouble()),
  ];
  final quad = orderCorners(clamped);
  return quad.isConvex ? quad : null;
}

// -------------------------------------------------------------- scoring ---

/// How well an outline sits on edges. Per side: the share of points with a
/// thin edge within 2 px whose gradient is square to the side, counted net
/// of the points whose step goes the other way (a page side steps one way
/// all along; keyboard keys, text and grid lines step both ways), and cut
/// when the support stops short of a corner. Null when a side has too
/// little support. The result is the mean side support, pulled down by the
/// weakest side.
double? _support(_EdgeMap e, Quad quad) {
  final pts = quad.points;
  final cx = (pts[0].x + pts[1].x + pts[2].x + pts[3].x) / 4;
  final cy = (pts[0].y + pts[1].y + pts[2].y + pts[3].y) / 4;
  var total = 0.0, weakest = 1.0;
  for (var s = 0; s < 4; s++) {
    final a = pts[s], b = pts[(s + 1) % 4];
    final len = a.distanceTo(b);
    if (len < 8) return null;
    var nx = -(b.y - a.y) / len, ny = (b.x - a.x) / len;
    // Point the normal at the outline's centre.
    final mx = (a.x + b.x) / 2, my = (a.y + b.y) / 2;
    if ((cx - mx) * nx + (cy - my) * ny < 0) {
      nx = -nx;
      ny = -ny;
    }
    final steps = len.floor();
    // Skip the very ends: corners are often rounded, shadowed or cut off.
    final from = (steps * 0.04).floor(), to = steps - from;
    // Signs along the side: +1 brighter (or bluer...) inside, -1 the other
    // way, 0 no edge.
    final signs = Int8List(to - from + 1);
    for (var k = from; k <= to; k++) {
      final t = k / steps;
      final px = a.x + (b.x - a.x) * t, py = a.y + (b.y - a.y) * t;
      var bestMag = 0, bestI = -1;
      for (final o in const [0.0, -1.0, 1.0, -2.0, 2.0]) {
        final x = (px + nx * o).round(), y = (py + ny * o).round();
        if (x < 1 || y < 1 || x >= e.width - 1 || y >= e.height - 1) continue;
        final i = y * e.width + x;
        if (e.edge[i] == 0) continue;
        final m = e.mag[i];
        if (m <= bestMag) continue;
        final dot = (e.gx[i] * nx + e.gy[i] * ny) / m; // L1 norm: ~cos
        if (dot.abs() < 0.7) continue;
        bestMag = m;
        bestI = i;
      }
      if (bestI < 0) continue;
      signs[k - from] = e.gx[bestI] * nx + e.gy[bestI] * ny > 0 ? 1 : -1;
    }
    var sum = 0;
    for (final v in signs) {
      sum += v;
    }
    final major = sum >= 0 ? 1 : -1;
    double netOf(int start, int end) {
      var n = 0;
      for (var k = start; k < end; k++) {
        n += signs[k] * major;
      }
      return end > start ? math.max(0, n) / (end - start) : 0;
    }

    final count = signs.length;
    final net = netOf(0, count);
    // Both ends must be edge too: a side that stops short of a corner means
    // the corner is not the page's (a desk edge crossing the sides, say).
    final window = math.max(3, (count * 0.07).round());
    double hitsOf(int start, int end) {
      var n = 0;
      for (var k = start; k < end; k++) {
        n += signs[k].abs();
      }
      return n / (end - start);
    }

    // Corners are busy (tabs, covers, shadows), so the ends count any edge
    // along the side, whichever way it steps; a bare desk has none.
    final ends = math.min(hitsOf(0, window), hitsOf(count - window, count));
    final side = net * math.min(1.0, 0.5 + ends);
    if (side < 0.25) return null;
    total += side;
    weakest = math.min(weakest, side);
  }
  return (total / 4) * (0.5 + 0.5 * weakest);
}

// ------------------------------------------------------------ refinement ---

/// Refits each side to the edge pixels near it (weighted least squares on
/// the normal offset), then rebuilds the corners from the fitted lines.
Quad _refine(_EdgeMap e, Quad quad, {double band = 2}) {
  final pts = quad.points;
  final fitted = <_Line>[];
  for (var s = 0; s < 4; s++) {
    final a = pts[s], b = pts[(s + 1) % 4];
    final len = a.distanceTo(b);
    final dx = (b.x - a.x) / len, dy = (b.y - a.y) / len;
    final nx = -dy, ny = dx;
    // Fit offset(t) = c0 + c1·t over the side, t along the side.
    var sw = 0.0, st = 0.0, so = 0.0, stt = 0.0, sto = 0.0;
    final steps = len.floor();
    final from = (steps * 0.08).floor(), to = steps - from;
    for (var k = from; k <= to; k++) {
      final t = k.toDouble();
      final px = a.x + dx * t, py = a.y + dy * t;
      for (var o = -band; o <= band; o += 0.5) {
        final x = (px + nx * o).round(), y = (py + ny * o).round();
        if (x < 1 || y < 1 || x >= e.width - 1 || y >= e.height - 1) continue;
        final i = y * e.width + x;
        final m = e.mag[i];
        if (e.edge[i] == 0 || m < e.low) continue;
        if ((e.gx[i] * nx + e.gy[i] * ny).abs() < 0.75 * m) continue;
        final off = (x - a.x) * nx + (y - a.y) * ny;
        final wgt = m.toDouble();
        sw += wgt;
        st += wgt * t;
        so += wgt * off;
        stt += wgt * t * t;
        sto += wgt * t * off;
      }
    }
    final det = sw * stt - st * st;
    if (sw < 1 || det.abs() < 1e-9) {
      fitted.add(_lineThrough(a, b));
      continue;
    }
    final c1 = (sw * sto - st * so) / det;
    final c0 = (so - c1 * st) / sw;
    if (c0.abs() > band + 1 || (c0 + c1 * len).abs() > band + 1) {
      fitted.add(_lineThrough(a, b));
      continue;
    }
    final a2 = Pt(a.x + nx * c0, a.y + ny * c0);
    final b2 = Pt(b.x + nx * (c0 + c1 * len), b.y + ny * (c0 + c1 * len));
    fitted.add(_lineThrough(a2, b2));
  }
  final corners = <Pt>[];
  for (var s = 0; s < 4; s++) {
    final p = _intersect(fitted[(s + 3) % 4], fitted[s]);
    if (p == null || p.distanceTo(pts[s]) > 2 * band + 1) return quad;
    corners.add(
      Pt(
        p.x.clamp(0, e.width - 1).toDouble(),
        p.y.clamp(0, e.height - 1).toDouble(),
      ),
    );
  }
  final out = Quad(corners[0], corners[1], corners[2], corners[3]);
  return out.isConvex ? out : quad;
}

_Line _lineThrough(Pt a, Pt b) {
  final len = a.distanceTo(b);
  final nx = -(b.y - a.y) / len, ny = (b.x - a.x) / len;
  var theta = math.atan2(ny, nx) * 180 / math.pi;
  var rho = a.x * nx + a.y * ny;
  if (theta < 0) {
    theta += 180;
    rho = -rho;
  }
  if (theta >= 180) {
    theta -= 180;
    rho = -rho;
  }
  return _Line(theta, rho, 0);
}

// ---------------------------------------------------------- bright region ---

/// The largest bright region after Otsu's threshold, by its four extreme
/// corners: the old detector, now one candidate among the line outlines.
/// Skipped when the region reaches the frame's edge (that is a desk).
Quad? _regionQuad(Uint8List gray, int width, int height) {
  final threshold = otsuThreshold(gray);
  final labels = Int32List(gray.length);
  final stack = <int>[];
  var bestLabel = 0, bestSize = 0, label = 0;
  var bestTouches = false;
  for (var start = 0; start < gray.length; start++) {
    if (labels[start] != 0 || gray[start] <= threshold) continue;
    label++;
    var size = 0;
    var touches = false;
    stack.add(start);
    labels[start] = label;
    while (stack.isNotEmpty) {
      final i = stack.removeLast();
      size++;
      final x = i % width, y = i ~/ width;
      if (x == 0 || y == 0 || x == width - 1 || y == height - 1) {
        touches = true;
      }
      if (x > 0) _grow(i - 1, gray, labels, threshold, label, stack);
      if (x < width - 1) _grow(i + 1, gray, labels, threshold, label, stack);
      if (y > 0) _grow(i - width, gray, labels, threshold, label, stack);
      if (y < height - 1) {
        _grow(i + width, gray, labels, threshold, label, stack);
      }
    }
    if (size > bestSize) {
      bestSize = size;
      bestLabel = label;
      bestTouches = touches;
    }
  }
  if (bestTouches || bestSize < gray.length * 0.12) return null;
  Pt? tl, tr, br, bl;
  double minSum = double.infinity, maxSum = -double.infinity;
  double minDiff = double.infinity, maxDiff = -double.infinity;
  for (var i = 0; i < labels.length; i++) {
    if (labels[i] != bestLabel) continue;
    final x = (i % width).toDouble(), y = (i ~/ width).toDouble();
    final sum = x + y, diff = x - y;
    if (sum < minSum) {
      minSum = sum;
      tl = Pt(x, y);
    }
    if (sum > maxSum) {
      maxSum = sum;
      br = Pt(x, y);
    }
    if (diff > maxDiff) {
      maxDiff = diff;
      tr = Pt(x, y);
    }
    if (diff < minDiff) {
      minDiff = diff;
      bl = Pt(x, y);
    }
  }
  final quad = Quad(tl!, tr!, br!, bl!);
  if (!quad.isConvex) return null;
  final fill = bestSize / quad.area;
  if (fill < 0.85 || fill > 1.15) return null;
  return quad;
}

void _grow(
  int n,
  Uint8List gray,
  Int32List labels,
  int threshold,
  int label,
  List<int> stack,
) {
  if (labels[n] == 0 && gray[n] > threshold) {
    labels[n] = label;
    stack.add(n);
  }
}
