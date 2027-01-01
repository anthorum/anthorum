/// Where the nodes of a graph go and which colour slot they get: the layouts,
/// the force simulation and the bounds. No widgets, so `atlas.dart` and an
/// isolate can use it; `graph.dart` draws the result.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart'
    show
        Brightness,
        Color,
        ColorScheme,
        EdgeInsets,
        HSVColor,
        Offset,
        Rect,
        Size;
import 'package:anthorum_core/anthorum_core.dart' show layoutTreeIds;
import 'package:anthorum_core/graph.dart';

/// Node arrangement selected by an atlas map.
enum GraphLayout { force, timeline, tree }

/// Keeps the interactive graph bounded before layout work runs. High-degree
/// nodes win, with the current note always retained when present; path order
/// makes ties deterministic across rebuilds.
NoteGraph boundGraphForLayout(
  NoteGraph graph, {
  String? currentPath,
  int maxNodes = 200,
  int maxEdges = 500,
}) {
  if (maxNodes < 1 || maxEdges < 0) {
    throw ArgumentError('graph bounds must be non-negative');
  }
  if (graph.nodes.length <= maxNodes && graph.edges.length <= maxEdges) {
    return graph;
  }
  final degree = <String, int>{};
  for (final edge in graph.edges) {
    degree[edge.from] = (degree[edge.from] ?? 0) + 1;
    degree[edge.to] = (degree[edge.to] ?? 0) + 1;
  }
  final nodes = [...graph.nodes]
    ..sort((a, b) {
      final aCurrent = a.path == currentPath ? 1 : 0;
      final bCurrent = b.path == currentPath ? 1 : 0;
      final priority = bCurrent.compareTo(aCurrent);
      if (priority != 0) return priority;
      final degreeOrder = (degree[b.path] ?? 0).compareTo(degree[a.path] ?? 0);
      return degreeOrder == 0 ? a.path.compareTo(b.path) : degreeOrder;
    });
  final kept = nodes.take(maxNodes).map((node) => node.path).toSet();
  final boundedNodes = [
    for (final node in graph.nodes)
      if (kept.contains(node.path)) node,
  ];
  final boundedEdges =
      [
        for (final edge in graph.edges)
          if (kept.contains(edge.from) && kept.contains(edge.to)) edge,
      ]..sort((a, b) {
        final from = a.from.compareTo(b.from);
        if (from != 0) return from;
        final to = a.to.compareTo(b.to);
        if (to != 0) return to;
        return a.kind.index.compareTo(b.kind.index);
      });
  return NoteGraph(
    nodes: boundedNodes,
    edges: boundedEdges.take(maxEdges).toList(growable: false),
  );
}

/// A stable, evenly-spread hue for community [slot] of [total]. Saturation/
/// value are tuned per theme so tints stay legible on light and dark. Shared
/// by the force-directed graph and the Voronoi treemap so a community keeps
/// its color across visualizations.
/// A negative [slot] (no community) is grey.
Color colorForSlot(int slot, int total, ColorScheme scheme) {
  final hue = (slot * 360.0 / math.max(1, total)) % 360;
  final dark = scheme.brightness == Brightness.dark;
  return HSVColor.fromAHSV(
    1,
    hue,
    slot < 0 ? 0 : (dark ? 0.42 : 0.40),
    dark ? 0.55 : 0.82,
  ).toColor();
}

/// True when the graph is a Timeline projection (contains day nodes), which
/// uses a chronological layout instead of the force-directed one.
bool isTimelineGraph(NoteGraph graph) =>
    graph.nodes.any((n) => n.kind == GraphNodeKind.day);

GraphLayout sniffLayout(NoteGraph graph) =>
    isTimelineGraph(graph) ? GraphLayout.timeline : GraphLayout.force;

/// Positions for layouts that do not need force simulation; null for force.
Map<String, Offset>? instantPositions(
  GraphLayout layout,
  NoteGraph graph,
  Size canvas,
) {
  switch (layout) {
    case GraphLayout.force:
      return null;
    case GraphLayout.timeline:
      return timelinePositions(graph, canvas);
    case GraphLayout.tree:
      const top = '\u0000roots'; // synthetic root: no node has this id
      final children = <String, List<String>>{};
      final hasParent = <String>{};
      for (final e in graph.edges) {
        if (e.kind != GraphEdgeKind.partOf) continue;
        (children[e.to] ??= []).add(e.from);
        hasParent.add(e.from);
      }
      final roots = [
        for (final n in graph.nodes)
          if (!hasParent.contains(n.path)) n.path,
      ];
      // Portrait (phone): an outline, one note per line, so titles fit.
      if (canvas.height > canvas.width) {
        return _treeColumn(graph, children, roots);
      }
      // Nodes only reachable through a part-of cycle get a root of their own.
      var placed = layoutTreeIds(top, {...children, top: roots}).positions;
      for (final n in graph.nodes) {
        if (placed.containsKey(n.path)) continue;
        roots.add(n.path);
        placed = layoutTreeIds(top, {...children, top: roots}).positions;
      }
      return {
        for (final n in graph.nodes)
          if (placed[n.path] case final p?) n.path: Offset(p.x, p.y - 180),
      };
  }
}

const _kTreeIndent = 28.0;

/// Outline of the part-of forest: parents above their children, each note on
/// its own line, indented by depth. Nodes only on a cycle start a root each.
Map<String, Offset> _treeColumn(
  NoteGraph graph,
  Map<String, List<String>> children,
  List<String> roots,
) {
  final out = <String, Offset>{};
  void visit(String id, int depth) {
    if (out.containsKey(id)) return;
    out[id] = Offset(
      32 + depth * _kTreeIndent,
      32 + out.length * _kTimelineLine,
    );
    for (final child in children[id] ?? const <String>[]) {
      visit(child, depth + 1);
    }
  }

  for (final root in roots) {
    visit(root, 0);
  }
  for (final n in graph.nodes) {
    visit(n.path, 0);
  }
  return out;
}

/// Chronological layout: day nodes on the x-axis by date, articles pulled toward
/// the day(s) they connect to and staggered vertically to reduce overlap. O(n),
/// deterministic — no physics needed for a timeline.
Map<String, Offset> timelinePositions(NoteGraph graph, Size size) {
  // Portrait (phone): days top to bottom, each note on its own line beside
  // its newest day, so titles fit.
  if (size.height > size.width) return _timelineColumn(graph);
  return _timelineRow(graph, size);
}

const _kTimelineLine = 36.0;
const _kTimelineDayGap = 48.0;

/// Canvas height [_timelineColumn] needs.
double timelineColumnHeight(NoteGraph graph) {
  final days = graph.nodes.where((n) => n.kind == GraphNodeKind.day).length;
  final notes = graph.nodes.length - days;
  return 80 + notes * _kTimelineLine + days * _kTimelineDayGap;
}

Map<String, Offset> _timelineColumn(NoteGraph graph) {
  // Newest day first, like the Journal.
  final days = graph.nodes.where((n) => n.kind == GraphNodeKind.day).toList()
    ..sort((a, b) => b.title.compareTo(a.title));
  final newestDay = <String, String>{};
  for (final e in graph.edges) {
    if (!e.from.startsWith('day:')) continue;
    final current = newestDay[e.to];
    if (current == null || e.from.compareTo(current) > 0) {
      newestDay[e.to] = e.from;
    }
  }
  final notesByDay = <String, List<String>>{};
  for (final node in graph.nodes) {
    if (node.kind == GraphNodeKind.day) continue;
    final day = newestDay[node.path];
    if (day != null) notesByDay.putIfAbsent(day, () => []).add(node.path);
  }
  const dayX = 48.0;
  const noteX = 110.0;
  final pos = <String, Offset>{};
  var y = 40.0;
  for (final day in days) {
    pos[day.path] = Offset(dayX, y);
    final notes = notesByDay[day.path] ?? const <String>[];
    for (var i = 0; i < notes.length; i++) {
      pos[notes[i]] = Offset(noteX, y + i * _kTimelineLine);
    }
    y += math.max(1, notes.length) * _kTimelineLine + _kTimelineDayGap;
  }
  for (final node in graph.nodes) {
    pos.putIfAbsent(node.path, () => Offset(noteX, y));
  }
  return pos;
}

Map<String, Offset> _timelineRow(NoteGraph graph, Size size) {
  final w = size.width.isFinite && size.width > 0 ? size.width : 1000.0;
  final h = size.height.isFinite && size.height > 0 ? size.height : 1000.0;
  const margin = 90.0;
  final innerW = math.max(1.0, w - 2 * margin);
  final days = graph.nodes.where((n) => n.kind == GraphNodeKind.day).toList()
    ..sort((a, b) => a.title.compareTo(b.title));
  final dayX = <String, double>{};
  for (var i = 0; i < days.length; i++) {
    dayX[days[i].path] = days.length == 1
        ? w / 2
        : margin + innerW * i / (days.length - 1);
  }
  final neighbourDayX = <String, List<double>>{};
  for (final e in graph.edges) {
    if (dayX[e.from] case final x?) {
      neighbourDayX.putIfAbsent(e.to, () => []).add(x);
    }
    if (dayX[e.to] case final x?) {
      neighbourDayX.putIfAbsent(e.from, () => []).add(x);
    }
  }
  final pos = <String, Offset>{
    for (final day in days) day.path: Offset(dayX[day.path]!, h / 2),
  };
  final laneCount = <int, int>{}; // per x-bucket, for vertical stagger
  for (final node in graph.nodes) {
    if (node.kind == GraphNodeKind.day) continue;
    final xs = neighbourDayX[node.path];
    final x = (xs == null || xs.isEmpty)
        ? w / 2
        : xs.reduce((a, b) => a + b) / xs.length;
    final bucket = (x / 44).round();
    final used = laneCount[bucket] ?? 0;
    laneCount[bucket] = used + 1;
    final ring = (used ~/ 2) + 1;
    final y = h / 2 + (used.isEven ? 1 : -1) * ring * 48.0;
    pos[node.path] = Offset(x, y.clamp(24.0, h - 24));
  }
  return pos;
}

/// The community label a graph node belongs to, or null if unassigned: note
/// nodes resolve by path, concept hubs by their tag (the node title).
String? clusterLabelOf(GraphNode node, CommunityMap communities) {
  switch (node.kind) {
    case GraphNodeKind.concept:
      return communities.tagToCluster[node.title];
    case GraphNodeKind.note:
      return communities.noteToCluster[node.path];
    case GraphNodeKind.work:
    case GraphNodeKind.day:
      return null;
  }
}

/// A per-node cluster index (into [CommunityMap.clusterOrder]) aligned to
/// [nodes]; -1 for unassigned nodes. Isolate-safe primitive for the layout.
Int32List clusterIdsForNodes(List<GraphNode> nodes, CommunityMap communities) {
  final slot = {
    for (var i = 0; i < communities.clusterOrder.length; i++)
      communities.clusterOrder[i]: i,
  };
  final out = Int32List(nodes.length);
  for (var i = 0; i < nodes.length; i++) {
    final label = clusterLabelOf(nodes[i], communities);
    out[i] = label == null ? -1 : (slot[label] ?? -1);
  }
  return out;
}

/// A community collapsed to one glyph for the zoomed-out (LOD) view.
@immutable
class ClusterAgg {
  const ClusterAgg({
    required this.label,
    required this.colorSlot,
    required this.core,
    required this.radius,
    required this.count,
  });

  final String label; // community name (its dominant tag)
  final int colorSlot; // index into CommunityMap.clusterOrder → color hue
  final Offset core; // centroid of member positions
  final double radius; // encloses the members → the zone size
  final int count; // member node count
}

/// One [ClusterAgg] per community that has positioned members — a couple of
/// cheap passes over the nodes. Feeds the collapsed LOD render + its tap targets.
List<ClusterAgg> clusterAggregates(
  NoteGraph graph,
  Map<String, Offset> positions,
  CommunityMap communities,
) {
  final slot = {
    for (var i = 0; i < communities.clusterOrder.length; i++)
      communities.clusterOrder[i]: i,
  };
  final members = <String, List<Offset>>{};
  for (final node in graph.nodes) {
    final label = clusterLabelOf(node, communities);
    if (label == null) continue;
    if (positions[node.path] case final p?) {
      members.putIfAbsent(label, () => []).add(p);
    }
  }
  final out = <ClusterAgg>[];
  for (final label in communities.clusterOrder) {
    final pts = members[label];
    if (pts == null || pts.isEmpty) continue;
    var cx = 0.0, cy = 0.0;
    for (final p in pts) {
      cx += p.dx;
      cy += p.dy;
    }
    final core = Offset(cx / pts.length, cy / pts.length);
    var maxD = 0.0;
    for (final p in pts) {
      maxD = math.max(maxD, (p - core).distance);
    }
    out.add(
      ClusterAgg(
        label: label,
        colorSlot: slot[label] ?? 0,
        core: core,
        radius: maxD + 28, // pad so the zone encloses the outermost node dot
        count: pts.length,
      ),
    );
  }
  return out;
}

/// One force layout, the same whether it runs inline or in an isolate.
/// Only the *connected* nodes are force-directed (edge-less ones would be
/// flung to the frame border); isolated nodes go in a grid strip at the
/// bottom, so the view reads as a clustered core plus a shelf of loners.
class GraphLayoutPlan {
  GraphLayoutPlan._(
    this.request,
    this._connected,
    this._isolated,
    this._cols,
    this._mainH,
  );

  /// Isolate-sendable; run it with [runForceLayout].
  final LayoutRequest request;
  final List<String> _connected;
  final List<String> _isolated;
  final int _cols;
  final double _mainH;

  int get connectedCount => _connected.length;

  /// Node positions from [runForceLayout]'s output.
  Map<String, Offset> positions(Float64List flat) {
    final pos = <String, Offset>{
      for (var i = 0; i < _connected.length; i++)
        _connected[i]: Offset(flat[2 * i], flat[2 * i + 1]),
    };
    for (var i = 0; i < _isolated.length; i++) {
      final r = i ~/ _cols;
      final c = i % _cols;
      pos[_isolated[i]] = Offset(48 + c * 96, _mainH + 24 + r * 46);
    }
    return normalizePositions(pos);
  }
}

GraphLayoutPlan planGraphLayout(
  NoteGraph graph,
  Size canvas, {
  CommunityMap? communities,
}) {
  final w = canvas.width;
  final h = canvas.height;
  final degree = <String, int>{};
  for (final e in graph.edges) {
    degree[e.from] = (degree[e.from] ?? 0) + 1;
    degree[e.to] = (degree[e.to] ?? 0) + 1;
  }
  final connected = [
    for (final n in graph.nodes)
      if ((degree[n.path] ?? 0) > 0) n,
  ];
  final isolated = [
    for (final n in graph.nodes)
      if ((degree[n.path] ?? 0) == 0) n.path,
  ]..sort();

  final cols = math.max(1, (w / 96).floor());
  final gridRows = isolated.isEmpty ? 0 : (isolated.length / cols).ceil();
  final gridH = gridRows == 0 ? 0.0 : gridRows * 46.0 + 24;
  final mainH = math.max(240.0, h - gridH);

  final index = {
    for (var i = 0; i < connected.length; i++) connected[i].path: i,
  };
  // Edges + parallel weights over the connected set, built in lockstep.
  final edges = <(int, int)>[];
  final weightList = <double>[];
  for (final e in graph.edges) {
    final a = index[e.from];
    final b = index[e.to];
    if (a == null || b == null) continue;
    edges.add((a, b));
    weightList.add(e.weight.toDouble());
  }
  return GraphLayoutPlan._(
    LayoutRequest(
      connected.length,
      edges,
      w,
      mainH,
      iterationsFor(connected.length),
      clusterId: communities == null
          ? null
          : clusterIdsForNodes(connected, communities),
      edgeWeight: communities == null ? null : Float64List.fromList(weightList),
    ),
    [for (final n in connected) n.path],
    isolated,
    cols,
    mainH,
  );
}

/// Shifts positions so the top-left of the layout sits at a fixed pad — keeps
/// everything positive and lets [boundsCanvas] size the canvas to the content.
Map<String, Offset> normalizePositions(Map<String, Offset> pos) {
  if (pos.isEmpty) return pos;
  var minX = double.infinity, minY = double.infinity;
  for (final o in pos.values) {
    minX = math.min(minX, o.dx);
    minY = math.min(minY, o.dy);
  }
  const pad = 60.0;
  return {
    for (final e in pos.entries)
      e.key: Offset(e.value.dx - minX + pad, e.value.dy - minY + pad),
  };
}

/// How far around a dot's middle its circle and its name reach on the screen.
/// Zoomed out they keep that size, so the picture needs this much room beside
/// its outermost dots.
const kDotReach = EdgeInsets.fromLTRB(56, 30, 56, 46);

/// The zoom at which [box], the middles of a graph's dots, fills [viewport]
/// with every dot and name inside it.
double graphFitScale(Rect box, Size viewport) {
  final w = math.max(1.0, viewport.width - kDotReach.horizontal);
  final h = math.max(1.0, viewport.height - kDotReach.vertical);
  final out = math.min(w / math.max(1, box.width), h / math.max(1, box.height));
  if (out <= 1) return out;
  // Zoomed in, dots and names grow along.
  final grown = kDotReach.inflateRect(box);
  return math
      .min(viewport.width / grown.width, viewport.height / grown.height)
      .clamp(1.0, 2.0);
}

/// The box around [points]; zero when there are none.
Rect pointBounds(Iterable<Offset> points) => points.isEmpty
    ? Rect.zero
    : Rect.fromLTRB(
        points.map((p) => p.dx).reduce(math.min),
        points.map((p) => p.dy).reduce(math.min),
        points.map((p) => p.dx).reduce(math.max),
        points.map((p) => p.dy).reduce(math.max),
      );

/// Pushes apart dots that would lie on each other once [pos] is fitted into
/// [viewport]: dots and names keep their size on the screen, so the smaller
/// the screen the further apart they must be. A graph with more dots than the
/// screen has room for is only loosened.
Map<String, Offset> spreadDots(
  Map<String, Offset> pos,
  NoteGraph graph,
  Size viewport,
) {
  final nodes = [
    for (final n in graph.nodes)
      if (pos.containsKey(n.path)) n,
  ];
  final n = nodes.length;
  if (n < 2) return pos;
  // A narrow screen has room above and below: use it before pushing.
  final shape = pointBounds(pos.values);
  final wide =
      shape.width /
      math.max(1, shape.height) *
      viewport.height /
      viewport.width;
  final stretch = wide.clamp(1.0, 2.0);
  final x = [for (final node in nodes) pos[node.path]!.dx];
  final y = [for (final node in nodes) pos[node.path]!.dy * stretch];
  // Half the room of a dot on the screen: a hub has its name under it.
  final hw = [
    for (final n in nodes) n.kind == GraphNodeKind.note ? 16.0 : 42.0,
  ];
  final hh = [
    for (final n in nodes) n.kind == GraphNodeKind.note ? 16.0 : 36.0,
  ];
  var room = 0.0;
  for (var i = 0; i < n; i++) {
    room += 4 * hw[i] * hh[i];
  }
  final free =
      math.max(1, viewport.width - kDotReach.horizontal) *
      math.max(1, viewport.height - kDotReach.vertical);
  final most = math.min(1.0, math.sqrt(0.6 * free / room));
  for (var round = 0; round < 8; round++) {
    final box = pointBounds([for (var i = 0; i < n; i++) Offset(x[i], y[i])]);
    final unit = most / math.min(1.0, graphFitScale(box, viewport));
    var moved = false;
    for (var step = 0; step < 8; step++) {
      for (var i = 0; i < n; i++) {
        for (var j = i + 1; j < n; j++) {
          // Distance in units of the room both need: below 1 they overlap.
          final w = (hw[i] + hw[j]) * unit, h = (hh[i] + hh[j]) * unit;
          final dx = (x[j] - x[i]) / w, dy = (y[j] - y[i]) / h;
          final d = math.sqrt(dx * dx + dy * dy);
          if (d >= 1) continue;
          moved = true;
          final push = (1 - d) / 2;
          final ux = d < 1e-6 ? 1.0 : dx / d, uy = d < 1e-6 ? 0.0 : dy / d;
          x[i] -= ux * push * w;
          y[i] -= uy * push * h;
          x[j] += ux * push * w;
          y[j] += uy * push * h;
        }
      }
    }
    if (!moved) break;
  }
  return normalizePositions({
    for (var i = 0; i < n; i++) nodes[i].path: Offset(x[i], y[i]),
  });
}

/// A canvas that just encloses normalized [pos] (top-left already padded).
Size boundsCanvas(Map<String, Offset> pos) {
  if (pos.isEmpty) return const Size(1000, 1000);
  var maxX = 0.0, maxY = 0.0;
  for (final o in pos.values) {
    maxX = math.max(maxX, o.dx);
    maxY = math.max(maxY, o.dy);
  }
  return Size(maxX + 60, maxY + 60);
}

/// A square canvas that grows with node count so a force layout has room to
/// spread (no ring radii any more).
Size graphCanvasSize(NoteGraph graph, Size viewport, {GraphLayout? layout}) {
  final n = graph.nodes.length;
  if (n == 0) return viewport;
  if (layout == GraphLayout.tree) {
    // Positions do not depend on the canvas; size it to enclose them.
    final bounds = boundsCanvas(instantPositions(layout!, graph, viewport)!);
    return Size(
      math.max(viewport.width, bounds.width),
      math.max(viewport.height, bounds.height),
    );
  }
  if ((layout ?? sniffLayout(graph)) == GraphLayout.timeline) {
    final days = graph.nodes.where((x) => x.kind == GraphNodeKind.day).length;
    final length = (days * 150 + 200).toDouble();
    if (viewport.height > viewport.width) {
      return Size(
        viewport.width,
        math.max(viewport.height, timelineColumnHeight(graph)),
      );
    }
    return Size(
      math.max(viewport.width, length),
      math.max(viewport.height, 900),
    );
  }
  final dim = math.max(
    math.max(viewport.width, viewport.height),
    math.sqrt(n) * 160,
  );
  return Size.square(dim);
}

/// Fewer iterations for big graphs so `All files` (~1700+) stays affordable.
int iterationsFor(int n) => n > 600 ? 60 : 120;

/// Fruchterman–Reingold layout. Pure + deterministically seeded, so it can run
/// in a background isolate and never jitters between rebuilds. O(n²·iterations);
/// returns a flat `[x0,y0,x1,y1,…]` (isolate-sendable) for `n` nodes in a
/// `width × height` frame. `edges` are index pairs into the node list.
/// ponytail: O(n²) repulsion; fine to ~2k nodes. For 10k, switch to Barnes–Hut.
Float64List forceDirectedFlat(
  int n,
  List<(int, int)> edges,
  double width,
  double height,
  int iterations, {
  Int32List? clusterId,
  Float64List? edgeWeight,
}) {
  final out = Float64List(2 * n);
  if (n == 0) return out;
  if (n == 1) {
    out[0] = width / 2;
    out[1] = height / 2;
    return out;
  }
  final rng = math.Random(42);
  // Ideal spacing; capped so a 3-node graph does not span the whole canvas.
  final k = math.min(140.0, math.sqrt(width * height / n));
  final cx = width / 2;
  final cy = height / 2;
  final px = Float64List(n);
  final py = Float64List(n);

  // Map raw cluster ids (indices into clusterOrder, may be sparse) to dense
  // slots 0..K-1 in first-seen order, and place each slot centroid on a ring so
  // same-cluster nodes seed together instead of on one global index ring.
  final clustered = clusterId != null;
  final slotOf = <int, int>{};
  if (clustered) {
    for (var i = 0; i < n; i++) {
      final c = clusterId[i];
      if (c >= 0) slotOf.putIfAbsent(c, () => slotOf.length);
    }
  }
  final clusterCount = math.max(1, slotOf.length);
  final seedX = Float64List(clusterCount);
  final seedY = Float64List(clusterCount);
  if (clustered) {
    final radius = math.min(width, height) / 3;
    for (var g = 0; g < clusterCount; g++) {
      final a = 2 * math.pi * g / clusterCount;
      seedX[g] = cx + math.cos(a) * radius;
      seedY[g] = cy + math.sin(a) * radius;
    }
  }

  for (var i = 0; i < n; i++) {
    if (clustered && clusterId[i] >= 0) {
      final g = slotOf[clusterId[i]]!;
      px[i] = seedX[g] + (rng.nextDouble() - 0.5) * k;
      py[i] = seedY[g] + (rng.nextDouble() - 0.5) * k;
    } else if (clustered) {
      px[i] = cx + (rng.nextDouble() - 0.5) * width / 3;
      py[i] = cy + (rng.nextDouble() - 0.5) * height / 3;
    } else {
      final a = 2 * math.pi * i / n;
      px[i] = cx + math.cos(a) * width / 3 + rng.nextDouble();
      py[i] = cy + math.sin(a) * height / 3 + rng.nextDouble();
    }
  }
  final dx = Float64List(n);
  final dy = Float64List(n);
  var temp = width / 10;
  for (var iter = 0; iter < iterations; iter++) {
    for (var i = 0; i < n; i++) {
      dx[i] = 0;
      dy[i] = 0;
    }
    for (var i = 0; i < n; i++) {
      for (var j = i + 1; j < n; j++) {
        var ddx = px[i] - px[j];
        var ddy = py[i] - py[j];
        var dist = math.sqrt(ddx * ddx + ddy * ddy);
        if (dist < 0.01) {
          ddx = rng.nextDouble() - 0.5;
          ddy = rng.nextDouble() - 0.5;
          dist = 0.01;
        }
        final rep = k * k / dist; // repulsion
        final fx = ddx / dist * rep;
        final fy = ddy / dist * rep;
        dx[i] += fx;
        dy[i] += fy;
        dx[j] -= fx;
        dy[j] -= fy;
      }
    }
    for (var ei = 0; ei < edges.length; ei++) {
      final (a, b) = edges[ei];
      var ddx = px[a] - px[b];
      var ddy = py[a] - py[b];
      var dist = math.sqrt(ddx * ddx + ddy * ddy);
      if (dist < 0.01) dist = 0.01;
      var att = dist * dist / k; // attraction along edges
      // Stronger ties (higher co-occurrence weight) pull their endpoints tighter,
      // which packs dense communities into visible blobs. weight>=1 ⇒ factor>=1.
      if (edgeWeight != null) att *= 1 + math.log(math.max(1, edgeWeight[ei]));
      final fx = ddx / dist * att;
      final fy = ddy / dist * att;
      dx[a] -= fx;
      dy[a] -= fy;
      dx[b] += fx;
      dy[b] += fy;
    }
    if (clustered) {
      // Per-cluster gravity: recompute each cluster's centroid, pull its members
      // toward it so communities contract into separated agglomerations. A weak
      // global pull keeps the whole layout bounded on the canvas.
      final gx = Float64List(clusterCount);
      final gy = Float64List(clusterCount);
      final gc = Int32List(clusterCount);
      for (var i = 0; i < n; i++) {
        final c = clusterId[i];
        if (c < 0) continue;
        final g = slotOf[c]!;
        gx[g] += px[i];
        gy[g] += py[i];
        gc[g]++;
      }
      for (var g = 0; g < clusterCount; g++) {
        if (gc[g] > 0) {
          gx[g] /= gc[g];
          gy[g] /= gc[g];
        }
      }
      const clusterGravity = 0.09;
      const globalGravity = 0.01;
      for (var i = 0; i < n; i++) {
        final c = clusterId[i];
        if (c >= 0) {
          final g = slotOf[c]!;
          dx[i] += (gx[g] - px[i]) * clusterGravity;
          dy[i] += (gy[g] - py[i]) * clusterGravity;
        }
        dx[i] += (cx - px[i]) * globalGravity;
        dy[i] += (cy - py[i]) * globalGravity;
      }
    } else {
      // Gentle centre gravity so edge-less nodes settle in a loose cloud around
      // the connected core instead of being flung to the frame border.
      const gravity = 0.04;
      for (var i = 0; i < n; i++) {
        dx[i] += (cx - px[i]) * gravity;
        dy[i] += (cy - py[i]) * gravity;
      }
    }
    for (var i = 0; i < n; i++) {
      final d = math.sqrt(dx[i] * dx[i] + dy[i] * dy[i]);
      if (d > 0) {
        final lim = math.min(d, temp);
        // No clamp: centre gravity keeps the layout bounded, and the caller
        // fits the canvas to the actual result (so nothing piles on a border).
        px[i] += dx[i] / d * lim;
        py[i] += dy[i] / d * lim;
      }
    }
    temp *= 0.95; // cool
  }
  for (var i = 0; i < n; i++) {
    out[2 * i] = px[i];
    out[2 * i + 1] = py[i];
  }
  return out;
}

/// Isolate-sendable layout request (primitives only).
@immutable
class LayoutRequest {
  const LayoutRequest(
    this.nodeCount,
    this.edges,
    this.width,
    this.height,
    this.iterations, {
    this.clusterId,
    this.edgeWeight,
  });
  final int nodeCount;
  final List<(int, int)> edges;
  final double width;
  final double height;
  final int iterations;
  final Int32List? clusterId;
  final Float64List? edgeWeight;
}

/// Top-level entry for `compute()` — runs the layout off the UI thread.
Float64List runForceLayout(LayoutRequest r) => forceDirectedFlat(
  r.nodeCount,
  r.edges,
  r.width,
  r.height,
  r.iterations,
  clusterId: r.clusterId,
  edgeWeight: r.edgeWeight,
);
