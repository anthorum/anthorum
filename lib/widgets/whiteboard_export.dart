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
import 'snack.dart';
import 'whiteboard.dart' show cardOutline, cardTint, isPlainText;
import 'whiteboard_find.dart';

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
  final TextStyle text;
  final Map<String, ShapeBorder> shapes;
  final Map<String, Color> fills;
}

Color? _hex(Object? value) =>
    value is String && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)
    ? Color(int.parse(value.substring(1), radix: 16) | 0xFF000000)
    : null;

Rect _rect(num x, num y, num w, num h) =>
    Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble());

void _words(
  Canvas canvas,
  String words,
  TextStyle style,
  Rect room, {
  int lines = 6,
}) {
  if (room.width <= 0 || room.height <= 0) return;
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
  painter.dispose();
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
  for (final edge in board.edges) {
    final from = cards[edge.from], to = cards[edge.to];
    if (from == null || to == null) continue;
    final route = edgeRoute(
      edge,
      edgeBoxOf(from),
      edgeBoxOf(to),
      fromShape: cardShape(from),
      toShape: cardShape(to),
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
    if (edge.label.isNotEmpty) {
      final (x, y) = routeMidpoint(route, at: edgeLabelAt(edge));
      _words(
        canvas,
        edge.label,
        ink,
        Rect.fromLTWH(x + kSpace4, y, kBoardColumnWidth, kSpace24),
        lines: 1,
      );
    }
  }
  for (final card in board.cards) {
    if (card.type == 'point' || card.extra['role'] == 'year') continue;
    final rect = _rect(card.x, card.y, card.w, card.h);
    final shape = look.shapes[card.id]!;
    final path = shape.getOuterPath(rect, textDirection: TextDirection.ltr);
    canvas.drawPath(path, Paint()..color = look.fills[card.id]!);
    canvas.save();
    canvas.clipPath(path);
    if (pictures[card.id] case final picture?) {
      paintImage(
        canvas: canvas,
        rect: rect.deflate(kSpace8),
        image: picture,
        fit: BoxFit.contain,
      );
    } else {
      _words(
        canvas,
        card.type == 'text' ? card.text ?? '' : titleOf(card.id),
        ink,
        rect.deflate(isPlainText(card) ? 0 : kSpace12),
      );
    }
    canvas.restore();
    shape.paint(canvas, rect, textDirection: TextDirection.ltr);
  }
  for (final stroke in board.strokes) {
    _stroke(canvas, stroke, colors.onSurface);
  }
}

// The same line as the pen layer draws (whiteboard_ink.dart).
void _stroke(Canvas canvas, BoardStroke stroke, Color ink) {
  if (stroke.points.isEmpty) return;
  final highlight = stroke.tool == 'highlighter';
  var color = _hex(stroke.color) ?? (highlight ? _hex('#fbc02d')! : ink);
  if (highlight) color = color.withValues(alpha: 0.35);
  final width = stroke.width.toDouble();
  final paint = Paint()..color = color;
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
  final pictures = <String, ui.Image>{};
  for (final card in board.cards) {
    final ref = card.ref;
    if (card.type != 'image' || ref == null || readPicture == null) continue;
    try {
      final bytes = await readPicture(ref);
      if (bytes == null) continue;
      final codec = await ui.instantiateImageCodec(bytes);
      pictures[card.id] = (await codec.getNextFrame()).image;
      codec.dispose();
    } catch (_) {
      // A missing or unreadable picture shows its title.
    }
  }
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawColor(look.colors.surface, BlendMode.src)
    ..scale(scale)
    ..translate(-bounds.left, -bounds.top);
  paintBoard(canvas, board, look, titleOf: titleOf, pictures: pictures);
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    (bounds.width * scale).ceil(),
    (bounds.height * scale).ceil(),
  );
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  picture.dispose();
  image.dispose();
  for (final p in pictures.values) {
    p.dispose();
  }
  return data!.buffer.asUint8List();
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

  final String id;
  final String title;
  final Future<Uint8List?> Function(String path) load;
  final Widget fallback;
  final VoidCallback? onTap;

  @override
  State<BoardPreview> createState() => _BoardPreviewState();
}

class _BoardPreviewState extends State<BoardPreview> {
  Board? board;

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
    if (mounted) setState(() => board = next);
  }

  @override
  Widget build(BuildContext context) {
    final shown = board;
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
  _PreviewPainter(this.board, this.look);

  final Board board;
  final BoardLook look;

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
    paintBoard(
      canvas,
      board,
      look,
      titleOf: (id) {
        final card = board.cards.firstWhere((c) => c.id == id);
        return card.text ?? card.ref ?? id;
      },
    );
  }

  @override
  bool shouldRepaint(_PreviewPainter old) => true;
}
