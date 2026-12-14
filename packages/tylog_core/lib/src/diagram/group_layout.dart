import '../tree_layout.dart';
import 'layers_layout.dart';

typedef _P = (double, double);

/// A group's frame on the board: top-left corner and size.
typedef GroupFrame = ({double x, double y, double w, double h});

/// Positions, bend points per edge index, and one frame per group.
class GroupedLayout {
  const GroupedLayout(this.positions, this.via, this.frames);
  final Map<String, TreePosition> positions;
  final Map<int, List<(double, double)>> via;
  final Map<String, GroupFrame> frames;
}

/// Layered layout with groups (Mermaid `subgraph`): each group is laid out
/// on its own, with the layered engine, and then takes part in its parent's
/// layout as one box, so a frame never covers a card that is not its own
/// and two frames never overlap.
///
/// A line between a card inside a group and one outside leaves the group
/// through a port: a point on the group's border, on the side that faces the
/// other end in the parent's ranks (the top for a line coming from above,
/// the bottom for one going on below). Inside the group the port is a
/// zero-size node, so the line gets its own lane past the other cards.
///
/// [groupParent] lists every group with its parent (null at the top), a
/// parent before its children; [groupOf] gives a node's innermost group
/// (nodes not in it are at the top). [titleWidths] keeps a frame at least as
/// wide as its title.
GroupedLayout layoutLayerGroups(
  List<String> ids,
  List<(String, String)> edges,
  Map<String, (double, double)> sizes, {
  required Map<String, String?> groupParent,
  required Map<String, String> groupOf,
  Map<String, double> titleWidths = const {},
  double gapX = 60,
  double gapY = 80,
  double header = 40,
  double pad = 16,
  bool horizontal = false,
  bool reverse = false,
}) {
  final order = {for (var i = 0; i < ids.length; i++) ids[i]: i};
  // Groups of a node, innermost first.
  List<String> chain(String id) {
    final out = <String>[];
    String? g = groupOf[id];
    while (g != null) {
      out.add(g);
      g = groupParent[g];
    }
    return out;
  }

  final chains = {for (final id in ids) id: chain(id)};
  // Where a group first shows up in the source (its earliest node).
  final firstSeen = <String, int>{};
  for (final id in ids) {
    for (final g in chains[id]!) {
      firstSeen[g] ??= order[id]!;
    }
  }

  String groupItem(String g) => '\u0002$g';

  /// The item that stands for [node] among the children of [group], or null
  /// when [node] is not inside [group].
  String? itemAt(String node, String? group) {
    final c = chains[node];
    if (c == null) return null;
    if (group == null) return c.isEmpty ? node : groupItem(c.last);
    final at = c.indexOf(group);
    if (at < 0) return null;
    return at == 0 ? node : groupItem(c[at - 1]);
  }

  _Block level(String? group, Map<int, bool> entryPorts) {
    // Children in source order; empty groups last.
    final children = <(int, String, String?)>[
      for (final id in ids)
        if (groupOf[id] == group) (order[id]!, id, null),
      for (final MapEntry(key: g, value: parent) in groupParent.entries)
        if (parent == group) (firstSeen[g] ?? ids.length, groupItem(g), g),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final itemIds = [for (final c in children) c.$2];
    final childGroup = {
      for (final c in children)
        if (c.$3 != null) c.$2: c.$3!,
    };

    final levelEdges = <(String, String)>[];
    final levelOf = <int>[]; // level edge -> edge index
    final portOf = <int, String>{}; // edge index -> port id
    final exitPorts = <String>{};
    for (var e = 0; e < edges.length; e++) {
      final (a, b) = edges[e];
      final ia = itemAt(a, group);
      final ib = itemAt(b, group);
      if (ia != null && ib != null) {
        if (ia == ib) continue;
        levelEdges.add((ia, ib));
        levelOf.add(e);
      } else if ((ia ?? ib) != null && entryPorts.containsKey(e)) {
        final inner = (ia ?? ib)!;
        final port = '\u0001$e';
        portOf[e] = port;
        if (entryPorts[e]!) {
          levelEdges.add((port, inner));
        } else {
          levelEdges.add((inner, port));
          exitPorts.add(port);
        }
        levelOf.add(e);
      }
    }
    final allIds = [...itemIds, ...portOf.values];
    final ranks = assignLayers(allIds, levelEdges, last: exitPorts);

    final levelSizes = <String, (double, double)>{
      for (final id in itemIds)
        if (!childGroup.containsKey(id)) id: sizes[id] ?? (160.0, 56.0),
      for (final port in portOf.values) port: (0.0, 0.0),
    };
    final blocks = <String, _Block>{};
    for (final MapEntry(key: item, value: g) in childGroup.entries) {
      final ports = <int, bool>{};
      for (var k = 0; k < levelEdges.length; k++) {
        final (a, b) = levelEdges[k];
        if (a != item && b != item) continue;
        final other = a == item ? b : a;
        ports[levelOf[k]] = ranks[other]! < ranks[item]!;
      }
      final block = level(g, ports);
      blocks[item] = block;
      levelSizes[item] = (block.w, block.h);
    }

    final layout = layoutLayersRouted(
      allIds,
      levelEdges,
      levelSizes,
      gapX: gapX,
      gapY: gapY,
      horizontal: horizontal,
      reverse: reverse,
      last: exitPorts,
    );
    final pos = layout.positions;

    // Frame of this group around its children (not its ports).
    var x0 = double.infinity, y0 = double.infinity;
    var x1 = -double.infinity, y1 = -double.infinity;
    for (final id in itemIds) {
      final p = pos[id]!;
      final (w, h) = levelSizes[id]!;
      if (p.x < x0) x0 = p.x;
      if (p.y < y0) y0 = p.y;
      if (p.x + w > x1) x1 = p.x + w;
      if (p.y + h > y1) y1 = p.y + h;
    }
    double ox = 0, oy = 0, w = 0, h = 0;
    if (group != null) {
      final minW = titleWidths[group] ?? 120;
      if (itemIds.isEmpty) {
        w = minW;
        h = header + 2 * pad;
      } else {
        ox = x0 - pad;
        oy = y0 - header;
        w = x1 - x0 + 2 * pad;
        h = y1 - y0 + header + pad;
        if (w < minW) {
          ox -= (minW - w) / 2;
          w = minW;
        }
      }
    }
    _P at(_P p) => (p.$1 - ox, p.$2 - oy);
    bool inside(_P p, String item) {
      final q = pos[item]!;
      final (w, h) = levelSizes[item]!;
      return p.$1 >= q.x - 1 &&
          p.$1 <= q.x + w + 1 &&
          p.$2 >= q.y - 1 &&
          p.$2 <= q.y + h + 1;
    }

    final out = _Block(w, h);
    for (final id in itemIds) {
      final p = pos[id]!;
      final block = blocks[id];
      if (block == null) {
        out.cards[id] = TreePosition(p.x - ox, p.y - oy);
        continue;
      }
      final (dx, dy) = at((p.x, p.y));
      _P shift(_P q) => (q.$1 + dx, q.$2 + dy);
      out.frames[childGroup[id]!] = (x: dx, y: dy, w: block.w, h: block.h);
      for (final MapEntry(:key, :value) in block.frames.entries) {
        out.frames[key] = (
          x: value.x + dx,
          y: value.y + dy,
          w: value.w,
          h: value.h,
        );
      }
      for (final MapEntry(:key, :value) in block.cards.entries) {
        out.cards[key] = TreePosition(value.x + dx, value.y + dy);
      }
      for (final MapEntry(:key, :value) in block.via.entries) {
        out.via[key] = [for (final q in value) shift(q)];
      }
      for (final MapEntry(:key, :value) in block.exits.entries) {
        block.exits[key] = [for (final q in value) shift(q)];
      }
    }

    for (var k = 0; k < levelEdges.length; k++) {
      final e = levelOf[k];
      final (a, b) = levelEdges[k];
      final mid = [
        for (final q in layout.via[k] ?? const <_P>[])
          if (!(blocks.containsKey(a) && inside(q, a)) &&
              !(blocks.containsKey(b) && inside(q, b)))
            at(q),
      ];
      final port = portOf[e];
      if (port == null) {
        final points = [
          ...?blocks[a]?.exits[e],
          ...mid,
          ...?blocks[b]?.exits[e]?.reversed,
        ];
        if (points.isNotEmpty) out.via[e] = points;
        continue;
      }
      // From the card inside outward to the port on this group's border.
      final entry = a == port;
      final inner = entry ? b : a;
      final p = at((pos[port]!.x, pos[port]!.y));
      // The port sits on the border nearest to it along the depth axis.
      final _P border;
      if (horizontal) {
        border = (p.$1 < w / 2 ? 0 : w, p.$2.clamp(0, h).toDouble());
      } else {
        border = (p.$1.clamp(0, w).toDouble(), p.$2 < h / 2 ? 0 : h);
      }
      out.exits[e] = [
        ...?blocks[inner]?.exits[e],
        ...(entry ? mid.reversed : mid),
        border,
      ];
    }
    return out;
  }

  final root = level(null, const {});
  return GroupedLayout(
    {
      for (final MapEntry(:key, :value) in root.cards.entries)
        key: TreePosition(value.x.roundToDouble(), value.y.roundToDouble()),
    },
    {
      for (final MapEntry(:key, :value) in root.via.entries)
        key: [
          for (final (x, y) in value) (x.roundToDouble(), y.roundToDouble()),
        ],
    },
    {
      for (final MapEntry(:key, :value) in root.frames.entries)
        key: (
          x: value.x.roundToDouble(),
          y: value.y.roundToDouble(),
          w: value.w.roundToDouble(),
          h: value.h.roundToDouble(),
        ),
    },
  );
}

class _Block {
  _Block(this.w, this.h);
  final double w, h;
  final cards = <String, TreePosition>{};
  final frames = <String, GroupFrame>{};
  final via = <int, List<_P>>{};

  /// Per edge that leaves the group: points from the card inside to the
  /// port on the border.
  final exits = <int, List<_P>>{};
}
