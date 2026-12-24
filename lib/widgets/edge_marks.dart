import 'dart:math' as math;
import 'dart:ui';

List<Offset> headPolygon(
  String head,
  Offset tip,
  Offset from, {
  double size = 12,
}) {
  final delta = tip - from;
  if (head == 'none' || delta == Offset.zero) return [];

  final direction = delta / delta.distance;
  var side = Offset(-direction.dy, direction.dx);
  if (side.dy < 0 || (side.dy == 0 && side.dx < 0)) side = -side;
  final base = tip - direction * size;
  final wing = side * (size / 2);
  if (head == 'compose' || head == 'aggregate') {
    return [tip, base - wing, tip - direction * (2 * size), base + wing];
  }
  return [tip, base - wing, base + wing];
}

/// The line of an arrow: solid, dashed or dotted. The canvas and the arrow
/// bar's menus draw with this.
void paintEdgeLine(
  Canvas canvas,
  List<Offset> points,
  String style,
  Paint paint,
) {
  if (style == 'solid') {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(path, paint);
    return;
  }
  final dash = style == 'dashed' ? 8.0 : 2.0;
  final gap = style == 'dashed' ? 5.0 : 4.0;
  for (var i = 0; i + 1 < points.length; i++) {
    final from = points[i];
    final length = (points[i + 1] - from).distance;
    if (length <= 0) continue;
    final unit = (points[i + 1] - from) / length;
    for (var d = 0.0; d < length; d += dash + gap) {
      canvas.drawLine(
        from + unit * d,
        from + unit * math.min(d + dash, length),
        paint,
      );
    }
  }
}

/// The mark at one end of an arrow, pointing from [from] to [tip]. The canvas
/// and the arrow bar's menus draw with this. [surface] fills hollow marks.
// Marks follow typst/packages/anthorum-diagram heads.typ and heads_crow.typ.
void paintEdgeEnd(
  Canvas canvas,
  String kind,
  Offset tip,
  Offset from, {
  required Color color,
  required Color surface,
}) {
  if (kind == 'none') return;
  const size = 10.0;
  final u = (tip - from) / (tip - from).distance;
  final p = Offset(-u.dy, u.dx);
  Offset at(double back, double side) => tip - u * back + p * side;
  final stroke = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5;
  final fill = Paint()..color = color;
  final hollow = Paint()..color = surface;
  if (kind == 'crow-one' ||
      kind == 'crow-many' ||
      kind == 'zero-one' ||
      kind == 'zero-many') {
    if (kind.endsWith('many')) {
      for (final s in const [-0.5, 0.0, 0.5]) {
        canvas.drawLine(at(size * 0.8, 0), at(0, size * s), stroke);
      }
    } else {
      canvas.drawLine(
        at(size * 0.35, size * 0.45),
        at(size * 0.35, -size * 0.45),
        stroke,
      );
    }
    if (kind.startsWith('zero')) {
      final c = at(size + size * 0.22, 0);
      canvas.drawCircle(c, size * 0.22, hollow);
      canvas.drawCircle(c, size * 0.22, stroke);
    }
    return;
  }
  if (kind == 'open') {
    canvas.drawLine(tip, at(size, size * 0.45), stroke);
    canvas.drawLine(tip, at(size, -size * 0.45), stroke);
    return;
  }
  final path = Path()
    ..addPolygon(headPolygon(kind, tip, from, size: size), true);
  final solid = kind == 'arrow' || kind == 'compose';
  canvas.drawPath(path, solid ? fill : hollow);
  canvas.drawPath(path, stroke);
}
