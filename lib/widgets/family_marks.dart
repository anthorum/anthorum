import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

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
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final r = (Offset.zero & size).deflate(1);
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

  @override
  bool shouldRepaint(covariant _SexPainter old) =>
      old.sex != sex || old.color != color;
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
