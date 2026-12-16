import '../tree_layout.dart';

/// Layered (Sugiyama) layout for flowcharts, mind maps and ER boards.
///
/// Source order matters: the first node of the text starts the drawing, and
/// children keep the order they were written in. Steps: break cycles with a
/// depth-first walk in source order, rank by longest path, add a dummy point
/// per skipped rank so long edges get their own lane, reduce crossings with
/// barycenter sweeps, then place each node near its neighbours (weighted
/// least squares under the spacing rules). Nodes with no edges go in a grid
/// under the drawing (W64.38f: 5000 unlinked rows make a grid, not a line).

/// Ranks of [ids] (top = 0). A back edge of a cycle is turned around, so
/// `a -> b -> a` gives a = 0, b = 1.
///
/// Nodes in [last] (sinks, such as the exits of a group) all go on the
/// bottom rank.
Map<String, int> assignLayers(
  List<String> ids,
  List<(String, String)> edges, {
  Set<String> last = const {},
}) {
  final graph = _Graph(ids, edges, last: last);
  return {for (final id in graph.nodes) id: graph.rank[id]!};
}

/// Nodes of each rank in drawing order (crossings reduced).
List<List<String>> orderLayers(
  Map<String, int> layers,
  List<(String, String)> edges,
) {
  if (layers.isEmpty) return [];
  final ids = layers.keys.toList();
  final graph = _Graph(ids, edges, ranks: layers);
  final layered = _Layered(graph, const {}, 0, 0, false, includeLoose: true);
  final maxLayer = layers.values.reduce((a, b) => a > b ? a : b);
  return [
    for (var r = 0; r <= maxLayer; r++)
      r < layered.order.length
          ? [
              for (final v in layered.order[r])
                if (!v.dummy) v.id,
            ]
          : <String>[],
  ];
}

/// Top-left corner of each node.
Map<String, TreePosition> layoutLayers(
  List<String> ids,
  List<(String, String)> edges,
  Map<String, (double, double)> sizes, {
  double gapX = 60,
  double gapY = 80,
  bool horizontal = false,
  bool reverse = false,
  int maxPerLayer = 12,
}) => layoutLayersRouted(
  ids,
  edges,
  sizes,
  gapX: gapX,
  gapY: gapY,
  horizontal: horizontal,
  reverse: reverse,
  maxPerLayer: maxPerLayer,
).positions;

/// Positions plus, per edge index, the bend points of the edge: where it
/// leaves its first card's rank band, crosses each skipped rank, and enters
/// its last card's rank band.
class LayeredLayout {
  const LayeredLayout(this.positions, this.via);
  final Map<String, TreePosition> positions;
  final Map<int, List<(double, double)>> via;
}

LayeredLayout layoutLayersRouted(
  List<String> ids,
  List<(String, String)> edges,
  Map<String, (double, double)> sizes, {
  double gapX = 60,
  double gapY = 80,
  bool horizontal = false,
  bool reverse = false,
  int maxPerLayer = 12,
  Set<String> last = const {},
}) {
  final graph = _Graph(ids, edges, last: last);
  final layered = _Layered(graph, sizes, gapX, gapY, horizontal);
  layered.place();

  final positions = <String, TreePosition>{};
  final via = <int, List<(double, double)>>{};
  // Board coordinates: depth runs down (or right when horizontal).
  (double, double) board(double cross, double depth) =>
      horizontal ? (depth, cross) : (cross, depth);

  var maxDepth = 0.0;
  var maxCross = 0.0;
  for (final layer in layered.order) {
    for (final v in layer) {
      if (v.dummy) continue;
      final (w, h) = layered.sizeOf(v.id);
      final crossSize = horizontal ? h : w;
      final depthSize = horizontal ? w : h;
      final depth =
          layered.depthStart[v.rank] +
          (layered.depthSize[v.rank] - depthSize) / 2;
      final cross = v.x - crossSize / 2;
      if (depth + depthSize > maxDepth) maxDepth = depth + depthSize;
      if (cross + crossSize > maxCross) maxCross = cross + crossSize;
      final (x, y) = board(cross, depth);
      positions[v.id] = TreePosition(x, y);
    }
  }
  final pairs = {...graph.edges.values};
  for (final MapEntry(key: index, value: chain) in layered.chains.entries) {
    // Leave and enter each rank band straight, cross the gaps diagonally,
    // so a line never cuts through a neighbour of its own ends.
    // A loop-back edge runs beside the forward one instead of on top of it.
    // A pair of opposite edges (a two-arrow loop) splits to both sides.
    final (ea, eb) = graph.edges[index]!;
    final twin = pairs.contains((eb, ea));
    final shift = graph.back.contains(index)
        ? gapX / 4
        : (twin ? -gapX / 4 : 0.0);
    final points = <(double, double)>[];
    for (var k = 0; k < chain.length; k++) {
      final v = chain[k];
      final start = layered.depthStart[v.rank];
      final end = start + layered.depthSize[v.rank];
      // A port on the card's own border adds nothing to the line.
      final own = v.dummy ? 0.0 : layered.depthOf(v.id);
      final top = start + (layered.depthSize[v.rank] - own) / 2;
      if (k > 0 && (v.dummy || shift != 0 || top - start > 0.5)) {
        points.add(board(v.x + shift, start));
      }
      if (k < chain.length - 1 &&
          (v.dummy || shift != 0 || end - (top + own) > 0.5)) {
        points.add(board(v.x + shift, end));
      }
    }
    if (points.isEmpty) continue;
    via[index] = graph.back.contains(index) ? points.reversed.toList() : points;
  }

  // Unlinked nodes: a grid of maxPerLayer columns under the drawing.
  final loose = graph.loose;
  if (loose.isNotEmpty) {
    var depth = positions.isEmpty ? 32.0 : maxDepth + gapY;
    for (var i = 0; i < loose.length; i += maxPerLayer) {
      final row = loose.sublist(
        i,
        i + maxPerLayer > loose.length ? loose.length : i + maxPerLayer,
      );
      var rowDepth = 0.0;
      var cross = 32.0;
      for (final id in row) {
        final (w, h) = sizes[id] ?? (160.0, 56.0);
        final (x, y) = board(cross, depth);
        positions[id] = TreePosition(x, y);
        cross += (horizontal ? h : w) + gapX;
        final d = horizontal ? w : h;
        if (d > rowDepth) rowDepth = d;
      }
      if (cross - gapX > maxCross) maxCross = cross - gapX;
      depth += rowDepth + gapY;
    }
    if (depth - gapY > maxDepth) maxDepth = depth - gapY;
  }

  if (reverse && positions.isNotEmpty) {
    // BT / RL: mirror along the depth axis.
    final total = maxDepth + 32;
    TreePosition flip(String id, TreePosition p) {
      final (w, h) = sizes[id] ?? (160.0, 56.0);
      return horizontal
          ? TreePosition(total - p.x - w, p.y)
          : TreePosition(p.x, total - p.y - h);
    }

    for (final id in positions.keys.toList()) {
      positions[id] = flip(id, positions[id]!);
    }
    for (final index in via.keys.toList()) {
      via[index] = [
        for (final (x, y) in via[index]!)
          horizontal ? (total - x, y) : (x, total - y),
      ];
    }
  }
  // Whole pixels keep the saved board tidy.
  return LayeredLayout(
    {
      for (final MapEntry(:key, :value) in positions.entries)
        key: TreePosition(value.x.roundToDouble(), value.y.roundToDouble()),
    },
    {
      for (final MapEntry(:key, :value) in via.entries)
        key: [
          for (final (x, y) in value) (x.roundToDouble(), y.roundToDouble()),
        ],
    },
  );
}

class _Graph {
  _Graph(
    List<String> ids,
    List<(String, String)> edgeList, {
    Map<String, int>? ranks,
    Set<String> last = const {},
  }) {
    final seen = <String>{};
    for (final id in ids) {
      if (seen.add(id)) nodes.add(id);
    }
    for (var i = 0; i < nodes.length; i++) {
      index[nodes[i]] = i;
    }
    for (var i = 0; i < edgeList.length; i++) {
      final (from, to) = edgeList[i];
      if (from == to || !index.containsKey(from) || !index.containsKey(to)) {
        continue;
      }
      edges[i] = (from, to);
    }
    final linked = <String>{
      for (final (a, b) in edges.values) ...[a, b],
    };
    loose = [
      for (final id in nodes)
        if (!linked.contains(id)) id,
    ];

    if (ranks != null) {
      for (final id in nodes) {
        rank[id] = ranks[id] ?? 0;
      }
      for (final MapEntry(key: i, value: (a, b)) in edges.entries) {
        if (rank[a]! > rank[b]!) back.add(i);
        if (rank[a]! == rank[b]!) flat.add(i);
      }
      return;
    }

    // Depth-first walk in source order, starting from nodes nothing points to.
    final out = {for (final id in nodes) id: <int>[]};
    final indegree = {for (final id in nodes) id: 0};
    for (final MapEntry(key: i, value: (a, b)) in edges.entries) {
      out[a]!.add(i);
      indegree[b] = indegree[b]! + 1;
    }
    final state = <String, int>{};
    final post = <String>[];
    void walk(String root) {
      if (state.containsKey(root)) return;
      final stack = <(String, int)>[(root, 0)];
      state[root] = 1;
      while (stack.isNotEmpty) {
        final (node, at) = stack.last;
        final targets = out[node]!;
        if (at == targets.length) {
          stack.removeLast();
          state[node] = 2;
          post.add(node);
          continue;
        }
        stack[stack.length - 1] = (node, at + 1);
        final edge = targets[at];
        final target = edges[edge]!.$2;
        if (state[target] == 1) {
          back.add(edge);
        } else if (!state.containsKey(target)) {
          state[target] = 1;
          stack.add((target, 0));
        }
      }
    }

    for (final id in nodes) {
      if (indegree[id] == 0) walk(id);
    }
    for (final id in nodes) {
      walk(id);
    }
    for (final id in nodes) {
      rank[id] = 0;
    }
    final down = {for (final id in nodes) id: <String>[]};
    for (final MapEntry(key: i, value: (a, b)) in edges.entries) {
      final (u, v) = back.contains(i) ? (b, a) : (a, b);
      down[u]!.add(v);
    }
    for (final node in post.reversed) {
      for (final target in down[node]!) {
        if (rank[node]! + 1 > rank[target]!) rank[target] = rank[node]! + 1;
      }
    }
    final sinks = [
      for (final id in nodes)
        if (last.contains(id) && down[id]!.isEmpty) id,
    ];
    if (sinks.isNotEmpty) {
      final bottom = rank.values.reduce((a, b) => a > b ? a : b);
      for (final id in sinks) {
        rank[id] = bottom;
      }
    }
  }

  final nodes = <String>[];
  final index = <String, int>{};
  final edges = <int, (String, String)>{};
  final back = <int>{};
  final flat = <int>{};
  final rank = <String, int>{};
  late final List<String> loose;
}

class _Vertex {
  _Vertex(this.id, this.rank, this.seq, {this.dummy = false});
  final String id;
  final int rank;
  final int seq;
  final bool dummy;
  final up = <_Vertex>[];
  final down = <_Vertex>[];
  int pos = 0;
  double x = 0;
}

class _Layered {
  _Layered(
    this.graph,
    this.sizes,
    this.gapX,
    this.gapY,
    this.horizontal, {
    bool includeLoose = false,
  }) {
    final loose = graph.loose.toSet();
    final vertices = <String, _Vertex>{};
    var maxRank = -1;
    for (final id in graph.nodes) {
      if (!includeLoose && loose.contains(id)) continue;
      final v = _Vertex(id, graph.rank[id]!, graph.index[id]!);
      vertices[id] = v;
      if (v.rank > maxRank) maxRank = v.rank;
    }
    order = List.generate(maxRank + 1, (_) => <_Vertex>[]);
    for (final v in vertices.values) {
      order[v.rank].add(v);
    }
    for (final MapEntry(key: i, value: (a, b)) in graph.edges.entries) {
      if (graph.flat.contains(i)) continue;
      final (top, bottom) = graph.back.contains(i) ? (b, a) : (a, b);
      var upper = vertices[top]!;
      final lower = vertices[bottom]!;
      final chain = <_Vertex>[];
      for (var r = upper.rank + 1; r < lower.rank; r++) {
        final d = _Vertex('\u0000$i.$r', r, lower.seq, dummy: true);
        order[r].add(d);
        chain.add(d);
        upper.down.add(d);
        d.up.add(upper);
        upper = d;
      }
      upper.down.add(lower);
      lower.up.add(upper);
      chains[i] = [vertices[top]!, ...chain, lower];
    }
    // The main path stays straight: each node's parent is its first line in
    // (forward lines before loops back), and a node whose parent-children
    // include one clearly longer path than the rest keeps that child right
    // under it, so a long process doesn't drift sideways at every merge.
    final parent = <_Vertex, _Vertex>{};
    final firstIn = <_Vertex, (bool, int)>{};
    for (final MapEntry(key: i, value: chain) in chains.entries) {
      for (var k = 1; k < chain.length - 1; k++) {
        parent[chain[k]] = chain[k - 1];
      }
      final lower = chain.last;
      final key = (graph.back.contains(i), i);
      final had = firstIn[lower];
      if (had == null || (key.$1 != had.$1 ? !key.$1 : key.$2 < had.$2)) {
        firstIn[lower] = key;
        parent[lower] = chain[chain.length - 2];
      }
    }
    final height = <_Vertex, int>{};
    final kids = <_Vertex, List<_Vertex>>{};
    for (final MapEntry(key: v, value: u) in parent.entries) {
      (kids[u] ??= []).add(v);
    }
    for (final layer in order.reversed) {
      for (final u in layer) {
        final list = kids[u] ?? const <_Vertex>[];
        final hs = [for (final v in list) (height[v] ?? 0) + 1]
          ..sort((a, b) => b.compareTo(a));
        height[u] = hs.isEmpty ? 0 : hs.first;
        if (hs.isEmpty || (hs.length > 1 && hs[0] < hs[1] + 2)) continue;
        trunk[u] = list.firstWhere((v) => (height[v] ?? 0) + 1 == hs.first);
      }
    }
    _initialOrder();
    _reduceCrossings();
  }

  final _Graph graph;
  final Map<String, (double, double)> sizes;
  final double gapX;
  final double gapY;
  final bool horizontal;
  late final List<List<_Vertex>> order;
  final chains = <int, List<_Vertex>>{};
  final trunk = <_Vertex, _Vertex>{};
  final depthStart = <double>[];
  final depthSize = <double>[];

  (double, double) sizeOf(String id) => sizes[id] ?? (160.0, 56.0);

  double depthOf(String id) => horizontal ? sizeOf(id).$1 : sizeOf(id).$2;

  void _number(List<_Vertex> layer) {
    for (var i = 0; i < layer.length; i++) {
      layer[i].pos = i;
    }
  }

  /// Children after their first parent, in the order they were written.
  void _initialOrder() {
    for (var r = 0; r < order.length; r++) {
      final layer = order[r];
      int key(_Vertex v) => v.up.isEmpty
          ? -1
          : v.up.map((u) => u.pos).reduce((a, b) => a < b ? a : b);
      final keys = {for (final v in layer) v: key(v)};
      layer.sort((a, b) {
        final c = keys[a]!.compareTo(keys[b]!);
        return c != 0 ? c : a.seq.compareTo(b.seq);
      });
      _number(layer);
    }
  }

  int crossings() {
    var total = 0;
    for (var r = 0; r + 1 < order.length; r++) {
      final pairs =
          <(int, int)>[
            for (final v in order[r])
              for (final w in v.down) (v.pos, w.pos),
          ]..sort(
            (a, b) =>
                a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2),
          );
      // Inversions of the lower ends (Fenwick tree).
      final size = order[r + 1].length + 1;
      final tree = List.filled(size + 1, 0);
      var seen = 0;
      for (final (_, lower) in pairs) {
        var greater = seen;
        for (var i = lower + 1; i > 0; i -= i & -i) {
          greater -= tree[i];
        }
        total += greater;
        for (var i = lower + 1; i <= size; i += i & -i) {
          tree[i]++;
        }
        seen++;
      }
    }
    return total;
  }

  void _sweep(bool downward) {
    final ranks = downward
        ? [for (var r = 1; r < order.length; r++) r]
        : [for (var r = order.length - 2; r >= 0; r--) r];
    for (final r in ranks) {
      final layer = order[r];
      final bary = <_Vertex, double>{};
      for (final v in layer) {
        final near = downward ? v.up : v.down;
        bary[v] = near.isEmpty
            ? v.pos.toDouble()
            : near.map((u) => u.pos).reduce((a, b) => a + b) / near.length;
      }
      layer.sort((a, b) {
        final c = bary[a]!.compareTo(bary[b]!);
        return c != 0 ? c : a.pos.compareTo(b.pos);
      });
      _number(layer);
    }
  }

  /// Swaps neighbours while that removes crossings.
  void _transpose() {
    for (var pass = 0; pass < 4; pass++) {
      var improved = false;
      for (var r = 0; r < order.length; r++) {
        final layer = order[r];
        for (var i = 0; i + 1 < layer.length; i++) {
          final a = layer[i];
          final b = layer[i + 1];
          if (_pairCrossings(a, b) > _pairCrossings(b, a)) {
            layer[i] = b;
            layer[i + 1] = a;
            _number(layer);
            improved = true;
          }
        }
      }
      if (!improved) return;
    }
  }

  /// Crossings between the edges of [left] and [right] when left is first.
  int _pairCrossings(_Vertex left, _Vertex right) {
    var n = 0;
    for (final near in [(left.up, right.up), (left.down, right.down)]) {
      for (final a in near.$1) {
        for (final b in near.$2) {
          if (a.pos > b.pos) n++;
        }
      }
    }
    return n;
  }

  void _reduceCrossings() {
    var best = crossings();
    var snapshot = [for (final layer in order) List.of(layer)];
    final small = order.fold<int>(0, (n, l) => n + l.length) <= 400;
    for (var i = 0; i < 12 && best > 0; i++) {
      _sweep(i.isEven);
      if (small) _transpose();
      final now = crossings();
      if (now < best) {
        best = now;
        snapshot = [for (final layer in order) List.of(layer)];
      }
    }
    for (var r = 0; r < order.length; r++) {
      order[r]
        ..clear()
        ..addAll(snapshot[r]);
      _number(order[r]);
    }
  }

  double _crossSize(_Vertex v) {
    if (v.dummy) return 0;
    final (w, h) = sizeOf(v.id);
    return horizontal ? h : w;
  }

  double _gap(_Vertex a, _Vertex b) {
    final d = (a.dummy ? 1 : 0) + (b.dummy ? 1 : 0);
    final gap = d == 0 ? gapX : (d == 1 ? gapX / 2 : gapX / 3);
    return (_crossSize(a) + _crossSize(b)) / 2 + gap;
  }

  /// Weighted least squares placement of one rank around [desired] centers,
  /// keeping order and spacing (pool adjacent violators).
  void _fit(List<_Vertex> layer, List<double> desired, List<double> weight) {
    if (layer.isEmpty) return;
    final offset = <double>[0];
    for (var i = 1; i < layer.length; i++) {
      offset.add(offset[i - 1] + _gap(layer[i - 1], layer[i]));
    }
    // Blocks of (value, weight, count).
    final values = <double>[];
    final weights = <double>[];
    final counts = <int>[];
    for (var i = 0; i < layer.length; i++) {
      values.add(desired[i] - offset[i]);
      weights.add(weight[i]);
      counts.add(1);
      while (values.length > 1 && values[values.length - 2] > values.last) {
        final w = weights[weights.length - 2] + weights.last;
        final v =
            (values[values.length - 2] * weights[weights.length - 2] +
                values.last * weights.last) /
            w;
        final c = counts[counts.length - 2] + counts.last;
        values
          ..removeLast()
          ..last = v;
        weights
          ..removeLast()
          ..last = w;
        counts
          ..removeLast()
          ..last = c;
      }
    }
    var i = 0;
    for (var b = 0; b < values.length; b++) {
      for (var k = 0; k < counts[b]; k++, i++) {
        layer[i].x = values[b] + offset[i];
      }
    }
  }

  double _pull(_Vertex v, _Vertex u) {
    if (trunk[u] == v || trunk[v] == u) return 64;
    return v.dummy && u.dummy ? 8 : (v.dummy || u.dummy ? 2 : 1);
  }

  void _align(bool downward) {
    final ranks = downward
        ? [for (var r = 1; r < order.length; r++) r]
        : [for (var r = order.length - 2; r >= 0; r--) r];
    for (final r in ranks) {
      final layer = order[r];
      final desired = <double>[];
      final weight = <double>[];
      for (final v in layer) {
        final near = downward ? v.up : v.down;
        if (near.isEmpty) {
          desired.add(v.x);
          weight.add(0.01);
          continue;
        }
        var sum = 0.0;
        var total = 0.0;
        for (final u in near) {
          final w = _pull(v, u);
          sum += u.x * w;
          total += w;
        }
        desired.add(sum / total);
        weight.add(total);
      }
      _fit(layer, desired, weight);
    }
  }

  void place() {
    // Packed start, each rank centered on the widest.
    for (final layer in order) {
      var x = 0.0;
      for (var i = 0; i < layer.length; i++) {
        if (i > 0) x += _gap(layer[i - 1], layer[i]);
        layer[i].x = x;
      }
    }
    final widest = order.fold<double>(
      0,
      (m, l) => l.isEmpty || l.last.x < m ? m : l.last.x,
    );
    for (final layer in order) {
      if (layer.isEmpty) continue;
      final shift = (widest - layer.last.x) / 2;
      for (final v in layer) {
        v.x += shift;
      }
    }
    for (var i = 0; i < 8; i++) {
      _align(true);
      _align(false);
    }

    var minCross = double.infinity;
    for (final layer in order) {
      for (final v in layer) {
        final edge = v.x - _crossSize(v) / 2;
        if (edge < minCross) minCross = edge;
      }
    }
    for (final layer in order) {
      for (final v in layer) {
        v.x += 32 - minCross;
      }
    }
    var depth = 32.0;
    for (final layer in order) {
      var size = 0.0;
      for (final v in layer) {
        if (v.dummy) continue;
        final (w, h) = sizeOf(v.id);
        final d = horizontal ? w : h;
        if (d > size) size = d;
      }
      depthStart.add(depth);
      depthSize.add(size);
      depth += size + gapY;
    }
  }
}
