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

BoardEdge edgeWithStyle(BoardEdge edge, {String? head, String? tail, String? style}) {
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
  if (head != null && !ends.contains(head)) throw ArgumentError.value(head, 'head');
  if (tail != null && !ends.contains(tail)) throw ArgumentError.value(tail, 'tail');
  if (style != null && !styles.contains(style)) {
    throw ArgumentError.value(style, 'style');
  }
  return BoardEdge(
    id: edge.id,
    from: edge.from,
    to: edge.to,
    label: edge.label,
    extra: {
      ...edge.extra,
      'head': ?head,
      'tail': ?tail,
      'style': ?style,
    },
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
List<(double, double)>? edgeRoute(BoardEdge edge, EdgeBox a, EdgeBox b) {
  final ca = (a.x + a.w / 2, a.y + a.h / 2);
  final cb = (b.x + b.w / 2, b.y + b.h / 2);
  final points = [ca, ...edgeViaPoints(edge, a.x, a.y, b.x, b.y), cb];
  (double, double) border(
    EdgeBox r,
    (double, double) c,
    (double, double) toward,
  ) {
    final dx = toward.$1 - c.$1;
    final dy = toward.$2 - c.$2;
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
  final tail = border(a, ca, points[1]);
  final tip = border(b, cb, points[points.length - 2]);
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

EdgeBox edgeBoxOf(BoardCard card) => (
  x: card.x.toDouble(),
  y: card.y.toDouble(),
  w: card.w.toDouble(),
  h: card.h.toDouble(),
);
