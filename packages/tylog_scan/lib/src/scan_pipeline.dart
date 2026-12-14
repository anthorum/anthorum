import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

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
  final (gray, w, h, scale) = grayPreview(
    photo.bytes,
    photo.width,
    photo.height,
  );
  final quad = detectPage(gray, w, h);
  if (quad == null) return (Quad.frame(photo.width, photo.height), false);
  return (quad.scale(scale), true);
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
  return ScanResult(
    original: original,
    page: encodeJpeg(flattenPage(photo, detected)),
    quad: detected,
    found: found,
  );
}
