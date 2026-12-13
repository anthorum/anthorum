// Layout rules for generated diagrams (flowchart, mind map, ER): what a user
// expects to see, checked on the board geometry the whiteboard draws.
import 'package:test/test.dart';
import 'package:tylog_core/tylog_core.dart';

import 'diagram_samples.dart';

typedef P = (double, double);

bool _boxesOverlap(EdgeBox a, EdgeBox b, double gap) =>
    a.x < b.x + b.w + gap &&
    b.x < a.x + a.w + gap &&
    a.y < b.y + b.h + gap &&
    b.y < a.y + a.h + gap;

double _cross(P o, P a, P b) =>
    (a.$1 - o.$1) * (b.$2 - o.$2) - (a.$2 - o.$2) * (b.$1 - o.$1);

/// Proper crossing of two segments (touching ends do not count).
bool _segmentsCross(P a, P b, P c, P d) {
  final d1 = _cross(c, d, a);
  final d2 = _cross(c, d, b);
  final d3 = _cross(a, b, c);
  final d4 = _cross(a, b, d);
  return ((d1 > 1e-6 && d2 < -1e-6) || (d1 < -1e-6 && d2 > 1e-6)) &&
      ((d3 > 1e-6 && d4 < -1e-6) || (d3 < -1e-6 && d4 > 1e-6));
}

/// Does segment a-b pass through the inside of [box] (shrunk by [inset])?
bool _segmentHitsBox(P a, P b, EdgeBox box, double inset) {
  final x0 = box.x + inset, x1 = box.x + box.w - inset;
  final y0 = box.y + inset, y1 = box.y + box.h - inset;
  if (x0 >= x1 || y0 >= y1) return false;
  // Liang-Barsky clip.
  var t0 = 0.0, t1 = 1.0;
  final dx = b.$1 - a.$1, dy = b.$2 - a.$2;
  for (final (p, q) in [
    (-dx, a.$1 - x0),
    (dx, x1 - a.$1),
    (-dy, a.$2 - y0),
    (dy, y1 - a.$2),
  ]) {
    if (p == 0) {
      if (q < 0) return false;
    } else {
      final t = q / p;
      if (p < 0) {
        if (t > t1) return false;
        if (t > t0) t0 = t;
      } else {
        if (t < t0) return false;
        if (t < t1) t1 = t;
      }
    }
  }
  return t0 < t1;
}

class _Drawn {
  _Drawn(this.board) {
    for (final c in board.cards) {
      boxes[c.id] = edgeBoxOf(c);
    }
    for (final e in board.edges) {
      routes[e.id] = edgeRoute(e, boxes[e.from]!, boxes[e.to]!)!;
    }
  }
  final Board board;
  final boxes = <String, EdgeBox>{};
  final routes = <String, List<P>>{};

  List<String> overlaps() => [
    for (var i = 0; i < board.cards.length; i++)
      for (var j = i + 1; j < board.cards.length; j++)
        if (_boxesOverlap(
          boxes[board.cards[i].id]!,
          boxes[board.cards[j].id]!,
          8,
        ))
          '${board.cards[i].text} / ${board.cards[j].text}',
  ];

  List<String> edgesThroughCards() => [
    for (final e in board.edges)
      for (final c in board.cards)
        if (c.id != e.from && c.id != e.to)
          for (var k = 0; k + 1 < routes[e.id]!.length; k++)
            if (_segmentHitsBox(
              routes[e.id]![k],
              routes[e.id]![k + 1],
              boxes[c.id]!,
              1,
            ))
              '${e.from}->${e.to} through ${c.text}',
  ];

  int crossings() {
    var n = 0;
    final edges = board.edges;
    for (var i = 0; i < edges.length; i++) {
      for (var j = i + 1; j < edges.length; j++) {
        final a = routes[edges[i].id]!;
        final b = routes[edges[j].id]!;
        for (var s = 0; s + 1 < a.length; s++) {
          for (var t = 0; t + 1 < b.length; t++) {
            if (_segmentsCross(a[s], a[s + 1], b[t], b[t + 1])) n++;
          }
        }
      }
    }
    return n;
  }

  /// Edge labels (drawn at the middle of the route) that sit on a card.
  List<String> labelsOnCards() {
    final hits = <String>[];
    for (final e in board.edges) {
      if (e.label.isEmpty) continue;
      final r = routes[e.id]!;
      final mid = r.length.isEven
          ? (
              (r[r.length ~/ 2 - 1].$1 + r[r.length ~/ 2].$1) / 2,
              (r[r.length ~/ 2 - 1].$2 + r[r.length ~/ 2].$2) / 2,
            )
          : r[r.length ~/ 2];
      final w = 7.0 * e.label.length + 8;
      final label = (x: mid.$1 - w / 2, y: mid.$2 - 9, w: w, h: 18.0);
      for (final c in board.cards) {
        if (_boxesOverlap(label, boxes[c.id]!, 0)) {
          hits.add('${e.label} on ${c.text}');
        }
      }
    }
    return hits;
  }
}

/// Crossings a careful hand drawing of each sample still needs.
const _crossingBudget = <String, int>{
  'flow_login': 0,
  'flow_order': 0,
  'flow_pipeline_lr': 0,
  'flow_triage': 0,
  'mindmap_thesis': 0,
  'er_lab': 0,
};

void main() {
  for (final MapEntry(key: name, value: source) in allMermaidSamples.entries) {
    group(name, () {
      final diagram = parseMermaid(source);
      final drawn = _Drawn(mermaidBoard(diagram));
      final horizontal = diagram.direction == 'LR' || diagram.direction == 'RL';
      double depth(String id) =>
          horizontal ? drawn.boxes[id]!.x : drawn.boxes[id]!.y;
      double cross(String id) =>
          horizontal ? drawn.boxes[id]!.y : drawn.boxes[id]!.x;

      test('no two boxes overlap', () => expect(drawn.overlaps(), isEmpty));
      test(
        'no line runs through another box',
        () => expect(drawn.edgesThroughCards(), isEmpty),
      );
      test(
        'no label sits on a box',
        () => expect(drawn.labelsOnCards(), isEmpty),
      );
      test('lines cross at most the budget', () {
        expect(drawn.crossings(), lessThanOrEqualTo(_crossingBudget[name]!));
      });
      test('the first node written starts the drawing', () {
        // Nothing is above the first node, and a node that something points
        // to sits below it.
        final first = diagram.nodes.first.id;
        final pointedTo = {for (final e in diagram.edges) e.to};
        for (final node in diagram.nodes) {
          if (node.id == first) continue;
          final below = pointedTo.contains(node.id)
              ? greaterThan(depth(first))
              : greaterThanOrEqualTo(depth(first));
          expect(
            depth(node.id),
            below,
            reason: '${node.label} is not below the start',
          );
        }
      });
      test('most edges point forward', () {
        // Only loop-back edges may point back; a DAG sample has none.
        final backward = [
          for (final e in diagram.edges)
            if (depth(e.to) <= depth(e.from)) '${e.from}->${e.to}',
        ];
        expect(
          backward.length,
          lessThanOrEqualTo(
            name == 'flow_login' ||
                    name == 'flow_triage' ||
                    name == 'flow_pipeline_lr'
                ? 1
                : 0,
          ),
          reason: '$backward',
        );
      });
      if (diagram.kind == 'mindmap') {
        test('children keep their written order and stay with their parent', () {
          final children = <String, List<String>>{};
          for (final e in diagram.edges) {
            children.putIfAbsent(e.from, () => []).add(e.to);
          }
          for (final kids in children.values) {
            final placed = [...kids]
              ..sort((a, b) => cross(a).compareTo(cross(b)));
            expect(placed, kids);
          }
          // Branch blocks don't interleave: each parent's children are one run.
          final byDepth = <double, List<String>>{};
          for (final n in diagram.nodes) {
            byDepth.putIfAbsent(depth(n.id), () => []).add(n.id);
          }
          final parentOf = {for (final e in diagram.edges) e.to: e.from};
          for (final row in byDepth.values) {
            row.sort((a, b) => cross(a).compareTo(cross(b)));
            final runs = <String>[];
            for (final id in row) {
              final p = parentOf[id] ?? '';
              if (runs.isEmpty || runs.last != p) runs.add(p);
            }
            expect(
              runs.toSet().length,
              runs.length,
              reason: 'interleaved: $row',
            );
          }
        });
        test('a parent sits between its first and last child', () {
          final children = <String, List<String>>{};
          for (final e in diagram.edges) {
            children.putIfAbsent(e.from, () => []).add(e.to);
          }
          for (final MapEntry(key: parent, value: kids) in children.entries) {
            final mid = cross(parent) + drawn.boxes[parent]!.h / 2;
            final lo = kids
                .map((k) => cross(k))
                .reduce((a, b) => a < b ? a : b);
            final hi = kids
                .map((k) => cross(k) + drawn.boxes[k]!.h)
                .reduce((a, b) => a > b ? a : b);
            expect(mid, inInclusiveRange(lo, hi));
          }
        });
      }
    });
  }

  test('a moved box gets a straight line again', () {
    final board = mermaidBoard(parseMermaid(flowchartSamples['flow_order']!));
    final edge = board.edges.firstWhere(
      (e) => e.extra['via'] != null && (e.extra['via'] as List).length > 2,
    );
    final from = board.cards.firstWhere((c) => c.id == edge.from);
    final to = board.cards.firstWhere((c) => c.id == edge.to);
    expect(
      edgeRoute(edge, edgeBoxOf(from), edgeBoxOf(to))!.length,
      greaterThan(2),
    );
    final moved = (
      x: from.x + 40.0,
      y: from.y.toDouble(),
      w: from.w.toDouble(),
      h: from.h.toDouble(),
    );
    expect(edgeRoute(edge, moved, edgeBoxOf(to)), hasLength(2));
  });

  test('BT draws bottom-up and RL right-to-left', () {
    final bt = mermaidBoard(parseMermaid('flowchart BT\nA-->B'));
    final rl = mermaidBoard(parseMermaid('flowchart RL\nA-->B'));
    double at(Board b, String id, bool x) {
      final c = b.cards.firstWhere((c) => c.id == id);
      return (x ? c.x : c.y).toDouble();
    }

    expect(at(bt, 'A', false), greaterThan(at(bt, 'B', false)));
    expect(at(rl, 'A', true), greaterThan(at(rl, 'B', true)));
  });

  test('a 300-node flowchart lays out in under two seconds', () {
    final lines = ['flowchart TD'];
    for (var i = 1; i < 300; i++) {
      lines.add('n${(i - 1) ~/ 3} --> n$i');
      if (i % 7 == 0) lines.add('n${i ~/ 2} --> n$i');
    }
    final watch = Stopwatch()..start();
    final drawn = _Drawn(mermaidBoard(parseMermaid(lines.join('\n'))));
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    expect(drawn.overlaps(), isEmpty);
  });
}
