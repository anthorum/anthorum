// Layout rules checked on the geometry of class and state boards.
import 'package:anthorum_core/anthorum_core.dart';

bool _overlap(EdgeBox a, EdgeBox b, double gap) =>
    a.x < b.x + b.w + gap &&
    b.x < a.x + a.w + gap &&
    a.y < b.y + b.h + gap &&
    b.y < a.y + a.h + gap;

/// Does segment a-b pass through the inside of [box]? Sampled.
bool _hits((double, double) a, (double, double) b, EdgeBox box) {
  for (var k = 0; k <= 400; k++) {
    final x = a.$1 + (b.$1 - a.$1) * k / 400;
    final y = a.$2 + (b.$2 - a.$2) * k / 400;
    if (x > box.x + 1 &&
        x < box.x + box.w - 1 &&
        y > box.y + 1 &&
        y < box.y + box.h - 1) {
      return true;
    }
  }
  return false;
}

/// Overlapping cards, lines through cards, covered labels, cards outside
/// their frame. Point cards are anchors: not drawn.
List<String> layoutProblems(Board board) {
  final problems = <String>[];
  final cards = {for (final c in board.cards) c.id: c};
  final real = [
    for (final c in board.cards)
      if (c.type != 'point') c,
  ];
  for (var i = 0; i < real.length; i++) {
    for (var j = i + 1; j < real.length; j++) {
      if (_overlap(edgeBoxOf(real[i]), edgeBoxOf(real[j]), 8)) {
        problems.add('${real[i].id} overlaps ${real[j].id}');
      }
    }
  }
  final labels = <(String, EdgeBox)>[];
  for (final e in board.edges) {
    final from = cards[e.from]!;
    final to = cards[e.to]!;
    final route = edgeRoute(
      e,
      edgeBoxOf(from),
      edgeBoxOf(to),
      fromShape: cardShape(from),
      toShape: cardShape(to),
    );
    if (route == null) {
      problems.add('${e.from}->${e.to} is not drawn');
      continue;
    }
    for (final c in real) {
      if (c.id == e.from || c.id == e.to) continue;
      for (var k = 0; k + 1 < route.length; k++) {
        if (_hits(route[k], route[k + 1], edgeBoxOf(c))) {
          problems.add('${e.from}->${e.to} through ${c.id}');
          break;
        }
      }
    }
    if (e.label.isEmpty) continue;
    final (x, y) = routeMidpoint(route, at: edgeLabelAt(e));
    final w = 7.0 * e.label.length + 8;
    labels.add((e.label, (x: x - w / 2, y: y - 9, w: w, h: 18.0)));
  }
  for (var i = 0; i < labels.length; i++) {
    for (final c in real) {
      if (_overlap(labels[i].$2, edgeBoxOf(c), 0)) {
        problems.add('label ${labels[i].$1} on ${c.id}');
      }
    }
    for (var j = i + 1; j < labels.length; j++) {
      if (_overlap(labels[i].$2, labels[j].$2, 0)) {
        problems.add('label ${labels[i].$1} on ${labels[j].$1}');
      }
    }
  }
  final frames = {for (final f in board.frames) f.id: f};
  for (final c in real) {
    final f = frames[c.frame];
    if (f == null) continue;
    if (c.x < f.x ||
        c.y < f.y + 24 ||
        c.x + c.w > f.x + f.w ||
        c.y + c.h > f.y + f.h) {
      problems.add('${c.id} outside ${f.id}');
    }
  }
  return problems;
}
