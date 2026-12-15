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
(Quad, bool) findPage(RgbaImage photo) {
  final (small, scale) = smallFrame(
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
