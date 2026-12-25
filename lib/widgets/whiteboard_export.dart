/// A board as a picture (WB.8): the PNG export, and the small preview of a
/// board linked from a note.
library;

import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/safe_file_name.dart' show exportFileStem;
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:share_plus/share_plus.dart';

import 'constants.dart';
import 'edge_marks.dart';
import 'family_marks.dart';
import 'family_tree_view.dart' show isFamilyBoard;
import 'snack.dart';
import 'whiteboard.dart' show cardOutline, cardTint, isPlainText, textMargin;
import 'whiteboard_find.dart';
import 'whiteboard_ink.dart' show highlightPaint;
import 'whiteboard_names.dart';
import 'whiteboard_pictures.dart';
import 'whiteboard_shapes.dart';

const _margin = kSpace24;
const _maxSide = 4096.0;

/// The pixels of a board unit in a picture: two, fewer for a board too big for
/// that.
double boardPictureScale(Rect bounds) =>
    math.min(2, _maxSide / math.max(bounds.width, bounds.height));

/// What the theme gives a drawn board, taken from the widget tree.
class BoardLook {
  BoardLook.of(BuildContext context, Board board)
    : colors = Theme.of(context).colorScheme,
      text = Theme.of(context).textTheme.bodyMedium ?? const TextStyle(),
      small = Theme.of(context).textTheme.bodySmall ?? const TextStyle(),
      shapes = {
        for (final c in board.cards)
          c.id:
              cardOutline(context, c) ??
              RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(kRadiusMedium),
                side: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
      },
      fills = {
        for (final c in board.cards)
          c.id:
              cardTint(context, c) ??
              Theme.of(context).colorScheme.surfaceContainerLow,
      };

  final ColorScheme colors;
  final TextStyle text, small;
  final Map<String, ShapeBorder> shapes;
  final Map<String, Color> fills;
}

Color? _hex(Object? value) =>
    value is String && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)
    ? Color(int.parse(value.substring(1), radix: 16) | 0xFF000000)
    : null;

Rect _rect(num x, num y, num w, num h) =>
    Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble());

/// Draws [words] at the top of [room]; gives the height they took.
double _words(
  Canvas canvas,
  String words,
  TextStyle style,
  Rect room, {
  int lines = 6,
}) {
  if (room.width <= 0 || room.height <= 0) return 0;
  final painter = TextPainter(
    text: TextSpan(text: words, style: style),
    textDirection: TextDirection.ltr,
    maxLines: lines,
    ellipsis: '…',
  )..layout(maxWidth: room.width);
  canvas.save();
  canvas.clipRect(room);
  painter.paint(canvas, room.topLeft);
  canvas.restore();
  final height = painter.height;
  painter.dispose();
  return height;
}

const _rowHeight = 20.0;

// A record as on the board: its name on a band, then a row of 20 each, with a
// line where a section starts.
void _record(
  Canvas canvas,
  BoardCard card,
  Rect rect,
  TextStyle style,
  BoardLook look,
) {
  Rect row(int i) => Rect.fromLTWH(
    rect.left + kSpace8,
    rect.top + i * _rowHeight,
    rect.width - 2 * kSpace8,
    _rowHeight,
  );
  canvas.drawRect(
    Rect.fromLTWH(rect.left, rect.top, rect.width, _rowHeight),
    Paint()..color = look.colors.surfaceContainerHighest,
  );
  _words(
    canvas,
    card.text ?? '',
    style.copyWith(fontWeight: FontWeight.bold),
    row(0),
    lines: 1,
  );
  final rows = card.extra['rows'], sections = card.extra['sections'];
  final small = look.small.copyWith(color: style.color);
  for (final (i, text) in (rows is List ? rows : const []).indexed) {
    final room = row(i + 1);
    if (sections is List && sections.contains(i)) {
      canvas.drawLine(
        Offset(rect.left, room.top),
        Offset(rect.right, room.top),
        Paint()..color = look.colors.outlineVariant,
      );
    }
    _words(canvas, '$text', small, room.translate(0, 2), lines: 1);
  }
}

// A person of a family tree: the shape for their sex, the name, then the
// birth line and the dates.
void _person(
  Canvas canvas,
  BoardCard card,
  Rect rect,
  String name,
  TextStyle style,
  BoardLook look,
) {
  final room = rect.deflate(kSpace12);
  var left = room.left;
  if (card.extra['sex'] case final String sex) {
    paintFamilySex(
      canvas,
      Rect.fromLTWH(left, room.top + kSpace4, 10, 10),
      sex,
      look.colors.onSurfaceVariant,
    );
    left += 10 + kSpace4;
  }
  var top =
      room.top +
      _words(
        canvas,
        name,
        style,
        Rect.fromLTRB(left, room.top, room.right, room.bottom),
        lines: 2,
      );
  final small = look.small.copyWith(color: look.colors.onSurfaceVariant);
  final lines = card.extra['lines'];
  for (final line in lines is List ? lines : const []) {
    top += _words(
      canvas,
      '$line',
      small,
      Rect.fromLTRB(room.left, top, room.right, rect.bottom),
      lines: 1,
    );
  }
}

/// Draws [board] in board units: frames, links, cards, then pen strokes.
void paintBoard(
  Canvas canvas,
  Board board,
  BoardLook look, {
  required String Function(String id) titleOf,
  Map<String, ui.Image> pictures = const {},
}) {
  final colors = look.colors;
  final ink = look.text.copyWith(color: colors.onSurface);
  for (final frame in board.frames) {
    final rect = _rect(frame.x, frame.y, frame.w, frame.h);
    final box = RRect.fromRectAndRadius(
      rect,
      const Radius.circular(kRadiusMedium),
    );
    final colour = _hex(frame.extra['color']);
    canvas.drawRRect(
      box,
      Paint()
        ..color =
            colour?.withValues(alpha: 0.28) ?? colors.surfaceContainerHighest,
    );
    canvas.drawRRect(
      box,
      Paint()
        ..color = colors.outline
        ..style = PaintingStyle.stroke,
    );
    _words(canvas, frame.title, ink, rect.deflate(kSpace8), lines: 1);
  }
  final cards = {for (final c in board.cards) c.id: c};
  // Labels go over the cards, so none is hidden under one.
  final labels = <VoidCallback>[];
  // The outline an arrow ends on is the one that is drawn: an ellipse or a
  // triangle that is shown as a box ends at the box.
  String? outline(BoardCard c) =>
      isBoardShape(c) || cardShape(c) == 'diamond' ? cardShape(c) : null;
  for (final edge in board.edges) {
    final from = cards[edge.from], to = cards[edge.to];
    if (from == null || to == null) continue;
    final route = edgeRoute(
      edge,
      edgeBoxOf(from),
      edgeBoxOf(to),
      fromShape: outline(from),
      toShape: outline(to),
    );
    if (route == null) continue;
    final points = [for (final (x, y) in route) Offset(x, y)];
    final style = edgeStyleOf(edge);
    final line = Paint()
      ..color = colors.outline
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    paintEdgeLine(canvas, points, style.style, line);
    for (final (kind, end, before) in [
      (style.head, points.last, points[points.length - 2]),
      (style.tail, points.first, points[1]),
    ]) {
      paintEdgeEnd(
        canvas,
        kind,
        end,
        before,
        color: colors.outline,
        surface: colors.surface,
      );
    }
    final (x, y) = routeMidpoint(route, at: edgeLabelAt(edge));
    if (edge.extra['sign'] case final String sign) {
      labels.add(
        familySignLabel(
          canvas,
          sign: sign,
          label: edge.label,
          style: look.small,
          middle: Offset(x, y),
          from: points.first,
          to: points.last,
          colors: colors,
        ),
      );
    } else if (edge.label.isNotEmpty) {
      labels.add(() => _label(canvas, edge.label, ink, Offset(x, y), colors));
    }
  }
  for (final card in board.cards) {
    if (card.type == 'point' || card.extra['role'] == 'year') continue;
    final rect = _rect(card.x, card.y, card.w, card.h);
    final fill = look.fills[card.id]!;
    // A palette colour is shown as it is, so its text turns black or white.
    final words = card.extra['swatch'] == true && fill.a > 0
        ? ink.copyWith(
            color: fill.computeLuminance() > 0.5 ? Colors.black : Colors.white,
          )
        : ink;
    if (isBoardShape(card)) {
      _shape(canvas, card, rect, fill, words, colors);
      continue;
    }
    final shape = look.shapes[card.id]!;
    final path = shape.getOuterPath(rect, textDirection: TextDirection.ltr);
    canvas.drawPath(path, Paint()..color = fill);
    canvas.save();
    canvas.clipPath(path);
    if (pictures[card.id] case final picture?) {
      paintBoardPicture(canvas, card, picture);
    } else if (card.type == 'record') {
      _record(canvas, card, rect, words, look);
    } else if (card.type == 'person') {
      _person(canvas, card, rect, titleOf(card.id), words, look);
    } else {
      final text = card.type == 'text' ? card.text ?? '' : titleOf(card.id);
      if (cardShape(card) == 'diamond') {
        // In its middle half, as on the board.
        final room = EdgeInsets.symmetric(
          horizontal: card.w * 0.25,
          vertical: card.h * 0.25,
        ).deflateRect(rect.deflate(kSpace4));
        _middle(canvas, text, words, room);
      } else {
        _words(
          canvas,
          text,
          words,
          rect.deflate(isPlainText(card) ? 0 : kSpace12),
        );
      }
    }
    canvas.restore();
    shape.paint(canvas, rect, textDirection: TextDirection.ltr);
    if (card.extra['adopted'] == true) {
      canvas.save();
      canvas.translate(rect.left, rect.top);
      FamilyBracketsPainter(colors.tertiary).paint(canvas, rect.size);
      canvas.restore();
    }
  }
  for (final label in labels) {
    label();
  }
  for (final stroke in board.strokes) {
    _stroke(canvas, stroke, colors);
  }
}

// An arrow's label on its own ground, centred on the line, as on the board.
void _label(
  Canvas canvas,
  String label,
  TextStyle style,
  Offset middle,
  ColorScheme colors,
) {
  final painter = TextPainter(
    text: TextSpan(text: label, style: style),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: 160);
  final box = Rect.fromCenter(
    center: middle,
    width: painter.width + 8,
    height: painter.height + 4,
  );
  canvas.drawRect(box, Paint()..color = colors.surface);
  painter.paint(canvas, box.topLeft + const Offset(4, 2));
  painter.dispose();
}

// Text in the middle of [room], only whole lines of it.
void _middle(Canvas canvas, String words, TextStyle style, Rect room) {
  if (room.width <= 0 || room.height <= 0) return;
  final painter = TextPainter(
    text: TextSpan(text: words, style: style),
    textDirection: TextDirection.ltr,
    textAlign: TextAlign.center,
    ellipsis: '…',
  );
  painter
    ..maxLines = (room.height / painter.preferredLineHeight).floor().clamp(1, 6)
    ..layout(minWidth: room.width, maxWidth: room.width);
  canvas.save();
  canvas.clipRect(room);
  painter.paint(
    canvas,
    Offset(
      room.left,
      room.top + math.max(0, (room.height - painter.height) / 2),
    ),
  );
  canvas.restore();
  painter.dispose();
}

// A shape as `BoardShapeView` draws it: inside the card's margin, with the
// outline chosen by hand and its text in the middle.
void _shape(
  Canvas canvas,
  BoardCard card,
  Rect rect,
  Color fill,
  TextStyle style,
  ColorScheme colors,
) {
  final box = rect.deflate(kSpace4);
  final path = boardShapePath(cardShape(card)!, box);
  canvas.drawPath(path, Paint()..color = fill);
  final width = card.extra['strokeWidth'];
  final line = width is num ? width.toDouble() : 1.0;
  if (line > 0) {
    canvas.drawPath(
      path,
      Paint()
        ..color = _hex(card.extra['stroke']) ?? colors.outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = line,
    );
  }
  _middle(
    canvas,
    card.text ?? '',
    style,
    boardShapePadding(card).deflateRect(box),
  );
}

/// Where a picture card shows its picture: inside the card's margin and
/// padding, as on the board.
Rect boardPictureArea(BoardCard card) {
  final v = textMargin(card);
  return Rect.fromLTRB(
    card.x + kSpace4 + 10,
    card.y + kSpace4 + v,
    card.x + card.w - kSpace4 - 10,
    card.y + card.h - kSpace4 - v,
  );
}

/// The whole picture of [card] in board units: its area, or more when the
/// card shows only a part (the crop).
Rect _pictureBox(BoardCard card) {
  final area = boardPictureArea(card);
  final crop = pictureCrop(card);
  if (crop == null) return area;
  final w = area.width / crop.width, h = area.height / crop.height;
  return Rect.fromLTWH(
    area.left - crop.left * w,
    area.top - crop.top * h,
    w,
    h,
  );
}

/// Draws [picture] on [card] as the board shows it: filling its area,
/// cropped, grey and flipped as the card says.
void paintBoardPicture(Canvas canvas, BoardCard card, ui.Image picture) {
  final area = boardPictureArea(card);
  if (area.width <= 0 || area.height <= 0) return;
  canvas.save();
  canvas.clipRect(area);
  if (pictureFlip(card)) {
    canvas
      ..translate(area.left + area.right, 0)
      ..scale(-1, 1);
  }
  paintImage(
    canvas: canvas,
    rect: _pictureBox(card),
    image: picture,
    fit: BoxFit.cover,
    colorFilter: pictureGrey(card) ? pictureGreyFilter : null,
    filterQuality: FilterQuality.medium,
  );
  canvas.restore();
}

/// The picture in [bytes] for [card], decoded no bigger than it is drawn at
/// [scale] pixels a board unit and never above [maxSide] pixels, so a board
/// of big photographs does not fill the memory. Null when it cannot be read.
Future<ui.Image?> decodeBoardPicture(
  Uint8List bytes,
  BoardCard card,
  double scale, {
  double maxSide = _maxSide,
}) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final box = _pictureBox(card);
    final w = descriptor.width, h = descriptor.height;
    if (w <= 0 || h <= 0 || box.isEmpty) return null;
    // Cover: the picture fills its box, so the larger of the two ratios.
    final fit = [
      math.max(box.width * scale / w, box.height * scale / h),
      maxSide / math.max(w, h),
      1.0,
    ].reduce(math.min);
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (w * fit).ceil()),
      targetHeight: math.max(1, (h * fit).ceil()),
    );
    return (await codec.getNextFrame()).image;
  } catch (_) {
    // A missing or unreadable picture shows its name.
    return null;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

// The same line as the pen layer draws (whiteboard_ink.dart).
void _stroke(Canvas canvas, BoardStroke stroke, ColorScheme colors) {
  if (stroke.points.isEmpty) return;
  final highlight = stroke.tool == 'highlighter';
  final color =
      _hex(stroke.color) ?? (highlight ? _hex('#fbc02d')! : colors.onSurface);
  final width = stroke.width.toDouble();
  final paint = highlight
      ? highlightPaint(color, dark: colors.brightness == Brightness.dark)
      : (Paint()..color = color);
  if (stroke.dash) {
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    final line = Path()
      ..addPolygon([
        for (final p in stroke.points) Offset(p.x.toDouble(), p.y.toDouble()),
      ], false);
    for (final metric in line.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += width * 5) {
        canvas.drawPath(metric.extractPath(at, at + width * 3), paint);
      }
    }
    return;
  }
  final outline = getStroke(
    [
      for (final p in stroke.points)
        PointVector(p.x.toDouble(), p.y.toDouble(), p.pressure.toDouble()),
    ],
    options: StrokeOptions(
      size: width,
      thinning: highlight ? 0 : 0.5,
      streamline: 0.3,
      simulatePressure: false,
      isComplete: true,
    ),
  );
  canvas.drawPath(Path()..addPolygon(outline, true), paint);
}

/// The picture of [card] for a print: a PNG the size of the card, clear but
/// for the picture, shown as on the board. Null when [bytes] cannot be read.
Future<Uint8List?> boardPrintPicture(BoardCard card, Uint8List bytes) async {
  if (card.w <= 0 || card.h <= 0) return null;
  final scale = math.min(2.0, _maxSide / math.max(card.w, card.h));
  final image = await decodeBoardPicture(bytes, card, scale);
  if (image == null) return null;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..scale(scale)
    ..translate(-card.x.toDouble(), -card.y.toDouble());
  paintBoardPicture(canvas, card, image);
  final picture = recorder.endRecording();
  try {
    final drawn = await picture.toImage(
      (card.w * scale).ceil(),
      (card.h * scale).ceil(),
    );
    final data = await drawn.toByteData(format: ui.ImageByteFormat.png);
    drawn.dispose();
    return data?.buffer.asUint8List();
  } finally {
    picture.dispose();
    image.dispose();
  }
}

/// The whole of [board] as PNG bytes; null for an empty board. [readPicture]
/// gives the file of a picture card.
Future<Uint8List?> boardPngBytes(
  Board board,
  BoardLook look, {
  required String Function(String id) titleOf,
  Future<Uint8List?> Function(String path)? readPicture,
}) async {
  final content = boardBounds(board);
  if (content == null) return null;
  final bounds = content.inflate(_margin);
  final scale = boardPictureScale(bounds);
  // One after another, each no bigger than it is drawn: the pictures kept
  // until the board is drawn together take about the memory of the result.
  final pictures = <String, ui.Image>{};
  for (final card in board.cards) {
    if (!isPicture(card) || readPicture == null) continue;
    try {
      final bytes = await readPicture(card.ref!);
      if (bytes == null) continue;
      final image = await decodeBoardPicture(bytes, card, scale);
      if (image != null) pictures[card.id] = image;
    } catch (_) {
      // A missing or unreadable picture shows its name.
    }
  }
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawColor(look.colors.surface, BlendMode.src)
    ..scale(scale)
    ..translate(-bounds.left, -bounds.top);
  paintBoard(canvas, board, look, titleOf: titleOf, pictures: pictures);
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(
      (bounds.width * scale).ceil(),
      (bounds.height * scale).ceil(),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  } finally {
    picture.dispose();
    for (final p in pictures.values) {
      p.dispose();
    }
  }
}

/// Saves the picture on a computer, shares it on a phone.
Future<void> exportBoardPicture(
  BuildContext context,
  Board board, {
  required String Function(String id) titleOf,
  Future<Uint8List?> Function(String path)? readPicture,
}) async {
  try {
    final png = await boardPngBytes(
      board,
      BoardLook.of(context, board),
      titleOf: titleOf,
      readPicture: readPicture,
    );
    if (png == null || !context.mounted) return;
    final filename = '${exportFileStem(board.title)}.png';
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      final saved = await FilePicker.saveFile(
        fileName: filename,
        bytes: png,
        mimeType: 'image/png',
        allowedExtensions: const ['png'],
        type: FileType.custom,
      );
      if (context.mounted) {
        showSnack(context, saved == null ? 'Not saved' : 'Saved $filename');
      }
      return;
    }
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(png, mimeType: 'image/png', name: filename)],
        fileNameOverrides: [filename],
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  } catch (e) {
    if (context.mounted) showSnack(context, 'Could not export: $e');
  }
}

/// The board a note's link line points to, or null.
String? linkedBoardId(String source) =>
    RegExp(r'^#link\("board:([A-Za-z0-9._-]+)"\)').firstMatch(source)?.group(1);

/// A board linked from a note: a small picture that opens it. [fallback] shows
/// while it loads and when there is no such board.
class BoardPreview extends StatefulWidget {
  const BoardPreview({
    super.key,
    required this.id,
    required this.title,
    required this.load,
    required this.fallback,
    this.onTap,
  });

  /// The vault index the open app has, so that a preview deep in a note's text
  /// names the pages, people and tasks on the board.
  static VaultIndex? Function()? index;

  final String id;
  final String title;
  final Future<Uint8List?> Function(String path) load;
  final Widget fallback;
  final VoidCallback? onTap;

  @override
  State<BoardPreview> createState() => _BoardPreviewState();
}

/// The most pictures a board's preview in a note decodes, and the most
/// pixels on the longer side of each: the preview stays quick on a board of
/// hundreds of photographs. The other pictures show as plain cards.
const kPreviewPictures = 12;
const kPreviewPictureSide = 256.0;

class _BoardPreviewState extends State<BoardPreview> {
  Board? board;
  Map<String, ui.Image> pictures = const {};
  int _reading = 0;

  /// [board] with what the vault knows of a family tree's people on its cards;
  /// made again for another board or index only.
  Board? _shown;
  (Board, VaultIndex?)? _shownFrom;
  Board? get shown {
    final board = this.board, index = BoardPreview.index?.call();
    if (board == null) return null;
    if (_shownFrom != (board, index)) {
      final person = board.scopeEntity;
      _shownFrom = (board, index);
      _shown = index == null || person == null || !isFamilyBoard(board)
          ? board
          : familyDecorated(board, familyOf(person, index.notes));
    }
    return _shown;
  }

  @override
  void dispose() {
    _reading++;
    _drop(pictures);
    super.dispose();
  }

  void _drop(Map<String, ui.Image> images) {
    for (final image in images.values) {
      image.dispose();
    }
  }

  // The biggest pictures of the board, one after another, at preview size.
  Future<void> _readPictures(Board shown, int reading) async {
    final bounds = boardBounds(shown)?.inflate(_margin);
    if (bounds == null) return;
    final scale =
        math.min(
          1.0,
          math.min(
            kBoardColumnWidth / bounds.width,
            kBoardColumnWidth / 2 / bounds.height,
          ),
        ) *
        MediaQuery.devicePixelRatioOf(context);
    final cards = [
      for (final c in shown.cards)
        if (isPicture(c)) c,
    ]..sort((a, b) => (b.w * b.h).compareTo(a.w * a.h));
    final next = <String, ui.Image>{};
    for (final card in cards.take(kPreviewPictures)) {
      ui.Image? image;
      try {
        final bytes = await widget.load(card.ref!);
        if (bytes != null) {
          image = await decodeBoardPicture(
            bytes,
            card,
            scale,
            maxSide: kPreviewPictureSide,
          );
        }
      } catch (_) {
        // An unreadable picture shows as a plain card.
      }
      if (!mounted || reading != _reading) {
        image?.dispose();
        _drop(next);
        return;
      }
      if (image != null) next[card.id] = image;
    }
    final old = pictures;
    setState(() => pictures = next);
    _drop(old);
  }

  // Also runs when the route is shown again, after the board was edited.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) ?? true) _read();
  }

  @override
  void didUpdateWidget(BoardPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) _read();
  }

  Future<void> _read() async {
    Board? next;
    try {
      final bytes = await widget.load(boardPath(widget.id));
      if (bytes != null) next = parseBoard(utf8.decode(bytes));
    } catch (_) {
      // An unreadable board leaves the plain link.
    }
    if (!mounted) return;
    final reading = ++_reading;
    setState(() => board = next);
    if (next != null) await _readPictures(next, reading);
  }

  @override
  Widget build(BuildContext context) {
    final shown = this.shown;
    if (shown == null || boardBounds(shown) == null) return widget.fallback;
    return Semantics(
      button: true,
      label: 'Open board ${widget.title}',
      child: Card(
        key: ValueKey('board-preview-${widget.id}'),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          child: SizedBox(
            width: kBoardColumnWidth,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: kBoardColumnWidth / 2,
                  child: CustomPaint(
                    painter: _PreviewPainter(
                      shown,
                      BoardLook.of(context, shown),
                      pictures,
                      BoardPreview.index?.call(),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(kSpace8),
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PreviewPainter extends CustomPainter {
  _PreviewPainter(this.board, this.look, this.pictures, this.index);

  late final _cards = {for (final c in board.cards) c.id: c};

  /// Empty for a page this vault does not have, never its id.
  String titleOf(String id) {
    final card = _cards[id]!;
    final names = BoardNames.of(index);
    final known =
        card.text != null ||
        isPicture(card) ||
        names?.note(card.ref) != null ||
        names?.task(card.ref) != null;
    return known ? boardCardTitle(card, index, unnamed: '') : '';
  }

  final VaultIndex? index;
  final Board board;
  final BoardLook look;
  final Map<String, ui.Image> pictures;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = boardBounds(board)!.inflate(_margin);
    final zoom = math.min(
      1.0,
      math.min(size.width / bounds.width, size.height / bounds.height),
    );
    canvas
      ..clipRect(Offset.zero & size)
      ..drawColor(look.colors.surfaceContainerLowest, BlendMode.srcOver)
      ..translate(size.width / 2, size.height / 2)
      ..scale(zoom)
      ..translate(-bounds.center.dx, -bounds.center.dy);
    paintBoard(canvas, board, look, titleOf: titleOf, pictures: pictures);
  }

  @override
  bool shouldRepaint(_PreviewPainter old) => true;
}
