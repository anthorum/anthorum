import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'constants.dart';

/// The time axis of a family tree drawn by birth year, read from its year
/// cards: where each year is, and how far the tree reaches across.
class FamilyYearAxis {
  const FamilyYearAxis._(
    this.alongX,
    this._year,
    this._at,
    this.first,
    this.last,
    this.low,
    this.high,
  );

  /// Oldest on the left (vertical lines), else at the top.
  final bool alongX;
  final int _year, first, last;
  final double _at;

  /// The tree's reach across the lines.
  final double low, high;

  static FamilyYearAxis? of(Board board) {
    final cards = [
      for (final c in board.cards)
        if (c.extra['role'] == 'year') c,
    ];
    if (cards.isEmpty) return null;
    final alongX = cards.first.extra['axis'] == 'x';
    final years = [for (final c in cards) int.parse(c.text!)];
    var low = double.infinity, high = double.negativeInfinity;
    for (final c in board.cards) {
      final from = (alongX ? c.y : c.x).toDouble();
      low = math.min(low, from);
      high = math.max(high, from + (alongX ? c.h : c.w));
    }
    return FamilyYearAxis._(
      alongX,
      years.first,
      (alongX ? cards.first.x : cards.first.y).toDouble(),
      years.reduce(math.min),
      years.reduce(math.max),
      low,
      high,
    );
  }

  double get _spacing => familyYearSpacing(
    alongX ? FamilyDirection.right : FamilyDirection.down,
  );

  /// The board position of [year] along the time axis.
  double at(int year) => _at + (year - _year) * _spacing;

  /// Years between lines that keeps them at least 56 px apart at [zoom].
  int step(double zoom) => const [
    10,
    20,
    50,
  ].firstWhere((s) => s * _spacing * zoom >= 56, orElse: () => 100);

  Iterable<int> ticks(double zoom) sync* {
    final s = step(zoom);
    for (var y = (first / s).ceil() * s; y <= last; y += s) {
      yield y;
    }
  }
}

/// A dotted line for every tick across the whole tree, behind its cards.
/// Painted in board coordinates moved by [origin], only inside [view].
class FamilyYearLines extends CustomPainter {
  FamilyYearLines(this.axis, this.zoom, this.view, this.origin, this.color);
  final FamilyYearAxis axis;
  final double zoom, origin;
  final Rect view;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // Dots and widths stay the same on screen at any zoom.
    final dash = 2 / zoom, period = 6 / zoom;
    final from = math.max(axis.low, axis.alongX ? view.top : view.left);
    final to = math.min(axis.high, axis.alongX ? view.bottom : view.right);
    final start = axis.low + ((from - axis.low) / period).floor() * period;
    for (final year in axis.ticks(zoom)) {
      final at = axis.at(year) + origin;
      final paint = Paint()
        ..color = color
        ..strokeWidth = (year % 50 == 0 ? 2 : 1) / zoom;
      for (var c = start; c < to; c += period) {
        final a = c + origin, b = math.min(c + dash, axis.high) + origin;
        canvas.drawLine(
          axis.alongX ? Offset(at, a) : Offset(a, at),
          axis.alongX ? Offset(at, b) : Offset(b, at),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant FamilyYearLines old) => true;
}

/// The years pinned to the top edge (oldest left) or the left edge (oldest at
/// the top) of the visible area; follows pan and zoom.
class FamilyYearRuler extends StatelessWidget {
  const FamilyYearRuler({
    super.key,
    required this.axis,
    required this.transform,
    required this.origin,
  });
  final FamilyYearAxis axis;
  final TransformationController transform;
  final double origin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final height = scaler.scale(kSpace24);
    final width = scaler.scale(kSpace16 + kSpace24);
    final line = BorderSide(color: theme.colorScheme.outlineVariant);
    return IgnorePointer(
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          key: const Key('family-year-ruler'),
          width: axis.alongX ? double.infinity : width,
          height: axis.alongX ? height : double.infinity,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              border: axis.alongX
                  ? Border(bottom: line)
                  : Border(right: line),
            ),
            child: LayoutBuilder(
              builder: (context, box) => AnimatedBuilder(
                animation: transform,
                builder: (context, _) {
                  final m = transform.value;
                  final zoom = m.getMaxScaleOnAxis();
                  final shift = m.storage[axis.alongX ? 12 : 13];
                  final room = axis.alongX ? box.maxWidth : box.maxHeight;
                  return Stack(
                    children: [
                      for (final year in axis.ticks(zoom))
                        if ((axis.at(year) + origin) * zoom + shift
                            case final p when p >= 0 && p <= room)
                          Positioned(
                            left: axis.alongX ? p + kSpace4 : kSpace4,
                            top: axis.alongX ? kSpace4 : p - height / 2,
                            child: Text(
                              '$year',
                              key: ValueKey('board-year-$year'),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
