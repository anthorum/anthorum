import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'divider_spec.dart';

/// Draws a page divider: a plain, dashed or dotted line.
class DividerPainter extends CustomPainter {
  const DividerPainter(this.spec, this.color);

  final DividerSpec spec;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final dotted = spec.dash == 'dotted';
    final paint = Paint()
      ..color = color
      ..strokeWidth = spec.thickness
      ..strokeCap = dotted ? StrokeCap.round : StrokeCap.butt;
    final y = size.height / 2;
    if (spec.dash == 'solid') {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      return;
    }
    final on = dotted ? 1.0 : 6.0;
    final step = on + (dotted ? 3.0 : 4.0);
    for (var x = 0.0; x < size.width; x += step) {
      canvas.drawLine(
        Offset(x, y),
        Offset(math.min(x + on, size.width), y),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(DividerPainter old) =>
      old.spec.thickness != spec.thickness ||
      old.spec.dash != spec.dash ||
      old.color != color;
}
