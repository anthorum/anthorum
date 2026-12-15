import 'page_geometry.dart';

/// The live outline's state on the Scan screen: smooths the outline the
/// screen draws, says when it has held still long enough to take the page,
/// and keeps a page that was just taken from being taken again.
///
/// Outlines are frame-relative (0..1 on both axes).
class AutoCapture {
  /// Frames in a row whose outline moves less than [steadyDrift] before the
  /// page is taken: about half a second at the camera's frame rate.
  static const steadyFrames = 3;
  static const steadyDrift = 0.015;

  /// Frames without a page before the outline goes, so one blurry frame
  /// does not make it flicker.
  static const keepMissed = 2;

  /// How far a taken page must move before it counts as a new page.
  static const newPageDrift = 0.08;

  Quad? _shown;
  Quad? _previous;
  Quad? _taken;
  int _steady = 0;
  int _missed = 0;
  bool _armed = true;

  /// The outline to draw.
  Quad? get shown => _shown;

  /// The last raw outline (for the detector's `previous`).
  Quad? get previous => _previous;

  /// Whether auto capture may take the next steady page.
  bool get armed => _armed;

  /// Feeds one frame's outline (null: no page). True when the page should
  /// be taken now.
  bool add(Quad? outline) {
    if (outline == null) {
      _steady = 0;
      _missed++;
      if (_missed > keepMissed) {
        _previous = null;
        _shown = null;
        _armed = true; // the page left the view
      }
      return false;
    }
    _missed = 0;
    final taken = _taken;
    if (!_armed &&
        (taken == null || outline.driftFrom(taken, 1, 1) > newPageDrift)) {
      _armed = true;
    }
    final drift = _previous == null ? 1.0 : outline.driftFrom(_previous!, 1, 1);
    _steady = drift < steadyDrift ? _steady + 1 : 0;
    _previous = outline;
    // Small moves are smoothed (no jitter); a big move jumps at once.
    final shown = _shown;
    _shown = shown == null || drift > 0.05 ? outline : _blend(shown, outline);
    return _armed && _steady >= steadyFrames;
  }

  /// A page was taken (by auto capture or the shutter): hold auto capture
  /// until this page leaves the view or clearly moves.
  void taken() {
    _taken = _previous;
    _armed = false;
    _steady = 0;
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
