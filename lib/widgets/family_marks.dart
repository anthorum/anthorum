import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/constants.dart';

/// The genealogy shape before a name: square (male), circle (female),
/// diamond (not given).
class FamilySexMark extends StatelessWidget {
  const FamilySexMark(this.sex, {super.key});

  /// `male`, `female` or `unknown`.
  final String sex;

  @override
  Widget build(BuildContext context) => Semantics(
    label: sex == 'unknown' ? 'sex not given' : sex,
    child: CustomPaint(
      size: const Size.square(10),
      painter: _SexPainter(sex, Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

class _SexPainter extends CustomPainter {
  _SexPainter(this.sex, this.color);
  final String sex;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    paintFamilySex(canvas, Offset.zero & size, sex, color);
  }

  @override
  bool shouldRepaint(covariant _SexPainter old) =>
      old.sex != sex || old.color != color;
}

/// Draws the shape of [FamilySexMark] in [box].
void paintFamilySex(Canvas canvas, Rect box, String sex, Color color) {
  final paint = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5;
  final r = box.deflate(1);
  switch (sex) {
    case 'male':
      canvas.drawRect(r, paint);
    case 'female':
      canvas.drawOval(r, paint);
    default:
      canvas.drawPath(
        Path()..addPolygon([
          r.topCenter,
          r.centerRight,
          r.bottomCenter,
          r.centerLeft,
        ], true),
        paint,
      );
  }
}

/// Square brackets in the margin left and right of an adopted person's card.
class FamilyBracketsPainter extends CustomPainter {
  FamilyBracketsPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (final (x, tick) in [(1.0, 6.0), (size.width - 1, -6.0)]) {
      canvas.drawPath(
        Path()..addPolygon([
          Offset(x + tick, 1),
          Offset(x, 1),
          Offset(x, size.height - 1),
          Offset(x + tick, size.height - 1),
        ], false),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant FamilyBracketsPainter old) => old.color != color;
}

const _ring = 5.0;

/// The room [paintFamilySign] takes.
Size familySignSize(String sign) =>
    Size(2 * _ring + (sign == 'partners' ? 12 : 6), 2 * _ring + 2);

/// A couple's sign centred on [at]: two joined rings (`married`), with a
/// stroke through them (`divorced`), or apart (`partners`). Painted, because
/// phone fonts lack the Unicode signs.
void paintFamilySign(Canvas canvas, Offset at, String sign, Color color) {
  final paint = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5;
  final half = familySignSize(sign).width / 2 - _ring;
  canvas
    ..drawCircle(at.translate(-half, 0), _ring, paint)
    ..drawCircle(at.translate(half, 0), _ring, paint);
  if (sign == 'divorced') {
    final d = const Offset(math.sqrt1_2, -math.sqrt1_2) * (_ring + 3);
    canvas.drawLine(at - d, at + d, paint);
  }
}

/// A couple's sign with its years at [middle] of their line, which runs from
/// [from] to [to]: on a level line the years stand under the sign, else beside
/// it. Gives what draws it, for after every line.
VoidCallback familySignLabel(
  Canvas canvas, {
  required String sign,
  required String label,
  required TextStyle style,
  required Offset middle,
  required Offset from,
  required Offset to,
  required ColorScheme colors,
}) {
  final text = TextPainter(
    text: TextSpan(
      text: label,
      style: style.copyWith(color: colors.onSurface),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  final rings = familySignSize(sign);
  final level = (to.dx - from.dx).abs() >= (to.dy - from.dy).abs();
  final gap = label.isEmpty ? 0.0 : kSpace4;
  final at = level ? middle : middle.translate(-(gap + text.width) / 2, 0);
  final words = level
      ? Offset(middle.dx - text.width / 2, middle.dy + rings.height / 2 + 1)
      : Offset(at.dx + rings.width / 2 + gap, middle.dy - text.height / 2);
  return () {
    final fill = Paint()..color = colors.surface;
    canvas.drawRect(
      Rect.fromCenter(center: at, width: rings.width + 4, height: rings.height),
      fill,
    );
    paintFamilySign(canvas, at, sign, colors.onSurfaceVariant);
    if (label.isNotEmpty) {
      canvas.drawRect(words & text.size, fill);
      text.paint(canvas, words);
    }
    text.dispose();
  };
}
