import 'dart:math' as math;
import 'dart:typed_data';

import 'page_geometry.dart';

/// A tiny flattened copy of the page inside [quad] (12 x 16 grey cells of
/// its inner part, zero mean, unit length): the same sheet seen from
/// another angle gives nearly the same signature, another sheet does not.
/// The outer margin is left out: page edges, binding and shadows look alike
/// on every sheet.
Float32List pageSignature(Uint8List gray, int width, int height, Quad quad) {
  const cols = 12, rows = 16, inset = 0.1;
  final h = homography(Quad.frame(2, 2), quad); // unit page -> frame
  final out = Float32List(cols * rows);
  var mean = 0.0;
  for (var y = 0; y < rows; y++) {
    for (var x = 0; x < cols; x++) {
      // Average a 3x3 grid of samples inside the cell.
      var sum = 0;
      for (var sy = 0; sy < 3; sy++) {
        for (var sx = 0; sx < 3; sx++) {
          final u = inset + (1 - 2 * inset) * (x + (sx + 0.5) / 3) / cols;
          final v = inset + (1 - 2 * inset) * (y + (sy + 0.5) / 3) / rows;
          final p = applyHomography(h, Pt(u, v));
          final px = p.x.round().clamp(0, width - 1);
          final py = p.y.round().clamp(0, height - 1);
          sum += gray[py * width + px];
        }
      }
      final value = sum / 9;
      out[y * cols + x] = value;
      mean += value;
    }
  }
  mean /= out.length;
  var norm = 0.0;
  for (var i = 0; i < out.length; i++) {
    out[i] -= mean;
    norm += out[i] * out[i];
  }
  norm = math.sqrt(norm);
  // A blank page has no pattern: it stays all zeros.
  if (norm < 1e-6) return out;
  for (var i = 0; i < out.length; i++) {
    out[i] /= norm;
  }
  return out;
}

/// Correlation of two signatures, -1..1 (1: same page).
double signatureMatch(Float32List a, Float32List b) {
  if (a.length != b.length) return 0;
  var dot = 0.0;
  for (var i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
  }
  return dot;
}

/// The live outline's state on the Scan screen: smooths the outline the
/// screen draws, says when it has held still long enough to take the page,
/// and keeps a page that was just taken from being taken again.
///
/// Outlines are frame-relative (0..1 on both axes).
class AutoCapture {
  /// Frames in a row whose outline moves less than [steadyDrift] before the
  /// page is taken: about half a second at the camera's frame rate. Loose
  /// enough for a hand-held phone.
  static const steadyFrames = 3;
  static const steadyDrift = 0.025;

  /// Frames without a page before the outline goes, so one blurry frame
  /// does not make it flicker.
  static const keepMissed = 2;

  /// After a page is taken, auto capture waits for a different page: its
  /// [pageSignature] must match the taken one less than this. Where frames
  /// carry no signature, the page must be out of view for [goneFrames].
  static const samePage = 0.5;
  static const goneFrames = 20;

  /// Frames in a row that must all look like a different sheet before auto
  /// capture re-arms: one jumpy frame (a half-found outline) reads as a
  /// different page and must not count.
  static const differentFrames = 4;

  /// Forms of one layout (loan forms: same print, other handwriting) give
  /// nearly the same signature, so changing sheets is also seen as the
  /// page leaving the view for [swapFrames] in a row (a hand over it, a
  /// sheet turned) or its outline moving away from where it was taken
  /// ([movedDrift]) for [differentFrames] in a row.
  static const swapFrames = 5;
  static const movedDrift = 0.08;

  Quad? _shown;
  Quad? _previous;
  Float32List? _signature;
  Float32List? _taken;
  Quad? _takenOutline;
  int _moved = 0;
  int _steady = 0;
  int _missed = 0;
  int _different = 0;
  bool _armed = true;

  /// The outline to draw.
  Quad? get shown => _shown;

  /// The last raw outline (for the detector's `previous`).
  Quad? get previous => _previous;

  /// Whether auto capture may take the next steady page.
  bool get armed => _armed;

  /// Feeds one frame's outline (null: no page) and, when known, the page's
  /// [signature]. True when the page should be taken now.
  bool add(Quad? outline, {Float32List? signature}) {
    if (outline == null) {
      _steady = 0;
      _missed++;
      if (_missed > keepMissed) {
        _previous = null;
        _shown = null;
      }
      if (_missed >= (_taken == null ? goneFrames : swapFrames)) {
        _armed = true;
        _taken = null;
      }
      return false;
    }
    _missed = 0;
    if (signature != null) _signature = signature;
    final taken = _taken;
    if (!_armed && taken != null && signature != null) {
      _different = signatureMatch(taken, signature) < samePage
          ? _different + 1
          : 0;
      if (_different >= differentFrames) _armed = true;
    }
    final takenOutline = _takenOutline;
    if (!_armed && takenOutline != null) {
      _moved = outline.driftFrom(takenOutline, 1, 1) > movedDrift
          ? _moved + 1
          : 0;
      if (_moved >= differentFrames) {
        _armed = true;
        _taken = null;
      }
    }
    // Checked again at the moment of taking: the frame itself must not be
    // the sheet just taken.
    final sameAsTaken =
        _taken != null &&
        taken != null &&
        signature != null &&
        signatureMatch(taken, signature) >= samePage;
    final drift = _previous == null ? 1.0 : outline.driftFrom(_previous!, 1, 1);
    _steady = drift < steadyDrift ? _steady + 1 : 0;
    _previous = outline;
    // Small moves are smoothed (no jitter); a big move jumps at once.
    final shown = _shown;
    _shown = shown == null || drift > 0.05 ? outline : _blend(shown, outline);
    return _armed && !sameAsTaken && _steady >= steadyFrames;
  }

  /// A page was taken (by auto capture or the shutter): hold auto capture
  /// until a different page is in view.
  void taken() {
    final signature = _signature;
    // A blank signature can't tell pages apart: fall back to "out of view".
    _taken = signature != null && signature.any((v) => v != 0)
        ? signature
        : null;
    _takenOutline = _previous;
    _armed = false;
    _steady = 0;
    _missed = 0;
    _different = 0;
    _moved = 0;
  }

  static Quad _blend(Quad a, Quad b) {
    Pt mix(Pt p, Pt q) => Pt((p.x + q.x) / 2, (p.y + q.y) / 2);
    return Quad(
      mix(a.tl, b.tl),
      mix(a.tr, b.tr),
      mix(a.br, b.br),
      mix(a.bl, b.bl),
    );
  }
}
