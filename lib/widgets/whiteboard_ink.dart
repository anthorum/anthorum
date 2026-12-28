// Surface: whiteboard
/// Pen, highlighter and eraser of a whiteboard (WB.5). A stylus always draws;
/// a finger or the mouse draws while the pen tool is on.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'whiteboard_card_look.dart' show boardHexColor;
import 'whiteboard_selection.dart';

/// What the pen does now. [level] is one of [widths].
class InkBrush {
  const InkBrush({
    this.tool = 'pen',
    this.level = 2,
    this.color,
    this.dash = false,
  });

  factory InkBrush.fromJson(Map<String, Object?> json) => InkBrush(
    tool: json['tool'] as String? ?? 'pen',
    level: json['level'] as int? ?? 2,
    color: json['color'] as String?,
    dash: json['dash'] == true,
  );

  /// `pen`, `highlighter`, `eraser` (whole strokes) or `cut` (part of one).
  final String tool;
  final int level;

  /// `#rrggbb`; null is the theme's own ink (yellow for the highlighter).
  final String? color;
  final bool dash;

  static const widths = {2: 'Thin', 4: 'Medium', 8: 'Thick'};
  static const tools = {
    'pen': ('Pen', AppIcons.edit),
    'highlighter': ('Highlighter', Icons.border_color),
    'eraser': ('Eraser', Icons.auto_fix_normal),
    'cut': ('Erase part of a stroke', Icons.content_cut),
  };
  static const colors = <String?, String>{
    null: 'Ink',
    '#d32f2f': 'Red',
    '#ef6c00': 'Orange',
    '#fbc02d': 'Yellow',
    '#2e7d32': 'Green',
    '#1976d2': 'Blue',
    '#7b1fa2': 'Purple',
  };

  bool get erases => tool == 'eraser' || tool == 'cut';

  /// The width of a stroke in board units.
  int get width => tool == 'highlighter' ? level * 6 : level;

  String get label => [
    tools[tool]?.$1 ?? tool,
    colors[color] ?? color,
    widths[level] ?? '$level',
    if (dash) 'dashed',
  ].join(', ');

  InkBrush copyWith({
    String? tool,
    int? level,
    String? Function()? color,
    bool? dash,
  }) => InkBrush(
    tool: tool ?? this.tool,
    level: level ?? this.level,
    color: color == null ? this.color : color(),
    dash: dash ?? this.dash,
  );

  Map<String, Object?> toJson() => {
    'tool': tool,
    'level': level,
    if (color != null) 'color': color,
    if (dash) 'dash': true,
  };
}

/// The pen of one open board: on or off, its brush and three saved pens.
class BoardPen {
  BoardPen(Map<String, String> prefs, [this.onPrefs]) {
    try {
      final saved = jsonDecode(prefs[_key] ?? '') as List;
      for (var i = 0; i < pens.length && i < saved.length; i++) {
        pens[i] = InkBrush.fromJson((saved[i] as Map).cast<String, Object?>());
      }
    } on Object {
      // No or unreadable saved pens: the three defaults.
    }
    brush = pens.first;
  }

  static const _key = 'board.ink.pens';

  final ValueChanged<Map<String, String>>? onPrefs;
  final pens = [
    const InkBrush(),
    const InkBrush(tool: 'highlighter', level: 4),
    const InkBrush(level: 4, color: '#d32f2f'),
  ];
  late InkBrush brush;
  bool on = false;

  /// What the eraser's button goes back to.
  String drawTool = 'pen';

  /// Ends and keeps the stroke in progress, before the board is left.
  VoidCallback? finishStroke;

  /// Once a stylus was used, a finger moves the board instead of drawing.
  bool stylusSeen = false;

  void toggle() => on = !on;

  void save(int slot) {
    pens[slot] = brush;
    onPrefs?.call({
      _key: jsonEncode([for (final pen in pens) pen.toJson()]),
    });
  }
}

/// Moves and zooms the board with the fingers of a pinch, as the viewer does:
/// [fingers] is where each was, [e] what one of them did now.
void pinchBoard(
  TransformationController transform,
  Map<int, Offset> fingers,
  PointerEvent e,
) {
  if (e is PointerUpEvent || e is PointerCancelEvent) {
    fingers.remove(e.pointer);
    return;
  }
  if (e is! PointerMoveEvent) return;
  Offset middle() =>
      fingers.values.reduce((a, b) => a + b) / fingers.length.toDouble();
  double spread(Offset from) =>
      fingers.values.fold(0.0, (sum, at) => sum + (at - from).distance);
  final before = middle(), wide = spread(before);
  fingers[e.pointer] = e.localPosition;
  final after = middle(), now = spread(after);
  final matrix = transform.value;
  final scale = matrix.getMaxScaleOnAxis();
  // The viewer's own limits.
  final next = wide < 1 || now < 1
      ? scale
      : (scale * now / wide).clamp(0.1, 4.0);
  final by = next / scale;
  final at = matrix.getTranslation();
  // What was under the middle of the fingers stays under it.
  transform.value = Matrix4.diagonal3Values(next, next, 1)
    ..setTranslationRaw(
      after.dx - (before.dx - at.x) * by,
      after.dy - (before.dy - at.y) * by,
      0,
    );
}

/// The paint of a highlighter in [colour]: see-through, so the text under it
/// is read. On a [dark] board the colour is lighter and mixed as light is, so
/// it stays its own without covering more.
Paint highlightPaint(Color colour, {required bool dark}) {
  final paint = Paint()
    ..color = (dark ? Color.lerp(colour, Colors.white, 0.25)! : colour)
        .withValues(alpha: 0.35);
  if (dark) paint.blendMode = BlendMode.screen;
  return paint;
}

/// Draws the strokes over [child] (the board's viewer), takes the pointers
/// that draw and shows the pen's bar.
class BoardInkSurface extends StatefulWidget {
  const BoardInkSurface({
    super.key,
    required this.pen,
    required this.board,
    required this.transform,
    required this.origin,
    required this.onChange,
    required this.onClose,
    required this.child,
    this.focus,
    this.enabled = true,
    this.selected = const {},
  });

  /// The ids of the selected strokes: they are drawn with an outline.
  final Set<String> selected;
  final BoardPen pen;
  final Board board;
  final TransformationController transform;

  /// Where the board's zero lies on the viewer's canvas, on both axes.
  final double origin;
  final ValueChanged<Board> onChange;
  final VoidCallback onClose;
  final FocusNode? focus;

  /// False on a generated board: strokes show, nothing draws.
  final bool enabled;
  final Widget child;

  @override
  State<BoardInkSurface> createState() => _BoardInkSurfaceState();
}

class _BoardInkSurfaceState extends State<BoardInkSurface> {
  static const _hold = Duration(milliseconds: 600);

  int? _pointer;

  /// The stroke in progress is drawn by a finger: a second finger ends it.
  bool _touch = false;

  /// The fingers that move and zoom the board after a pinch began, until all
  /// are up, and where each is.
  final _fingers = <int, Offset>{};
  InkBrush _brush = const InkBrush();
  final _points = <InkPoint>[];
  bool _straight = false;

  /// The board while the eraser is down: one step to undo when it lifts.
  Board? _erased;
  Offset _last = Offset.zero, _rest = Offset.zero;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    widget.pen.finishStroke = _finishNow;
  }

  void _finishNow() {
    if (_pointer != null) _finish();
  }

  @override
  void dispose() {
    if (widget.pen.finishStroke == _finishNow) widget.pen.finishStroke = null;
    _timer?.cancel();
    super.dispose();
  }

  Offset _scene(Offset local) =>
      widget.transform.toScene(local) - Offset(widget.origin, widget.origin);

  double get _scale => widget.transform.value.getMaxScaleOnAxis();

  bool _accepts(PointerDownEvent e) {
    if (!widget.enabled) return false;
    // A second finger while one draws, and any finger while they pinch.
    if (e.kind == PointerDeviceKind.touch &&
        (_fingers.isNotEmpty || (_pointer != null && _touch))) {
      return true;
    }
    if (_pointer != null || _fingers.isNotEmpty) return false;
    return switch (e.kind) {
      PointerDeviceKind.stylus || PointerDeviceKind.invertedStylus => true,
      PointerDeviceKind.mouse => widget.pen.on && e.buttons == kPrimaryButton,
      PointerDeviceKind.touch => widget.pen.on && !widget.pen.stylusSeen,
      _ => false,
    };
  }

  InkPoint _point(PointerEvent e) {
    final at = _scene(e.localPosition);
    final stylus =
        e.kind == PointerDeviceKind.stylus && e.pressureMax > e.pressureMin;
    final pressure = stylus
        ? ((e.pressure - e.pressureMin) / (e.pressureMax - e.pressureMin))
              .clamp(0.0, 1.0)
        : 0.5;
    num round(double v) => (v * 100).round() / 100;
    return InkPoint(round(at.dx), round(at.dy), round(pressure));
  }

  /// When the line in progress began, and how far it has gone on the screen.
  Duration _since = Duration.zero;
  double _travel = 0;

  void _down(PointerDownEvent e) {
    widget.focus?.requestFocus();
    if (_fingers.isNotEmpty || _pointer != null) {
      // Two fingers move and zoom the board. A line that has only just begun
      // was the start of a pinch and is dropped, with nothing to undo; a long
      // one stays as drawn: a palm or a second finger must not take it.
      final first = _pointer, at = _last;
      final begun =
          first != null &&
          (e.timeStamp - _since < const Duration(milliseconds: 250) &&
              _travel < 24);
      if (first != null && !begun) {
        _finish();
      }
      setState(() {
        if (first != null) _fingers[first] = at;
        _reset();
        _fingers[e.pointer] = e.localPosition;
      });
      return;
    }
    _touch = e.kind == PointerDeviceKind.touch;
    _pointer = e.pointer;
    var brush = widget.pen.brush;
    if (e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus) {
      widget.pen.stylusSeen = true;
    }
    if (e.kind == PointerDeviceKind.invertedStylus && !brush.erases) {
      brush = brush.copyWith(tool: 'eraser');
    }
    _brush = brush;
    _straight = false;
    _last = _rest = e.localPosition;
    _since = e.timeStamp;
    _travel = 0;
    setState(() {
      if (brush.erases) {
        _erased = widget.board;
        _erase(e.localPosition, e.localPosition);
      } else {
        _points
          ..clear()
          ..add(_point(e));
        _startHold();
      }
    });
  }

  void _startHold() {
    _timer?.cancel();
    _timer = Timer(_hold, () {
      if (_points.length > 1 && _nearlyStraight) setState(_straighten);
    });
  }

  /// Whether every point so far lies close to the line from the first to the
  /// last: within 6% of its length, and at least 6 px on the screen. A hold
  /// in the middle of a curve must not flatten it.
  bool get _nearlyStraight {
    final a = _points.first, b = _points.last;
    final dx = (b.x - a.x).toDouble(), dy = (b.y - a.y).toDouble();
    final length = math.sqrt(dx * dx + dy * dy);
    final near = math.max(6 / _scale, length * 0.06);
    for (final p in _points) {
      final px = (p.x - a.x).toDouble(), py = (p.y - a.y).toDouble();
      final t = length == 0
          ? 0.0
          : ((px * dx + py * dy) / (length * length)).clamp(0.0, 1.0);
      final ex = px - dx * t, ey = py - dy * t;
      if (math.sqrt(ex * ex + ey * ey) > near) return false;
    }
    return true;
  }

  void _straighten() {
    _straight = true;
    _points.removeRange(1, _points.length - 1);
  }

  void _event(PointerEvent e) {
    if (_fingers.containsKey(e.pointer)) {
      return pinchBoard(widget.transform, _fingers, e);
    }
    if (e.pointer != _pointer) return;
    if (e is PointerMoveEvent) {
      _travel += (e.localPosition - _last).distance;
      setState(() {
        if (_brush.erases) {
          _erase(_last, e.localPosition);
        } else {
          final point = _point(e);
          if (_straight && _points.length > 1) _points.removeLast();
          _points.add(point);
          if (HardwareKeyboard.instance.isShiftPressed && !_straight) {
            _straighten();
          }
          // A pointer that rests makes the line straight.
          if (!_straight && (e.localPosition - _rest).distance > 4) {
            _rest = e.localPosition;
            _startHold();
          }
        }
        _last = e.localPosition;
      });
    } else if (e is PointerUpEvent) {
      _finish();
    } else if (e is PointerCancelEvent) {
      setState(_reset);
    }
  }

  void _erase(Offset from, Offset to) {
    final radius = _brush.level * 4 / _scale;
    final a = _scene(from), b = _scene(to);
    final steps = math.max(1, ((b - a).distance * 2 / radius).ceil());
    var next = _erased!;
    for (var i = 0; i <= steps; i++) {
      final at = Offset.lerp(a, b, i / steps)!;
      if (_brush.tool == 'cut') {
        next = next.eraseInk(at.dx, at.dy, radius);
        continue;
      }
      for (final stroke in next.strokes) {
        final touched = next.eraseInk(at.dx, at.dy, radius, ids: {stroke.id});
        if (!identical(touched, next)) next = next.removeStroke(stroke.id);
      }
    }
    _erased = next;
  }

  void _finish() {
    final board = widget.board;
    Board? next;
    if (_brush.erases) {
      if (!identical(_erased!.strokes, board.strokes)) {
        next = board.copyWith(strokes: _erased!.strokes, schema: 2);
      }
    } else if (_points.isNotEmpty) {
      // A copy: thinPoints hands a short list back as it is, and it is cleared.
      final points = thinPoints(List.of(_points), tolerance: 0.5 / _scale);
      next = board.addStroke(_stroke(points));
    }
    setState(_reset);
    if (next != null) widget.onChange(next);
  }

  void _reset() {
    _timer?.cancel();
    _pointer = null;
    _erased = null;
    _points.clear();
  }

  BoardStroke _stroke(List<InkPoint> points) => BoardStroke(
    id: 'ink-${DateTime.now().microsecondsSinceEpoch}',
    tool: _brush.tool,
    color: _brush.color,
    width: _brush.width,
    dash: _brush.dash,
    points: points,
  );

  @override
  Widget build(BuildContext context) {
    final strokes = [
      ...(_erased ?? widget.board).strokes,
      if (_points.isNotEmpty) _stroke(List.of(_points)),
    ];
    return Stack(
      fit: StackFit.expand,
      children: [
        RawGestureDetector(
          behavior: HitTestBehavior.translucent,
          excludeFromSemantics: true,
          gestures: {
            BoardPointerRecognizer:
                GestureRecognizerFactoryWithHandlers<BoardPointerRecognizer>(
                  BoardPointerRecognizer.new,
                  (recognizer) => recognizer
                    ..accepts = _accepts
                    ..onDown = _down
                    ..onEvent = _event,
                ),
          },
          child: widget.child,
        ),
        if (strokes.isNotEmpty)
          IgnorePointer(
            child: ClipRect(
              child: CustomPaint(
                key: const Key('board-ink'),
                painter: _InkPainter(
                  strokes,
                  widget.transform,
                  widget.origin,
                  Theme.of(context).colorScheme.onSurface,
                  selected: widget.selected,
                  mark: Theme.of(context).colorScheme.primary,
                  dark: Theme.of(context).brightness == Brightness.dark,
                ),
              ),
            ),
          ),
        if (widget.pen.on && widget.enabled)
          Align(
            alignment: Alignment.bottomCenter,
            child: BoardInkBar(
              pen: widget.pen,
              onChanged: () => setState(() {}),
              onClose: widget.onClose,
            ),
          ),
      ],
    );
  }
}

/// Wins its pointer at once, so nothing under it moves while it draws or
/// picks a colour. Other pointers stay with the board: a finger pans while a
/// stylus draws.
class BoardPointerRecognizer extends OneSequenceGestureRecognizer {
  late bool Function(PointerDownEvent) accepts;
  late void Function(PointerDownEvent) onDown;
  late void Function(PointerEvent) onEvent;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      accepts(event) && super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
    onDown(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is! PointerDownEvent) onEvent(event);
    stopTrackingIfPointerNoLongerDown(event);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'board pointer';
}

/// One row: what the pen is, its colour, its width, the saved pens.
class BoardInkBar extends StatelessWidget {
  const BoardInkBar({
    super.key,
    required this.pen,
    required this.onChanged,
    required this.onClose,
  });

  final BoardPen pen;
  final VoidCallback onChanged, onClose;

  void _set(InkBrush brush) {
    pen.brush = brush;
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final brush = pen.brush;
    final scheme = Theme.of(context).colorScheme;
    final highlight = brush.tool == 'highlighter';
    final colour =
        boardHexColor(brush.color) ??
        (highlight ? _highlightInk : scheme.onSurface);
    final tool = InkBrush.tools[brush.tool];
    return Padding(
      padding: const EdgeInsets.all(kSpace8),
      // A tap on the bar itself is not a tap on the empty board.
      child: GestureDetector(
        onTap: () {},
        excludeFromSemantics: true,
        child: BoardBar(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PopupMenuButton<String>(
                key: const Key('ink-tool'),
                tooltip: 'Tool: ${tool?.$1 ?? brush.tool}',
                icon: Icon(tool?.$2 ?? AppIcons.edit, color: scheme.primary),
                onSelected: (tool) => _set(brush.copyWith(tool: tool)),
                itemBuilder: (_) => [
                  for (final MapEntry(key: id, value: (name, _))
                      in InkBrush.tools.entries)
                    CheckedPopupMenuItem(
                      value: id,
                      checked: brush.tool == id,
                      child: Text(name),
                    ),
                ],
              ),
              IconButton(
                key: const Key('ink-eraser'),
                tooltip: brush.erases ? 'Stop erasing' : 'Eraser',
                isSelected: brush.erases,
                onPressed: () {
                  if (!brush.erases) pen.drawTool = brush.tool;
                  _set(
                    brush.copyWith(
                      tool: brush.erases ? pen.drawTool : 'eraser',
                    ),
                  );
                },
                icon: Icon(InkBrush.tools['eraser']!.$2),
              ),
              PopupMenuButton<String>(
                key: const Key('ink-colour'),
                tooltip:
                    'Colour: ${InkBrush.colors[brush.color] ?? brush.color}',
                icon: DecoratedBox(
                  key: const Key('ink-colour-dot'),
                  decoration: BoxDecoration(
                    color: colour,
                    shape: BoxShape.circle,
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: const SizedBox.square(dimension: kIconSmall),
                ),
                // An empty value stands for the theme's ink.
                onSelected: (hex) =>
                    _set(brush.copyWith(color: () => hex.isEmpty ? null : hex)),
                itemBuilder: (_) => [
                  for (final MapEntry(key: hex, value: name)
                      in InkBrush.colors.entries)
                    CheckedPopupMenuItem(
                      value: hex ?? '',
                      checked: brush.color == hex,
                      child: Text(name),
                    ),
                ],
              ),
              PopupMenuButton<int>(
                key: const Key('ink-width'),
                tooltip:
                    'Width: ${InkBrush.widths[brush.level] ?? brush.level}'
                    '${brush.dash ? ', dashed' : ''}',
                icon: CustomPaint(
                  key: const Key('ink-width-line'),
                  size: const Size.square(kIcon),
                  painter: _WidthMark(
                    brush.level.toDouble(),
                    brush.dash,
                    scheme.onSurfaceVariant,
                  ),
                ),
                // Zero is the dashed line's switch.
                onSelected: (level) => _set(
                  level == 0
                      ? brush.copyWith(dash: !brush.dash)
                      : brush.copyWith(level: level),
                ),
                itemBuilder: (_) => [
                  for (final MapEntry(key: level, value: name)
                      in InkBrush.widths.entries)
                    CheckedPopupMenuItem(
                      value: level,
                      checked: brush.level == level,
                      child: Text(name),
                    ),
                  const PopupMenuDivider(),
                  CheckedPopupMenuItem(
                    value: 0,
                    checked: brush.dash,
                    child: const Text('Dashed line'),
                  ),
                ],
              ),
              PopupMenuButton<int>(
                key: const Key('ink-pens'),
                tooltip: 'Saved pens',
                icon: const Icon(Icons.bookmarks_outlined),
                // Below zero: keep the brush as that pen.
                onSelected: (i) {
                  if (i < 0) {
                    pen.save(-i - 1);
                    onChanged();
                  } else {
                    _set(pen.pens[i]);
                  }
                },
                itemBuilder: (_) => [
                  for (var i = 0; i < pen.pens.length; i++)
                    PopupMenuItem(
                      value: i,
                      child: Text('${i + 1}. ${pen.pens[i].label}'),
                    ),
                  const PopupMenuDivider(),
                  for (var i = 0; i < pen.pens.length; i++)
                    PopupMenuItem(
                      value: -i - 1,
                      child: Text('Save as pen ${i + 1}'),
                    ),
                ],
              ),
              IconButton(
                key: const Key('ink-close'),
                tooltip: 'Stop drawing',
                onPressed: onClose,
                icon: const Icon(AppIcons.close),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The width button's picture: a line as thick as the pen's.
class _WidthMark extends CustomPainter {
  _WidthMark(this.width, this.dash, this.colour);

  final double width;
  final bool dash;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = colour
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    final y = size.height / 2, inset = width / 2 + 1;
    if (!dash) {
      canvas.drawLine(Offset(inset, y), Offset(size.width - inset, y), paint);
      return;
    }
    final step = (size.width - 2 * inset) / 5;
    for (var i = 0; i < 5; i += 2) {
      canvas.drawLine(
        Offset(inset + i * step, y),
        Offset(inset + (i + 1) * step, y),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WidthMark old) =>
      old.width != width || old.dash != dash || old.colour != colour;
}

/// The highlighter's own colour.
final _highlightInk = boardHexColor('#fbc02d')!;

final _outlines = Expando<Path>();

/// The shape [stroke] is drawn with, worked out once: a stroke never changes,
/// and a board with many redraws them all while it moves. A dashed one is the
/// line through its points.
Path strokeOutline(BoardStroke stroke) => _outlines[stroke] ??= stroke.dash
    ? (Path()..addPolygon([
        for (final p in stroke.points) Offset(p.x.toDouble(), p.y.toDouble()),
      ], false))
    : (Path()..addPolygon(
        getStroke(
          [
            for (final p in stroke.points)
              PointVector(
                p.x.toDouble(),
                p.y.toDouble(),
                p.pressure.toDouble(),
              ),
          ],
          options: StrokeOptions(
            size: stroke.width.toDouble(),
            thinning: stroke.tool == 'highlighter' ? 0 : 0.5,
            streamline: 0.3,
            simulatePressure: false,
            isComplete: true,
          ),
        ),
        true,
      ));

/// Draws [stroke] on the board and in its picture; [ink] is the colour of a
/// pen that has none of its own. With a [mark] it gets an outline [edge] wide.
void paintBoardStroke(
  Canvas canvas,
  BoardStroke stroke, {
  required Color ink,
  required bool dark,
  Color? mark,
  double edge = 0,
}) {
  if (stroke.points.isEmpty) return;
  final highlight = stroke.tool == 'highlighter';
  final color =
      boardHexColor(stroke.color) ?? (highlight ? _highlightInk : ink);
  final width = stroke.width.toDouble();
  final paint = highlight
      ? highlightPaint(color, dark: dark)
      : (Paint()..color = color);
  final around = mark == null
      ? null
      : (Paint()
          ..color = mark
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round);
  final path = strokeOutline(stroke);
  if (!stroke.dash) {
    canvas.drawPath(path, paint);
    if (around != null) canvas.drawPath(path, around..strokeWidth = edge);
    return;
  }
  paint
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round;
  if (around != null) {
    canvas.drawPath(path, around..strokeWidth = width + 2 * edge);
  }
  for (final metric in path.computeMetrics()) {
    for (var at = 0.0; at < metric.length; at += width * 5) {
      canvas.drawPath(metric.extractPath(at, at + width * 3), paint);
    }
  }
}

class _InkPainter extends CustomPainter {
  _InkPainter(
    this.strokes,
    this.transform,
    this.origin,
    this.ink, {
    this.selected = const {},
    this.mark = Colors.transparent,
    this.dark = false,
  }) : super(repaint: transform);

  final List<BoardStroke> strokes;
  final TransformationController transform;
  final double origin;
  final Color ink;

  /// The selected strokes and the colour of their outline.
  final Set<String> selected;
  final Color mark;

  /// On a dark board a highlighter lightens what is under it.
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.transform(transform.value.storage);
    canvas.translate(origin, origin);
    // Two pixels on the screen at any zoom.
    final edge = 2 / transform.value.getMaxScaleOnAxis();
    for (final stroke in strokes) {
      paintBoardStroke(
        canvas,
        stroke,
        ink: ink,
        dark: dark,
        mark: selected.contains(stroke.id) ? mark : null,
        edge: edge,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _InkPainter oldDelegate) => true;
}
