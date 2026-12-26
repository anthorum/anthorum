// Layout rules for generated diagrams (flowchart, mind map, ER): what a user
// expects to see, checked on the board geometry the whiteboard draws.
import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/diagram_samples.dart';
import '../support/timing.dart';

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
      final shapes = {for (final c in board.cards) c.id: cardShape(c)};
      routes[e.id] = edgeRoute(
        e,
        boxes[e.from]!,
        boxes[e.to]!,
        fromShape: shapes[e.from],
        toShape: shapes[e.to],
      )!;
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

  /// Two edge labels that cover each other.
  List<String> labelsOnLabels() {
    final boxes = <(String, EdgeBox)>[];
    for (final e in board.edges) {
      if (e.label.isEmpty) continue;
      final mid = routeMidpoint(routes[e.id]!, at: edgeLabelAt(e));
      final w = 7.0 * e.label.length + 8;
      boxes.add((e.label, (x: mid.$1 - w / 2, y: mid.$2 - 9, w: w, h: 18.0)));
    }
    return [
      for (var i = 0; i < boxes.length; i++)
        for (var j = i + 1; j < boxes.length; j++)
          if (_boxesOverlap(boxes[i].$2, boxes[j].$2, 0))
            '${boxes[i].$1} / ${boxes[j].$1}',
    ];
  }

  /// Edge labels (drawn at the middle of the route) that sit on a card.
  List<String> labelsOnCards() {
    final hits = <String>[];
    for (final e in board.edges) {
      if (e.label.isEmpty) continue;
      final r = routes[e.id]!;
      final mid = routeMidpoint(r, at: edgeLabelAt(e));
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
  'flow_sync_groups': 0,
  'flow_thesis_nested_lr': 0,
  'mindmap_thesis': 0,
  'er_lab': 0,
  'flow_host_loop': 0,
};

/// Edges that close a loop, so they point back up.
const _loopsBack = <String, int>{
  'flow_login': 1,
  'flow_triage': 1,
  'flow_pipeline_lr': 1,
  'flow_host_loop': 2,
};

double _pointSegment(P p, P a, P b) {
  final dx = b.$1 - a.$1, dy = b.$2 - a.$2;
  final len = dx * dx + dy * dy;
  var t = len == 0 ? 0.0 : ((p.$1 - a.$1) * dx + (p.$2 - a.$2) * dy) / len;
  t = t.clamp(0.0, 1.0);
  final x = a.$1 + dx * t - p.$1, y = a.$2 + dy * t - p.$2;
  return math.sqrt(x * x + y * y);
}

/// Closest approach of the middle parts of two routes (ends excluded).
double _routeGap(List<P> a, List<P> b) {
  var best = double.infinity;
  List<P> inner(List<P> r) {
    final out = <P>[];
    for (var i = 0; i + 1 < r.length; i++) {
      for (var k = 1; k < 10; k++) {
        out.add((
          r[i].$1 + (r[i + 1].$1 - r[i].$1) * k / 10,
          r[i].$2 + (r[i + 1].$2 - r[i].$2) * k / 10,
        ));
      }
    }
    return out;
  }

  for (final p in inner(a)) {
    for (var i = 0; i + 1 < b.length; i++) {
      final d = _pointSegment(p, b[i], b[i + 1]);
      if (d < best) best = d;
    }
  }
  return best;
}

/// Subgraph frames: each card inside its own frames (below the title), a
/// nested frame inside its parent, no frame over a card or a frame that is
/// not its own, and no line between two outside cards through a frame.
List<String> _groupProblems(MermaidDiagram diagram, _Drawn drawn) {
  final board = drawn.board;
  final parent = {for (final g in diagram.groups) g.id: g.parent};
  final frames = {for (final f in board.frames) f.id: f};
  Set<String> chainOf(String? g) {
    final out = <String>{};
    while (g != null) {
      out.add(g);
      g = parent[g];
    }
    return out;
  }

  EdgeBox box(BoardFrame f) => (
    x: f.x.toDouble(),
    y: f.y.toDouble(),
    w: f.w.toDouble(),
    h: f.h.toDouble(),
  );
  bool within(EdgeBox inner, EdgeBox outer, {double top = 0}) =>
      inner.x >= outer.x &&
      inner.y >= outer.y + top &&
      inner.x + inner.w <= outer.x + outer.w &&
      inner.y + inner.h <= outer.y + outer.h;

  final problems = <String>[];
  if (frames.length != diagram.groups.length) problems.add('frame count');
  final members = <String, Set<String>>{};
  for (final c in board.cards) {
    final chain = chainOf(c.frame);
    for (final g in chain) {
      (members[g] ??= {}).add(c.id);
    }
    for (final g in frames.keys) {
      final f = box(frames[g]!);
      if (chain.contains(g)) {
        if (!within(drawn.boxes[c.id]!, f, top: 24)) {
          problems.add('${c.text} outside $g');
        }
      } else if (_boxesOverlap(drawn.boxes[c.id]!, f, 0)) {
        problems.add('${c.text} under $g');
      }
    }
  }
  for (final a in frames.values) {
    for (final b in frames.values) {
      if (a.id == b.id) continue;
      if (parent[a.id] == b.id && !within(box(a), box(b), top: 24)) {
        problems.add('${a.id} outside ${b.id}');
      }
      final related =
          chainOf(a.id).contains(b.id) || chainOf(b.id).contains(a.id);
      if (!related && _boxesOverlap(box(a), box(b), 0)) {
        problems.add('${a.id} overlaps ${b.id}');
      }
    }
  }
  for (final e in board.edges) {
    for (final f in frames.values) {
      final inside = members[f.id] ?? const {};
      if (inside.contains(e.from) || inside.contains(e.to)) continue;
      final r = drawn.routes[e.id]!;
      for (var k = 0; k + 1 < r.length; k++) {
        if (_segmentHitsBox(r[k], r[k + 1], box(f), 1)) {
          problems.add('${e.from}->${e.to} through ${f.id}');
        }
      }
    }
  }
  return problems;
}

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
      test(
        'no label covers another',
        () => expect(drawn.labelsOnLabels(), isEmpty),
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
      test('the two arrows of a loop stay apart', () {
        for (final e in diagram.edges) {
          final twins = diagram.edges.where(
            (t) => t.from == e.to && t.to == e.from,
          );
          for (final t in twins) {
            final a = drawn.board.edges[diagram.edges.indexOf(e)];
            final b = drawn.board.edges[diagram.edges.indexOf(t)];
            expect(
              _routeGap(drawn.routes[a.id]!, drawn.routes[b.id]!),
              greaterThanOrEqualTo(20),
              reason: '${e.from} <-> ${e.to}',
            );
          }
        }
      });
      test('decisions are diamonds, start and end stadiums', () {
        for (final n in diagram.nodes) {
          final card = drawn.board.cards.firstWhere((c) => c.id == n.id);
          final want = switch (n.shape) {
            'diamond' || 'stadium' || 'circle' || 'round' => n.shape,
            _ => null,
          };
          expect(
            cardShape(card),
            diagram.kind == 'er' ? null : want,
            reason: n.label,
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
          lessThanOrEqualTo(_loopsBack[name] ?? 0),
          reason: '$backward',
        );
      });
      if (diagram.groups.isNotEmpty) {
        test(
          'subgraph frames hold their own cards and nothing else',
          () => expect(_groupProblems(diagram, drawn), isEmpty),
        );
      }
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

  for (final MapEntry(key: name, value: source) in journeySamples.entries) {
    group(name, () {
      final diagram = parseMermaid(source);
      final board = mermaidBoard(diagram);
      final drawn = _Drawn(board);
      final cards = {for (final c in board.cards) c.id: c};

      test('no two boxes overlap', () => expect(drawn.overlaps(), isEmpty));
      test(
        'no line runs through another box',
        () => expect(drawn.edgesThroughCards(), isEmpty),
      );
      test('steps run left to right in the order written', () {
        for (var i = 1; i < diagram.nodes.length; i++) {
          expect(
            cards[diagram.nodes[i].id]!.x,
            greaterThan(cards[diagram.nodes[i - 1].id]!.x),
          );
        }
      });
      test('a better score sits higher', () {
        for (final a in diagram.nodes) {
          for (final b in diagram.nodes) {
            final (sa, sb) = (diagram.scores[a.id]!, diagram.scores[b.id]!);
            if (sa > sb) {
              expect(cards[a.id]!.y, lessThan(cards[b.id]!.y));
            }
          }
        }
      });
      test('each step is inside its section, sections side by side', () {
        final frames = {for (final f in board.frames) f.id: f};
        expect(
          board.frames.map((f) => f.title).toList(),
          diagram.nodes.map((n) => diagram.sections[n.id]).toSet().toList(),
        );
        for (final c in board.cards) {
          final f = frames[c.frame]!;
          expect(diagram.sections[c.id], f.title);
          expect(c.x, greaterThanOrEqualTo(f.x));
          expect(c.y, greaterThanOrEqualTo(f.y + 24));
          expect(c.x + c.w, lessThanOrEqualTo(f.x + f.w));
          expect(c.y + c.h, lessThanOrEqualTo(f.y + f.h));
        }
        for (var i = 1; i < board.frames.length; i++) {
          final (a, b) = (board.frames[i - 1], board.frames[i]);
          expect(b.x, greaterThanOrEqualTo(a.x + a.w));
        }
      });
    });
  }

  test('journey title, actors and bad lines', () {
    final d = parseMermaid(journeySamples['journey_day']!);
    expect(mermaidBoard(d).title, 'My working day');
    expect(d.members['j2'], ['Me', 'Cat']);
    expect(parseMermaid('journey\n  Wake up: 9\n  Nap: 0: Me').scores.values, [
      5,
      1,
    ]);
    expect(
      () => parseMermaid('journey\n  section A\n  Wake up'),
      throwsA(isA<MermaidParseError>()),
    );
    expect(
      () => parseMermaid('journey\n  Wake up: soon: Me'),
      throwsA(isA<MermaidParseError>()),
    );
  });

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

  for (final direction in ['TD', 'BT', 'LR', 'RL']) {
    test('subgraphs keep the rules when drawn $direction', () {
      for (final name in ['flow_sync_groups', 'flow_thesis_nested_lr']) {
        final source = flowchartSamples[name]!.replaceFirst(
          RegExp(r'flowchart \w+'),
          'flowchart $direction',
        );
        final diagram = parseMermaid(source);
        final drawn = _Drawn(mermaidBoard(diagram));
        expect(drawn.overlaps(), isEmpty, reason: name);
        expect(drawn.edgesThroughCards(), isEmpty, reason: name);
        expect(drawn.labelsOnCards(), isEmpty, reason: name);
        expect(_groupProblems(diagram, drawn), isEmpty, reason: name);
        expect(drawn.crossings(), 0, reason: name);
      }
    });
  }

  test('a long process runs straight down instead of drifting sideways', () {
    final board = mermaidBoard(parseMermaid(longProcessSample()));
    double centre(String id) {
      final c = board.cards.firstWhere((c) => c.id == id);
      return c.x + c.w / 2;
    }

    // The main path: each phase's first step, phase after phase.
    final steps = [for (var p = 0; p < 6; p++) centre('P${p}a')];
    for (var p = 1; p < steps.length; p++) {
      expect((steps[p] - steps[p - 1]).abs(), lessThan(40), reason: 'phase $p');
    }
    expect((steps.last - steps.first).abs(), lessThan(160));
  });

  test('a 300-node flowchart lays out in under two seconds', () {
    final lines = ['flowchart TD'];
    for (var i = 1; i < 300; i++) {
      lines.add('n${(i - 1) ~/ 3} --> n$i');
      if (i % 7 == 0) lines.add('n${i ~/ 2} --> n$i');
    }
    final watch = Stopwatch()..start();
    final drawn = _Drawn(mermaidBoard(parseMermaid(lines.join('\n'))));
    expect(watch.elapsed, lessThan(timeLimit(const Duration(seconds: 2))));
    expect(drawn.overlaps(), isEmpty);
  });
}
