import 'dart:math' as math;

import '../board.dart';
import '../tree_layout.dart';

typedef EdgeStyle = ({String head, String tail, String style});
EdgeStyle edgeStyleOf(BoardEdge edge) {
  const ends = {
    'none',
    'arrow',
    'open',
    'crow-one',
    'crow-many',
    'zero-one',
    'zero-many',
    'inherit',
    'compose',
    'aggregate',
  };
  const styles = {'solid', 'dashed', 'dotted'};

  String value(String key, Set<String> valid, String fallback) {
    final value = edge.extra[key];
    return value is String && valid.contains(value) ? value : fallback;
  }

  return (
    head: value('head', ends, 'arrow'),
    tail: value('tail', ends, 'none'),
    style: value('style', styles, 'solid'),
  );
}

BoardEdge edgeWithStyle(
  BoardEdge edge, {
  String? head,
  String? tail,
  String? style,
}) {
  const ends = {
    'none',
    'arrow',
    'open',
    'crow-one',
    'crow-many',
    'zero-one',
    'zero-many',
    'inherit',
    'compose',
    'aggregate',
  };
  const styles = {'solid', 'dashed', 'dotted'};
  if (head != null && !ends.contains(head)) {
    throw ArgumentError.value(head, 'head');
  }
  if (tail != null && !ends.contains(tail)) {
    throw ArgumentError.value(tail, 'tail');
  }
  if (style != null && !styles.contains(style)) {
    throw ArgumentError.value(style, 'style');
  }
  return BoardEdge(
    id: edge.id,
    from: edge.from,
    to: edge.to,
    label: edge.label,
    extra: {...edge.extra, 'head': ?head, 'tail': ?tail, 'style': ?style},
  );
}

/// Bend points for an edge that skips ranks: stored in the edge's extra with
/// the top-left corners its two cards had when it was laid out ('viaAt'), so
/// a card that was moved since gets a straight line again.
Map<String, Object?> edgeVia(
  List<(double, double)> via,
  TreePosition from,
  TreePosition to,
) => {
  'via': [
    for (final (x, y) in via) [x, y],
  ],
  'viaAt': [from.x, from.y, to.x, to.y],
};

/// The bend points of [edge] while its cards sit where it was laid out
/// ([fromX], [fromY], [toX], [toY] are their top-left corners); else empty.
List<(double, double)> edgeViaPoints(
  BoardEdge edge,
  double fromX,
  double fromY,
  double toX,
  double toY,
) {
  final via = edge.extra['via'];
  final at = edge.extra['viaAt'];
  if (via is! List || at is! List || at.length != 4) return const [];
  final now = [fromX, fromY, toX, toY];
  for (var i = 0; i < 4; i++) {
    final v = at[i];
    if (v is! num || (v - now[i]).abs() > 0.5) return const [];
  }
  return [
    for (final p in via)
      if (p is List && p.length == 2 && p[0] is num && p[1] is num)
        ((p[0] as num).toDouble(), (p[1] as num).toDouble()),
  ];
}

typedef EdgeBox = ({double x, double y, double w, double h});

/// The line the board draws for [edge] between boxes [a] and [b]: from the
/// border of [a] through the bend points to the border of [b]. Null when the
/// boxes share a center. The whiteboard and the layout tests both use it.
/// A card whose [cardShape] is `diamond`, `ellipse` or `triangle` is clipped
/// to that outline.
List<(double, double)>? edgeRoute(
  BoardEdge edge,
  EdgeBox a,
  EdgeBox b, {
  String? fromShape,
  String? toShape,
}) {
  final ca = (a.x + a.w / 2, a.y + a.h / 2);
  final cb = (b.x + b.w / 2, b.y + b.h / 2);
  final points = [ca, ...edgeViaPoints(edge, a.x, a.y, b.x, b.y), cb];
  (double, double) border(
    EdgeBox r,
    (double, double) c,
    (double, double) toward,
    String? shape,
  ) {
    final dx = toward.$1 - c.$1;
    final dy = toward.$2 - c.$2;
    if (shape == 'diamond' && r.w > 0 && r.h > 0) {
      final t = 1 / (dx.abs() / (r.w / 2) + dy.abs() / (r.h / 2));
      return t >= 1 ? toward : (c.$1 + dx * t, c.$2 + dy * t);
    }
    if (shape == 'ellipse' && r.w > 0 && r.h > 0) {
      final x = dx / (r.w / 2), y = dy / (r.h / 2);
      final t = 1 / math.sqrt(x * x + y * y);
      return t >= 1 ? toward : (c.$1 + dx * t, c.$2 + dy * t);
    }
    if (shape == 'triangle' && r.w > 0 && r.h > 0) {
      // Point up: the base, and two sides where 2|x| / w - y / h = 1/2, from
      // the middle of the box.
      var t = dy > 1e-9 ? (r.h / 2) / dy : double.infinity;
      final side = 2 * dx.abs() / r.w - dy / r.h;
      if (side > 1e-9) t = math.min(t, 0.5 / side);
      return t >= 1 ? toward : (c.$1 + dx * t, c.$2 + dy * t);
    }
    final t = [
      if (dx.abs() > 1e-9) (r.w / 2) / dx.abs(),
      if (dy.abs() > 1e-9) (r.h / 2) / dy.abs(),
    ].fold<double>(double.infinity, (m, v) => v < m ? v : m);
    return t >= 1 ? toward : (c.$1 + dx * t, c.$2 + dy * t);
  }

  double dist((double, double) p, (double, double) q) {
    final dx = p.$1 - q.$1;
    final dy = p.$2 - q.$2;
    return dx * dx + dy * dy;
  }

  if (dist(points[0], points[1]) == 0 ||
      dist(points[points.length - 2], points.last) == 0) {
    return null;
  }
  final tail = border(a, ca, points[1], fromShape);
  final tip = border(b, cb, points[points.length - 2], toShape);
  points[0] = tail;
  points[points.length - 1] = tip;
  // A bend point on a card's border repeats the clipped end.
  for (var i = points.length - 2; i > 0; i--) {
    if (dist(points[i], points[i - 1]) < 1 ||
        dist(points[i], points[i + 1]) < 1) {
      points.removeAt(i);
    }
  }
  if (dist(points.first, points.last) == 0 && points.length == 2) return null;
  return points;
}

/// The outline a card is drawn with: `diamond`, `stadium`, `circle`, `round`,
/// `rect`, `ellipse`, `triangle`, or null (box).
String? cardShape(BoardCard card) => switch (card.extra['shape']) {
  final String s
      when const {
        'diamond',
        'stadium',
        'circle',
        'round',
        'rect',
        'ellipse',
        'triangle',
      }.contains(s) =>
    s,
  _ => null,
};

EdgeBox edgeBoxOf(BoardCard card) => (
  x: card.x.toDouble(),
  y: card.y.toDouble(),
  w: card.w.toDouble(),
  h: card.h.toDouble(),
);

/// Where an edge's label sits: [at] of the way along the longest part of
/// [route] (the gap the line crosses, clear of the boxes at its ends).
(double, double) routeMidpoint(
  List<(double, double)> route, {
  double at = 0.5,
}) {
  var best = 0;
  var bestLength = -1.0;
  for (var i = 0; i + 1 < route.length; i++) {
    final dx = route[i + 1].$1 - route[i].$1;
    final dy = route[i + 1].$2 - route[i].$2;
    final l = math.sqrt(dx * dx + dy * dy);
    if (l > bestLength + 0.5) {
      best = i;
      bestLength = l;
    }
  }
  final a = route[best];
  final b = route[best + 1];
  return (a.$1 + (b.$1 - a.$1) * at, a.$2 + (b.$2 - a.$2) * at);
}

/// How far along its line an edge's label sits: 0.5, or `labelAt` from the
/// edge's extra (the two arrows of a loop put theirs apart).
double edgeLabelAt(BoardEdge edge) => switch (edge.extra['labelAt']) {
  final num v when v > 0 && v < 1 => v.toDouble(),
  _ => 0.5,
};
