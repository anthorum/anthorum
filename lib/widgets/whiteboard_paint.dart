/// Draws a board. The canvas draws its arrows, and the pictures of a board
/// (the PNG, the preview in a note) everything, with the measures the cards on
/// screen have.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/constants.dart';
import '../board_kinds.dart';
import 'edge_marks.dart';
import 'whiteboard_card_look.dart';
import 'whiteboard_card_text.dart';
import 'whiteboard_ink.dart' show paintBoardStroke;
import 'whiteboard_pictures.dart';
import 'whiteboard_shapes.dart';

/// What the theme gives a drawn board, taken from the widget tree.
class BoardLook {
  BoardLook.of(BuildContext context, Board board)
    : colors = Theme.of(context).colorScheme,
      text = Theme.of(context).textTheme.bodyMedium ?? const TextStyle(),
      small = Theme.of(context).textTheme.bodySmall ?? const TextStyle(),
      name = Theme.of(context).textTheme.titleSmall ?? const TextStyle(),
      icon =
          IconTheme.of(context).color ??
          Theme.of(context).colorScheme.onSurface,
      scaler = MediaQuery.textScalerOf(context),
      shapes = {for (final c in board.cards) c.id: boardCardShape(context, c)},
      fills = {
        for (final c in board.cards)
          c.id:
              cardTint(context, c) ??
              Theme.of(context).colorScheme.surfaceContainerLow,
      };

  final ColorScheme colors;
  final TextStyle text, small, name;
  final Color icon;
  final TextScaler scaler;
  final Map<String, ShapeBorder> shapes;
  final Map<String, Color> fills;
}

// The outline an arrow ends on is the one that is drawn: an ellipse or a
// triangle that is shown as a box ends at the box.
String? _outline(BoardCard c) =>
    isBoardShape(c) || cardShape(c) == 'diamond' ? cardShape(c) : null;

/// Draws [edges] between [cards]. Gives what draws their labels, to call after
/// every line, so no line runs through a text.
List<VoidCallback> paintBoardEdges(
  Canvas canvas,
  Iterable<BoardEdge> edges,
  Map<String, BoardCard> cards, {
  required ColorScheme colors,
  required TextStyle labelStyle,
  String? selected,
}) {
  final labels = <VoidCallback>[];
  for (final edge in edges) {
    final from = cards[edge.from], to = cards[edge.to];
    if (from == null || to == null) continue;
    final route = edgeRoute(
      edge,
      edgeBoxOf(from),
      edgeBoxOf(to),
      fromShape: _outline(from),
      toShape: _outline(to),
    );
    if (route == null) continue;
    final points = [for (final (x, y) in route) Offset(x, y)];
    final style = edgeStyleOf(edge);
    final chosen = edge.id == selected;
    final color = chosen ? colors.primary : colors.outline;
    paintEdgeLine(
      canvas,
      points,
      style.style,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = chosen ? 3 : 2,
    );
    for (final (kind, end, before) in [
      (style.head, points.last, points[points.length - 2]),
      (style.tail, points.first, points[1]),
    ]) {
      paintEdgeEnd(
        canvas,
        kind,
        end,
        before,
        color: color,
        surface: colors.surface,
      );
    }
    final (x, y) = routeMidpoint(route, at: edgeLabelAt(edge));
    final special = boardKinds
        .map(
          (kind) => kind.edgeLabel(
            canvas,
            edge,
            style: labelStyle,
            middle: Offset(x, y),
            from: points.first,
            to: points.last,
            colors: colors,
          ),
        )
        .nonNulls
        .firstOrNull;
    if (special != null) {
      labels.add(special);
    } else if (edge.label.isNotEmpty) {
      labels.add(
        () => _label(
          canvas,
          edge.label,
          labelStyle.copyWith(color: colors.onSurface),
          Offset(x, y),
          colors,
        ),
      );
    }
  }
  return labels;
}

// An arrow's label on its own ground, centred on the line.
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

/// Draws [board] in board units: frames, links, cards, then pen strokes.
/// [linesOf] gives the words of a card, else it shows its title. [pictures]
/// are those of picture cards and of persons, by card.
void paintBoard(
  Canvas canvas,
  Board board,
  BoardLook look, {
  required String Function(String id) titleOf,
  List<BoardLine>? Function(BoardCard card)? linesOf,
  Map<String, ui.Image> pictures = const {},
}) {
  final colors = look.colors;
  final pen = _CardPen(
    canvas,
    look,
    look.text.copyWith(color: colors.onSurface),
  );
  for (final frame in board.frames) {
    final rect = Rect.fromLTWH(
      frame.x.toDouble(),
      frame.y.toDouble(),
      frame.w.toDouble(),
      frame.h.toDouble(),
    );
    boardFrameLook(frame, colors).createBoxPainter().paint(
      canvas,
      rect.topLeft,
      ImageConfiguration(size: rect.size),
    );
    pen.words(frame.title, pen.ink, rect.deflate(kSpace8));
  }
  // Labels go over the cards, so none is hidden under one.
  final labels = paintBoardEdges(
    canvas,
    board.edges,
    {for (final c in board.cards) c.id: c},
    colors: colors,
    labelStyle: look.small,
  );
  for (final card in board.cards) {
    if (card.type == 'point' || card.extra['role'] == 'year') continue;
    // Faded by a family tree filter or path (FV.2).
    final faded = card.extra['faded'] == true;
    if (faded) {
      canvas.saveLayer(
        boardCardBox(card).inflate(kSpace8),
        Paint()..color = Colors.black.withValues(alpha: 0.3),
      );
    }
    pen.card(
      card,
      linesOf?.call(card) ?? [BoardLine(titleOf(card.id), maxLines: 6)],
      pictures[card.id],
    );
    if (faded) canvas.restore();
  }
  for (final label in labels) {
    label();
  }
  for (final stroke in board.strokes) {
    paintBoardStroke(
      canvas,
      stroke,
      ink: colors.onSurface,
      dark: colors.brightness == Brightness.dark,
    );
  }
}

/// Draws the cards as the widgets of the canvas show them.
class _CardPen {
  _CardPen(this.canvas, this.look, this.ink);

  final Canvas canvas;
  final BoardLook look;
  final TextStyle ink;

  TextPainter _painter(
    String words,
    TextStyle style,
    int? lines,
    double width,
  ) => TextPainter(
    text: TextSpan(text: words, style: style),
    textDirection: TextDirection.ltr,
    textScaler: look.scaler,
    maxLines: lines,
    ellipsis: lines == null ? null : '…',
  )..layout(maxWidth: math.max(0, width));

  /// Draws [text] at the top of [room], or in the middle of its height; gives
  /// the height it took.
  double words(
    String text,
    TextStyle style,
    Rect room, {
    int? lines,
    bool middle = false,
  }) {
    if (room.width <= 0) return 0;
    final painter = _painter(text, style, lines, room.width);
    final height = painter.height;
    painter
      ..paint(
        canvas,
        room.topLeft + Offset(0, middle ? (room.height - height) / 2 : 0),
      )
      ..dispose();
    return height;
  }

  void card(BoardCard card, List<BoardLine> lines, ui.Image? picture) {
    final box = boardCardBox(card);
    final fill = look.fills[card.id]!;
    final style = ink.copyWith(color: boardWordsColor(card));
    final room = boardCardPadding(card).deflateRect(box);
    if (isBoardShape(card)) {
      paintBoardShape(
        canvas,
        boardShapePath(cardShape(card)!, box),
        fill,
        boardHexColor(card.extra['stroke']) ?? look.colors.outline,
        boardShapeLine(card),
      );
      return _lines(lines, style, room, centred: true);
    }
    final shape = look.shapes[card.id]!;
    final path = shape.getOuterPath(box, textDirection: TextDirection.ltr);
    if (!isPlainText(card)) {
      canvas.drawShadow(path, look.colors.shadow, kElevation1, fill.a < 1);
    }
    canvas.drawPath(path, Paint()..color = fill);
    if (isPicture(card) && picture != null) {
      paintBoardPicture(canvas, card, picture);
    } else if (card.type == 'record') {
      _record(card, box, style);
    } else if (card.type == 'person') {
      _person(card, room, lines, picture);
    } else {
      _lines(lines, style, room, centred: cardShape(card) != null);
    }
    shape.paint(canvas, box, textDirection: TextDirection.ltr);
    if (boardFrame(card, look.colors) case final frame?) {
      canvas.save();
      canvas.translate(card.x.toDouble(), card.y.toDouble());
      frame.paint(canvas, Size(card.w.toDouble(), card.h.toDouble()));
      canvas.restore();
    }
  }

  // [BoardLinesView], drawn.
  void _lines(
    List<BoardLine> lines,
    TextStyle style,
    Rect room, {
    bool centred = false,
  }) {
    if (room.width <= 0 || room.height <= 0) return;
    canvas.save();
    canvas.clipRect(room);
    if (centred && lines.length == 1 && lines.single.icon == null) {
      final line = lines.single;
      final painter = _painter(line.text, style, line.maxLines, room.width);
      painter
        ..paint(
          canvas,
          Offset(
            room.center.dx - painter.width / 2,
            // Too much text starts at the top.
            room.top + math.max(0, (room.height - painter.height) / 2),
          ),
        )
        ..dispose();
      canvas.restore();
      return;
    }
    var top = room.top;
    for (final line in lines) {
      final at = Rect.fromLTRB(room.left, top, room.right, room.bottom);
      if (line.icon case final icon?) {
        final glyph = _icon(icon, kIconDense);
        final text = _painter(
          line.text,
          style,
          line.maxLines,
          room.width - kIconDense - boardIconGap,
        );
        final height = math.max(kIconDense, text.height);
        glyph
          ..paint(canvas, at.topLeft + Offset(0, (height - kIconDense) / 2))
          ..dispose();
        text
          ..paint(
            canvas,
            at.topLeft +
                Offset(kIconDense + boardIconGap, (height - text.height) / 2),
          )
          ..dispose();
        top += height;
      } else if (line.badge case final badge?) {
        final (ground, color) = boardBadgeColors(badge, look.colors);
        final text = _painter(
          line.text,
          style.copyWith(color: color),
          line.maxLines,
          room.width - boardBadgePadding.horizontal,
        );
        final size = boardBadgePadding.inflateSize(text.size);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            at.topLeft & size,
            const Radius.circular(kRadiusSmall),
          ),
          Paint()..color = ground,
        );
        text
          ..paint(canvas, boardBadgePadding.topLeft + at.topLeft)
          ..dispose();
        top += size.height;
      } else {
        top += words(line.text, style, at, lines: line.maxLines);
      }
    }
    canvas.restore();
  }

  TextPainter _icon(IconData icon, double size) => TextPainter(
    text: TextSpan(
      text: String.fromCharCode(icon.codePoint),
      style: TextStyle(
        fontFamily: icon.fontFamily,
        package: icon.fontPackage,
        fontSize: size,
        height: 1,
        leadingDistribution: TextLeadingDistribution.even,
        color: look.icon,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  // A record: its name on a band, then a row of 20 each, with a line where a
  // section starts.
  void _record(BoardCard card, Rect box, TextStyle style) {
    const height = 20.0;
    canvas.save();
    canvas.clipRect(box);
    Rect row(int i) =>
        Rect.fromLTWH(box.left, box.top + i * height, box.width, height);
    Rect room(int i) =>
        const EdgeInsets.symmetric(horizontal: kSpace8).deflateRect(row(i));
    canvas.drawRect(
      row(0),
      Paint()..color = look.colors.surfaceContainerHighest,
    );
    words(
      card.text ?? '',
      style.copyWith(fontWeight: FontWeight.bold),
      room(0),
      lines: 1,
      middle: true,
    );
    final rows = card.extra['rows'], sections = card.extra['sections'];
    for (final (i, text) in (rows is List ? rows : const []).indexed) {
      final divided = sections is List && sections.contains(i);
      if (divided) {
        canvas.drawRect(
          Rect.fromLTWH(box.left, row(i + 1).top, box.width, 1),
          Paint()..color = look.colors.outlineVariant,
        );
      }
      // The line takes its height from the row, as a border does.
      words(
        '$text',
        look.small,
        EdgeInsets.only(top: divided ? 1 : 0).deflateRect(room(i + 1)),
        lines: 1,
        middle: true,
      );
    }
    canvas.restore();
  }

  // A person: the picture, the shape for their sex and the name, then the
  // birth line and the dates, as many as there is room for.
  void _person(
    BoardCard card,
    Rect room,
    List<BoardLine> lines,
    ui.Image? picture,
  ) {
    if (room.width <= 0 || room.height <= 0) return;
    canvas.save();
    canvas.clipRect(room);
    if (picture != null) {
      final round = room.topLeft & const Size.square(2 * _portrait);
      canvas.save();
      canvas.clipPath(Path()..addOval(round));
      paintImage(
        canvas: canvas,
        rect: round,
        image: picture,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
      );
      canvas.restore();
      room = Rect.fromLTRB(
        round.right + kSpace8,
        room.top,
        room.right,
        room.bottom,
      );
    }
    final small = look.small.copyWith(color: look.colors.onSurfaceVariant);
    final name = look.name.copyWith(color: look.colors.onSurface);
    final below = [
      if (lines.length > 1)
        for (final line in lines.skip(1)) line.text
      else
        ...boardPersonLines(card, null),
    ];
    double height(TextStyle style) {
      final painter = _painter('Ag', style, 1, double.infinity);
      final height = painter.height;
      painter.dispose();
      return height;
    }

    var titleLines = 2;
    if (card.extra['lines'] case final List own when own.isNotEmpty) {
      final head = height(name), line = height(small);
      if (2 * head + below.length * line > room.height) titleLines = 1;
      final fit = ((room.height - head * titleLines) / line).floor();
      if (fit < below.length) below.length = math.max(0, fit);
    }
    var left = room.left;
    if (boardMark(card, look.colors) case (:final painter, label: _)?) {
      canvas.save();
      canvas.translate(left, room.top + kSpace4);
      painter.paint(canvas, const Size.square(kBoardMark));
      canvas.restore();
      left += kBoardMark + kSpace4;
    }
    var top =
        room.top +
        words(
          lines.first.text,
          name,
          Rect.fromLTRB(left, room.top, room.right, room.bottom),
          lines: titleLines,
        );
    for (final line in below) {
      top += words(
        line,
        small,
        Rect.fromLTRB(room.left, top, room.right, room.bottom),
        lines: 1,
      );
    }
    canvas.restore();
  }
}

/// The radius of the picture on a person's card.
const _portrait = 20.0;

/// Where a picture card shows its picture: inside the card's margin and
/// padding, as on the board.
Rect boardPictureArea(BoardCard card) =>
    boardCardPadding(card).deflateRect(boardCardBox(card));

/// The whole picture of [card] in board units: its area, or more when the
/// card shows only a part (the crop).
Rect boardPictureBox(BoardCard card) {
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
    rect: boardPictureBox(card),
    image: picture,
    fit: BoxFit.cover,
    colorFilter: pictureGrey(card) ? pictureGreyFilter : null,
    filterQuality: FilterQuality.medium,
  );
  canvas.restore();
}
