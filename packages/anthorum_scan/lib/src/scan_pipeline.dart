import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'page_detect.dart';
import 'page_filter.dart';
import 'page_geometry.dart';

/// A decoded photo, upright (EXIF orientation applied), as RGBA.
class RgbaImage {
  const RgbaImage(this.bytes, this.width, this.height);
  final Uint8List bytes;
  final int width;
  final int height;
}

RgbaImage decodePhoto(Uint8List encoded) {
  final decoded = img.decodeImage(encoded);
  if (decoded == null) throw const FormatException('not an image');
  final upright = img.bakeOrientation(decoded);
  return RgbaImage(
    Uint8List.fromList(upright.getBytes(order: img.ChannelOrder.rgba)),
    upright.width,
    upright.height,
  );
}

Uint8List encodeJpeg(RgbaImage image, {int quality = 90}) => img.encodeJpg(
  img.Image.fromBytes(
    width: image.width,
    height: image.height,
    bytes: image.bytes.buffer,
    numChannels: 4,
    order: img.ChannelOrder.rgba,
  ),
  quality: quality,
);

/// Finds the page in a full-size photo; the whole frame when none is clear.
/// The second value says whether a page was found.
///
/// [hint] is the live view's outline just before the photo, frame-relative
/// (0..1), with [hintAspect] the live frame's width / height. The live view
/// had several frames to find the page; the photo has one. The hint joins
/// the search as a candidate; when the photo's own best outline lies
/// elsewhere it must score clearly better, and when the photo finds
/// nothing the hint is used.
(Quad, bool) findPage(RgbaImage photo, {Quad? hint, double? hintAspect}) {
  final (small, scale) = smallFrame(
    photo.bytes,
    photo.width,
    photo.height,
    longSide: detectionSide,
  );
  final w = small.width, h = small.height;
  // A hint only applies when the live frame shows the same picture.
  final usable =
      hint != null &&
      (hintAspect == null ||
          ((photo.width / photo.height) / hintAspect - 1).abs() < 0.03);
  final hinted = usable ? hint.scaleXY(w.toDouble(), h.toDouble()) : null;
  double score(Quad q) =>
      outlineScore(small.luma, w, h, q, cb: small.cb, cr: small.cr);

  // The photo at two sizes (a faint edge can show at one and not the other),
  // keeping the better outline.
  Quad? quad;
  var best = 0.0;
  for (final side in const [detectionSide, detectionSide * 9 ~/ 10]) {
    final (frame, frameScale) = side == detectionSide
        ? (small, scale)
        : smallFrame(photo.bytes, photo.width, photo.height, longSide: side);
    final k = frameScale / scale; // frame pixels -> small pixels
    final found = detectPage(
      frame.luma,
      frame.width,
      frame.height,
      cb: frame.cb,
      cr: frame.cr,
      previous: hinted?.scale(1 / k),
    )?.scale(k);
    if (found == null) continue;
    final s = score(found);
    if (s > best) {
      best = s;
      quad = found;
    }
  }
  if (hinted != null) {
    final hintScore = score(hinted);
    final agrees = quad != null && quad.driftFrom(hinted, w, h) < 0.03;
    if (quad == null || (!agrees && best < hintScore + 0.1)) {
      quad = hinted;
    }
  }
  if (quad == null) return (Quad.frame(photo.width, photo.height), false);
  // Sharpen the corners on a 3x larger copy, then scale to the photo.
  final (large, largeScale) = smallFrame(
    photo.bytes,
    photo.width,
    photo.height,
    longSide: detectionSide * 3,
  );
  final refined = refinePage(large, quad.scale(scale / largeScale));
  return (refined.scale(largeScale), true);
}

/// The flat colour page inside [quad], its long side at most [maxSide] px.
RgbaImage flattenPage(RgbaImage photo, Quad quad, {int maxSide = 3000}) {
  final (fw, fh) = quad.flatSize;
  final shrink = math.min(1.0, maxSide / math.max(fw, fh));
  final ow = math.max(1, (fw * shrink).round()),
      oh = math.max(1, (fh * shrink).round());
  return RgbaImage(
    warpPage(
      photo.bytes,
      photo.width,
      photo.height,
      quad,
      outWidth: ow,
      outHeight: oh,
    ),
    ow,
    oh,
  );
}

/// The black-and-white view of a page (for the screen and print).
RgbaImage filteredPage(RgbaImage page, ViewFilter filter) => RgbaImage(
  applyViewFilter(page.bytes, page.width, page.height, filter),
  page.width,
  page.height,
);

/// What the Scan screen saves: the photo as taken and the flat page.
class ScanResult {
  const ScanResult({
    required this.original,
    required this.page,
    required this.quad,
    required this.found,
  });
  final Uint8List original;
  final Uint8List page;
  final Quad quad;
  final bool found;
}

/// One photo to a scan: detect (or use the reviewer's [quad]), flatten,
/// encode. Heavy: run it off the UI isolate.
ScanResult processPhoto(Uint8List original, {Quad? quad}) {
  final photo = decodePhoto(original);
  final (detected, found) = quad == null ? findPage(photo) : (quad, true);
  return scanFromDecoded(original, photo, detected, found: found);
}

/// [processPhoto] for a photo already decoded (upright, as [original]
/// shows): flatten and encode only. The phone decodes the photo once, on
/// the platform, and reuses it here: decoding a 2160p JPEG in Dart took
/// seconds on the P30.
ScanResult scanFromDecoded(
  Uint8List original,
  RgbaImage photo,
  Quad quad, {
  bool found = true,
}) => ScanResult(
  original: original,
  page: encodeJpeg(flattenPage(photo, quad)),
  quad: quad,
  found: found,
);
