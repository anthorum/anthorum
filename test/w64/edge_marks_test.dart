// ignore_for_file: unnecessary_import

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/edge_marks.dart';

void expectPointsNear(List<Offset> actual, List<Offset> expected) {
  expect(actual, hasLength(expected.length));
  for (var i = 0; i < expected.length; i++) {
    expect(actual[i].dx, closeTo(expected[i].dx, 0.001));
    expect(actual[i].dy, closeTo(expected[i].dy, 0.001));
  }
}

void main() {
  group('headPolygon', () {
    test('points an arrow along the edge direction', () {
      expectPointsNear(
        headPolygon(
          'arrow',
          const Offset(100, 0),
          const Offset(0, 0),
          size: 12,
        ),
        [const Offset(100, 0), const Offset(88, -6), const Offset(88, 6)],
      );
    });

    test('points an arrow back toward from', () {
      expectPointsNear(
        headPolygon(
          'arrow',
          const Offset(0, 0),
          const Offset(100, 0),
          size: 12,
        ),
        [const Offset(0, 0), const Offset(12, -6), const Offset(12, 6)],
      );
    });

    test('returns a four point diamond for compose', () {
      final points = headPolygon(
        'compose',
        const Offset(100, 0),
        const Offset(0, 0),
        size: 10,
      );

      expect(points, hasLength(4));
      expect(points.first.dx, closeTo(100, 0.001));
      expect(points.first.dy, closeTo(0, 0.001));
      expect(points[2].dx, closeTo(80, 0.001));
      expect(points[2].dy, closeTo(0, 0.001));
    });

    test('none returns no points', () {
      expect(
        headPolygon('none', const Offset(100, 0), const Offset(0, 0)),
        isEmpty,
      );
    });

    test('unknown heads default to an arrow', () {
      expect(
        headPolygon('bogus', const Offset(100, 0), const Offset(0, 0)),
        hasLength(3),
      );
    });

    test('coincident tip and from return no points', () {
      expect(
        headPolygon('arrow', const Offset(1, 1), const Offset(1, 1)),
        isEmpty,
      );
    });
  });
}
