import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:typst_flutter/src/document.dart';
import 'package:typst_flutter/src/exceptions.dart';
import 'package:typst_flutter/src/rust/api/typst.dart' as api;

/// Whether raw RGBA pixels contain content beyond white or transparent pixels.
bool svgRasterHasContent(Uint8List rgba, {int threshold = 12}) {
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    final alpha = rgba[i + 3];
    if (alpha > threshold &&
        (rgba[i] < 255 - threshold ||
            rgba[i + 1] < 255 - threshold ||
            rgba[i + 2] < 255 - threshold ||
            alpha < 255 - threshold)) {
      return true;
    }
  }
  return false;
}

/// flutter_svg refuses an SVG with more than 1000 `<use>` expansions, and
/// Typst draws every glyph as one, so a full text page fell back to a blurry
/// bitmap. Above that limit, replace each `<use>` of a single-path glyph
/// symbol with the path itself; anything else is left as is.
String inlineTypstGlyphUses(String svg, {int limit = 1000}) {
  if ('<use '.allMatches(svg).length <= limit) return svg;
  final glyphs = {
    for (final m in RegExp(
      r'<symbol id="([^"]+)"[^>]*>\s*<path d="([^"]*)"\s*/>\s*</symbol>',
    ).allMatches(svg))
      m[1]!: m[2]!,
  };
  final coordinate = RegExp(r'\s(x|y)="([^"]*)"');
  return svg.replaceAllMapped(RegExp(r'<use xlink:href="#([^"]+)"([^>]*?)/>'), (
    m,
  ) {
    final d = glyphs[m[1]];
    if (d == null) return m[0]!;
    var x = '0', y = '0';
    for (final c in coordinate.allMatches(m[2]!)) {
      if (c[1] == 'x') {
        x = c[2]!;
      } else {
        y = c[2]!;
      }
    }
    final rest = m[2]!.replaceAll(coordinate, '');
    return '<path d="$d" transform="translate($x $y)"$rest/>';
  });
}

/// A widget that renders a single page of an already-compiled Typst document.
///
/// Compilation is the caller's job — use [TypstDocumentViewer] for a widget
/// that owns a compiler.
class TypstView extends StatefulWidget {
  /// Creates a [TypstView] from an already-compiled [TypstDocument].
  const TypstView({
    required this.document,
    super.key,
    this.pageIndex = 0,
    this.pixelsPerPt = 2.0,
  });

  /// The compiled document to render.
  final TypstDocument document;

  /// The 0-based index of the page to render.
  final int pageIndex;

  /// Pixel density for raster rendering.
  final double pixelsPerPt;

  @override
  State<TypstView> createState() => _TypstViewState();
}

class _TypstViewState extends State<TypstView> {
  ui.Image? _image;
  String? _svgString;
  api.PageInfo? _pageInfo;
  final _svgContentCache = <int, bool>{};
  TypstDocument? _svgCacheDocument;

  bool _loading = true;
  TypstException? _error;

  /// Counts renders: only the newest one may change what is shown.
  int _generation = 0;

  bool _didInit = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didInit) {
      _didInit = true;
      unawaited(_prepareAndRender());
    }
  }

  @override
  void didUpdateWidget(TypstView old) {
    super.didUpdateWidget(old);
    if (widget.document != old.document ||
        widget.pageIndex != old.pageIndex ||
        widget.pixelsPerPt != old.pixelsPerPt) {
      unawaited(_prepareAndRender());
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _prepareAndRender() async {
    final generation = ++_generation;
    bool stale() => !mounted || generation != _generation;
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final doc = widget.document;

      if (widget.pageIndex >= doc.pageCount) {
        throw const TypstCompileException('Page index out of bounds');
      }

      final pageInfo = doc.pageInfo(widget.pageIndex);
      if (stale()) return;
      setState(() {
        _pageInfo = pageInfo;
      });

      if (!identical(_svgCacheDocument, doc)) {
        _svgCacheDocument = doc;
        _svgContentCache.clear();
      }

      String? svg;
      Object? fallbackReason;
      try {
        svg = inlineTypstGlyphUses(await doc.renderSvg(widget.pageIndex));
        if (stale()) return;
        if (!await _svgRendersNonBlank(svg)) {
          fallbackReason = 'SVG was blank or could not be decoded';
        }
      } on Object catch (e) {
        fallbackReason = e;
      }
      if (!mounted || stale()) return;
      if (fallbackReason == null) {
        setState(() {
          _svgString = svg;
          _image?.dispose();
          _image = null;
          _loading = false;
        });
      } else {
        debugPrint(
          'TypstView: SVG render failed; falling back to raster: '
          '$fallbackReason',
        );
        // Long text pages land here (flutter_svg refuses Typst's many glyph <use>s), so
        // render at screen density or the page is upscaled and blurry; cap the width at
        // 2400 px so a fixed A4 page on a phone does not cost 70 MB per page.
        final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
        final pixelsPerPt = math.min(
          widget.pixelsPerPt * dpr,
          math.max(widget.pixelsPerPt, 2400 / pageInfo.widthPt),
        );
        final result = await doc.renderRaster(
          pageIndex: widget.pageIndex,
          pixelsPerPt: pixelsPerPt,
        );
        final image = await result.toImage();
        if (stale()) {
          image.dispose();
          return;
        }
        setState(() {
          _image?.dispose();
          _image = image;
          _svgString = null;
          _loading = false;
        });
      }
    } on TypstException catch (e) {
      if (stale()) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    } on Object catch (e) {
      if (stale()) return;
      setState(() {
        _error = TypstRenderException(e.toString());
        _loading = false;
      });
    }
  }

  Future<bool> _svgRendersNonBlank(String svg) async {
    final cacheKey = svg.hashCode;
    final cached = _svgContentCache[cacheKey];
    if (cached != null) return cached;

    PictureInfo? info;
    ui.Picture? scaledPicture;
    ui.Image? image;
    var hasContent = false;
    try {
      info = await vg.loadPicture(SvgStringLoader(svg), context);
      if (info.size.isEmpty ||
          !info.size.width.isFinite ||
          !info.size.height.isFinite) {
        throw const FormatException('SVG has invalid dimensions');
      }

      final longestSide = math.max(info.size.width, info.size.height);
      final scale = math.min(1.0, 96 / longestSide);
      final width = math.min(96, math.max(1, (info.size.width * scale).ceil()));
      final height = math.min(
        96,
        math.max(1, (info.size.height * scale).ceil()),
      );
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder)
        ..scale(scale)
        ..drawPicture(info.picture);
      scaledPicture = recorder.endRecording();
      image = await scaledPicture.toImage(width, height);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      hasContent =
          data != null &&
          svgRasterHasContent(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          );
    } on Object {
      hasContent = false;
    } finally {
      image?.dispose();
      scaledPicture?.dispose();
      info?.picture.dispose();
    }

    if (_svgContentCache.length >= 100) _svgContentCache.clear();
    _svgContentCache[cacheKey] = hasContent;
    return hasContent;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _image == null && _svgString == null) {
      return _buildWrapper(
        child: const Center(child: CircularProgressIndicator()),
      );
    }

    final error = _error;
    if (error != null && _image == null && _svgString == null) {
      return _buildWrapper(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              error.toString(),
              style: const TextStyle(color: Colors.red),
            ),
          ),
        ),
      );
    }

    return _buildWrapper(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_svgString != null)
            SvgPicture.string(_svgString!, fit: BoxFit.contain)
          else if (_image != null)
            RawImage(image: _image, fit: BoxFit.contain),
          if (_loading)
            const Positioned(
              right: 8,
              bottom: 8,
              child: _SmallLoadingIndicator(),
            ),
          if (error != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                color: Colors.red.withValues(alpha: 0.9),
                padding: const EdgeInsets.all(8),
                child: Text(
                  error.toString(),
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildWrapper({required Widget child}) {
    if (_pageInfo != null) {
      return AspectRatio(
        aspectRatio: _pageInfo!.widthPt / _pageInfo!.heightPt,
        child: child,
      );
    }
    return SizedBox(height: 400, child: child);
  }
}

class _SmallLoadingIndicator extends StatelessWidget {
  const _SmallLoadingIndicator();
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(6),
    decoration: BoxDecoration(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(4),
    ),
    child: const SizedBox(
      width: 12,
      height: 12,
      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
    ),
  );
}
