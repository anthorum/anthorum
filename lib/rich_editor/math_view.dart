import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typst_flutter/typst_flutter.dart';

import 'package:anthorum_ui/ds/constants.dart';
import 'math_syntax.dart';

/// A drawn formula: the SVG, its size, and how far its baseline is from its
/// top (null for a formula on a line of its own).
typedef MathPicture = ({
  String svg,
  double width,
  double height,
  double? baseline,
});

/// Draws formulas with the app's own Typst engine, so the editor shows what
/// the PDF prints. One engine draws them one after another; the newest
/// [_kept] pictures stay in memory.
class MathPainter {
  MathPainter();

  static MathPainter instance = MathPainter();

  static const _kept = 400;
  final _done = <String, MathPicture?>{};
  final _running = <String, Future<MathPicture?>>{};
  Future<TypstCompiler>? _compiler;

  /// Until when nothing is drawn after the engine did not start or hung.
  DateTime? _restUntil;
  static const _rest = Duration(seconds: 30);
  Future<void>? _last;

  final _toShow = <VoidCallback>[];
  Timer? _showTimer;
  static const _firstWait = Duration(milliseconds: 100);
  Duration _wait = _firstWait;

  /// Runs [show] for a drawn formula: at once when it was the last one, else
  /// together with others, because each time the text is laid out again.
  void showTogether(VoidCallback show) {
    _toShow.add(show);
    if (_running.isEmpty) {
      _wait = _firstWait;
      _showAll();
    } else {
      _showTimer ??= Timer(_wait, () {
        if (_wait < const Duration(seconds: 2)) _wait *= 2;
        _showAll();
      });
    }
  }

  void _showAll() {
    _showTimer?.cancel();
    _showTimer = null;
    final all = [..._toShow];
    _toShow.clear();
    for (final show in all) {
      show();
    }
  }

  static String _key(String source, String rules, double size, Color color) =>
      '$size ${color.toARGB32()} $rules\n$source';

  /// Whether the picture is there (it may be null: the formula has an error).
  bool isDone(String source, String rules, double size, Color color) =>
      _done.containsKey(_key(source, rules, size, color));

  MathPicture? done(String source, String rules, double size, Color color) =>
      _done[_key(source, rules, size, color)];

  Future<MathPicture?> draw(
    String source,
    String rules,
    double size,
    Color color,
  ) {
    final key = _key(source, rules, size, color);
    if (_done.containsKey(key)) return Future.value(_done[key]);
    if (_restUntil case final until? when DateTime.now().isBefore(until)) {
      return Future.value();
    }
    return _running[key] ??= () async {
      final before = _last;
      final turn = Completer<void>();
      _last = turn.future;
      if (before != null) await before;
      MathPicture? picture;
      var keep = true;
      try {
        picture = await compile(
          source,
          rules,
          size,
          color,
        ).timeout(const Duration(seconds: 20));
      } on _NoEngine catch (error) {
        keep = false;
        debugPrint('Formulas are not drawn: ${error.cause}');
      } on TimeoutException {
        keep = false;
        debugPrint('A formula took too long to draw');
      } on Object catch (error) {
        // The formula has an error, or this build has no Typst engine: the
        // editor shows its source instead.
        debugPrint('Formula not drawn: $error');
      } finally {
        turn.complete();
      }
      if (keep) {
        _done[key] = picture;
      } else {
        // Not the fault of the formula: a later look tries a new engine.
        _compiler = null;
        _restUntil = DateTime.now().add(_rest);
      }
      if (_done.length > _kept) _done.remove(_done.keys.first);
      unawaited(_running.remove(key));
      return picture;
    }();
  }

  /// The strut that finds the baseline on a second page: it stands on the
  /// baseline, so what the page is higher than the strut hangs below it.
  static const _strut = 2000.0;

  /// The Typst page that holds only this formula.
  static String page(String source, String rules, double size, Color color) {
    String hex(double channel) =>
        (channel * 255).round().toRadixString(16).padLeft(2, '0');
    final ink = '${hex(color.r)}${hex(color.g)}${hex(color.b)}';
    final page =
        '#set page(width: auto, height: auto, margin: 0pt, fill: none)\n'
        '#set text(size: ${size}pt, fill: rgb("#$ink"), '
        'top-edge: "bounds", bottom-edge: "bounds")\n'
        '$rules\n$source\n';
    // Without leading a formula in a line keeps its full height.
    return isDisplayMath(source)
        ? page
        : '#set par(leading: 0pt)\n$page#pagebreak()\n#box(width: 0pt, height: ${_strut}pt)$source\n';
  }

  Future<MathPicture?> compile(
    String source,
    String rules,
    double size,
    Color color,
  ) async {
    final TypstCompiler compiler;
    try {
      compiler = await (_compiler ??= TypstCompiler.create());
    } on Object catch (error) {
      throw _NoEngine(error);
    }
    final document = await compiler.compile(
      source: page(source, rules, size, color),
    );
    try {
      final info = document.pageInfo(0);
      return (
        svg: inlineTypstGlyphUses(await document.renderSvg(0)),
        width: info.widthPt,
        height: info.heightPt,
        baseline: isDisplayMath(source)
            ? null
            : info.heightPt - (document.pageInfo(1).heightPt - _strut),
      );
    } finally {
      document.dispose();
    }
  }
}

class _NoEngine implements Exception {
  const _NoEngine(this.cause);
  final Object cause;
}

/// A formula of a note: drawn, or its source while it can't be.
class MathView extends StatefulWidget {
  const MathView({
    super.key,
    required this.source,
    required this.style,
    this.rules = '',
    this.block = false,
    this.maxWidth,
    this.onTap,
  });

  /// The formula with its dollars, as it stands in the note.
  final String source;

  /// `#let` lines of the note that this formula uses.
  final String rules;

  /// The style of the words around it: gives size and colour.
  final TextStyle style;

  /// On a line of its own, in the middle.
  final bool block;
  final double? maxWidth;
  final VoidCallback? onTap;

  @override
  State<MathView> createState() => _MathViewState();
}

class _MathViewState extends State<MathView> {
  // The last good picture stays while an edit of it is drawn.
  MathPicture? _picture;
  bool _done = false;

  double get _size => widget.style.fontSize ?? 16;
  Color get _color =>
      widget.style.color ?? Theme.of(context).colorScheme.onSurface;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _draw();
  }

  @override
  void didUpdateWidget(MathView old) {
    super.didUpdateWidget(old);
    _draw();
  }

  void _draw() {
    final (source, rules, size, color) = (
      widget.source,
      widget.rules,
      _size,
      _color,
    );
    final painter = MathPainter.instance;
    if (painter.isDone(source, rules, size, color)) {
      _picture = painter.done(source, rules, size, color);
      _done = true;
      return;
    }
    _done = false;
    unawaited(
      painter.draw(source, rules, size, color).then((picture) {
        painter.showTogether(() {
          if (!mounted ||
              source != widget.source ||
              rules != widget.rules ||
              size != _size ||
              color != _color) {
            return;
          }
          setState(() {
            _picture = picture;
            _done = true;
          });
        });
      }),
    );
  }

  /// A formula wider than the screen gets smaller, down to this share of its
  /// size; what is still wider scrolls sideways.
  static const _smallest = 0.7;

  @override
  Widget build(BuildContext context) {
    final picture = _picture;
    final maxWidth = widget.maxWidth ?? MediaQuery.sizeOf(context).width - 48;
    final Widget child;
    if (picture == null || picture.width <= 0 || picture.height <= 0) {
      child = ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Text(
          widget.block ? widget.source.trim() : mathText(widget.source),
          style: widget.style.copyWith(
            fontFamily: kMonoFontFamily,
            fontFamilyFallback: kMonoFontFallback,
            fontSize: _size * 0.85,
            color: _done
                ? Theme.of(context).colorScheme.error
                : Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      );
    } else {
      final fit = maxWidth / picture.width;
      final scale = fit >= 1 ? 1.0 : (fit < _smallest ? _smallest : fit);
      final baseline = picture.baseline;
      Widget drawing = SvgPicture.string(
        picture.svg,
        width: picture.width * scale,
        height: picture.height * scale,
        excludeFromSemantics: true,
      );
      if (fit < _smallest) {
        drawing = SizedBox(
          width: maxWidth,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: drawing,
          ),
        );
      }
      child = baseline == null || widget.block
          ? drawing
          : _OnBaseline(baseline: baseline * scale, child: drawing);
    }
    final label = 'Formula: ${mathText(widget.source)}';
    final tappable = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: widget.block
          ? Container(
              width: maxWidth,
              alignment: Alignment.center,
              constraints: const BoxConstraints(minHeight: kMinTapTarget),
              padding: const EdgeInsets.symmetric(vertical: kSpace8),
              child: child,
            )
          : child,
    );
    return Semantics(
      label: label,
      button: widget.onTap != null,
      onTap: widget.onTap,
      excludeSemantics: true,
      child: tappable,
    );
  }
}

/// Tells the line of text where the baseline of the formula is, so `x` in a
/// formula stands level with the words.
class _OnBaseline extends SingleChildRenderObjectWidget {
  const _OnBaseline({required this.baseline, required super.child});

  final double baseline;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderOnBaseline(baseline);

  @override
  void updateRenderObject(
    BuildContext context,
    // ignore: library_private_types_in_public_api
    _RenderOnBaseline renderObject,
  ) => renderObject.baseline = baseline;
}

class _RenderOnBaseline extends RenderProxyBox {
  _RenderOnBaseline(this._baseline);

  double _baseline;
  set baseline(double value) {
    if (value == _baseline) return;
    _baseline = value;
    markNeedsLayout();
  }

  @override
  double computeDistanceToActualBaseline(TextBaseline baseline) => _baseline;

  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) => _baseline;
}
