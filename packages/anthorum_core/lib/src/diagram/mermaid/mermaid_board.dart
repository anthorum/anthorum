import '../../board.dart';
import '../../tree_layout.dart';
import '../group_layout.dart';
import '../layers_layout.dart';
import '../edge_style.dart';
import '../uml.dart';
import 'flowchart.dart';

Board mermaidBoard(
  MermaidDiagram diagram, {
  String id = 'mermaid',
  String title = 'Mermaid',
}) {
  if (diagram.kind == 'journey') {
    return journeyBoard(diagram, id: id, title: title);
  }
  if (diagram.kind == 'class' || diagram.kind == 'state') {
    return _umlBoard(diagram, id: id, title: title);
  }
  final isEr = diagram.kind == 'er';
  final sizes = <String, (double, double)>{};
  for (final node in diagram.nodes) {
    final rows = diagram.members[node.id] ?? const <String>[];
    final longest = rows.fold<int>(
      0,
      (n, row) => row.length > n ? row.length : n,
    );
    final width = isEr ? 8 * longest + 24 : 9 * node.label.length + 24;
    final height = isEr ? 28 + 20 * rows.length : 56;
    final minWidth = isEr ? 160 : 120;
    final minHeight = isEr ? 48 : 56;
    var w = (width > minWidth ? width : minWidth).toDouble();
    var h = (height > minHeight ? height : minHeight).toDouble();
    // A diamond needs room for its label in the middle half.
    if (!isEr && node.shape == 'diamond') {
      w = (w * 1.6).roundToDouble();
      h = 80;
    } else if (!isEr && node.shape == 'circle') {
      w = w < 96 ? 96 : w;
      h = w > 120 ? 72 : w * 0.75;
    }
    sizes[node.id] = (w, h);
  }
  final ids = diagram.nodes.map((node) => node.id).toList();
  final pairs = diagram.edges.map((edge) => (edge.from, edge.to)).toList();
  final horizontal = diagram.direction == 'LR' || diagram.direction == 'RL';
  final reverse = diagram.direction == 'BT' || diagram.direction == 'RL';
  final groupOf = {
    for (final group in diagram.groups)
      for (final node in group.nodes) node: group.id,
  };
  final LayeredLayout layout;
  var frames = const <String, GroupFrame>{};
  if (diagram.groups.isEmpty) {
    layout = layoutLayersRouted(
      ids,
      pairs,
      sizes,
      horizontal: horizontal,
      reverse: reverse,
    );
  } else {
    final grouped = layoutLayerGroups(
      ids,
      pairs,
      sizes,
      groupParent: {for (final g in diagram.groups) g.id: g.parent},
      groupOf: groupOf,
      titleWidths: {
        for (final g in diagram.groups) g.id: 8.0 * g.title.length + 32,
      },
      horizontal: horizontal,
      reverse: reverse,
    );
    layout = LayeredLayout(grouped.positions, grouped.via);
    frames = grouped.frames;
  }
  final positions = layout.positions;
  final directed = {for (final e in diagram.edges) (e.from, e.to)};
  return Board(
    id: id,
    title: title,
    layout: 'free',
    // Parents before the groups nested in them, so they draw underneath.
    frames: [
      for (final g in diagram.groups)
        if (frames[g.id] case final f?)
          BoardFrame(id: g.id, title: g.title, x: f.x, y: f.y, w: f.w, h: f.h),
    ],
    cards: [
      for (final node in diagram.nodes)
        BoardCard(
          id: node.id,
          type: isEr ? 'record' : 'note',
          text: node.label,
          x: positions[node.id]!.x,
          y: positions[node.id]!.y,
          w: sizes[node.id]!.$1,
          h: sizes[node.id]!.$2,
          frame: groupOf[node.id],
          extra: isEr
              ? {'rows': diagram.members[node.id] ?? <String>[], 'sections': []}
              : {
                  if (const {
                    'diamond',
                    'stadium',
                    'circle',
                    'round',
                  }.contains(node.shape))
                    'shape': node.shape,
                },
        ),
    ],
    edges: [
      for (var i = 0; i < diagram.edges.length; i++)
        BoardEdge(
          id: 'e$i',
          from: diagram.edges[i].from,
          to: diagram.edges[i].to,
          label: diagram.edges[i].label,
          extra: {
            'head': diagram.edges[i].head,
            'tail': diagram.edges[i].tail,
            'style': diagram.edges[i].style,
            // The two arrows of a loop: labels toward each one's start.
            if (directed.contains((diagram.edges[i].to, diagram.edges[i].from)))
              'labelAt': 0.3,
            if (layout.via[i] case final via?)
              ...edgeVia(
                via,
                positions[diagram.edges[i].from]!,
                positions[diagram.edges[i].to]!,
              ),
          },
        ),
    ],
  );
}

/// Card colour per journey score, 1 (bad, red) to 5 (good, green).
const journeyScoreColors = {
  1: '#c62828',
  2: '#ef6c00',
  3: '#f9a825',
  4: '#7cb342',
  5: '#2e7d32',
};

/// A user journey as a board: one frame per section, side by side; inside,
/// one column per step, left to right, each step's card as high as its score
/// (5 at the top, 1 at the bottom), and a line through the steps in order,
/// so the board reads as the mood of the journey.
Board journeyBoard(
  MermaidDiagram diagram, {
  String id = 'mermaid',
  String title = 'Mermaid',
}) {
  const header = 40.0;
  const pad = 16.0;
  const gap = 24.0;
  const step = 72.0; // height per score point
  const cardH = 64.0;
  var colW = 120.0;
  for (final node in diagram.nodes) {
    final actors = (diagram.members[node.id] ?? const <String>[]).join(', ');
    final longest = [
      node.label.length,
      actors.length + 6,
    ].reduce((a, b) => a > b ? a : b);
    final w = (8.0 * longest + 24).clamp(120.0, 240.0);
    if (w > colW) colW = w;
  }
  final frameH = header + 4 * step + cardH + pad;
  final cards = <BoardCard>[];
  final frames = <BoardFrame>[];
  var x = 0.0;
  var i = 0;
  while (i < diagram.nodes.length) {
    final name = diagram.sections[diagram.nodes[i].id] ?? '';
    final start = x;
    x += pad;
    final frameId = 'section${frames.length}';
    while (i < diagram.nodes.length &&
        (diagram.sections[diagram.nodes[i].id] ?? '') == name) {
      final node = diagram.nodes[i];
      final score = diagram.scores[node.id] ?? 3;
      final actors = diagram.members[node.id] ?? const <String>[];
      cards.add(
        BoardCard(
          id: node.id,
          type: 'note',
          text: [
            node.label,
            ['$score/5', if (actors.isNotEmpty) actors.join(', ')].join(' · '),
          ].join('\n'),
          x: x,
          y: header + (5 - score) * step,
          w: colW,
          h: cardH,
          color: journeyScoreColors[score],
          frame: frameId,
          extra: {'score': score, 'actors': actors},
        ),
      );
      x += colW + gap;
      i++;
    }
    x += pad - gap;
    frames.add(
      BoardFrame(
        id: frameId,
        title: name,
        x: start,
        y: 0,
        w: x - start,
        h: frameH,
      ),
    );
    x += gap;
  }
  return Board(
    id: id,
    title: title == 'Mermaid' && diagram.title != null ? diagram.title! : title,
    layout: 'free',
    cards: cards,
    frames: frames,
    edges: [
      for (var e = 0; e < diagram.edges.length; e++)
        BoardEdge(
          id: 'e$e',
          from: diagram.edges[e].from,
          to: diagram.edges[e].to,
          extra: {'head': 'none', 'tail': 'none', 'style': 'solid'},
        ),
    ],
  );
}

const _ink = '#263238';
const _noteColor = '#fff3b0';

/// The drawn width of an edge label.
double _labelWidth(String label) => label.isEmpty ? 0 : 7.0 * label.length + 8;

/// A class or state diagram. It differs from a flowchart in record cards,
/// pseudo states, notes, self loops and lines that end on a group's frame.
Board _umlBoard(
  MermaidDiagram diagram, {
  required String id,
  required String title,
}) {
  final horizontal = diagram.direction == 'LR' || diagram.direction == 'RL';
  final reverse = diagram.direction == 'BT' || diagram.direction == 'RL';
  final groups = {for (final g in diagram.groups) g.id: g};
  final groupOf = {
    for (final group in diagram.groups)
      for (final node in group.nodes) node: group.id,
  };

  BoardCard shape(MermaidNode node) {
    if (node.shape == 'class') {
      final rows = diagram.members[node.id] ?? const <String>[];
      final fields = diagram.scores[node.id] ?? rows.length;
      return umlClassCard(
        id: node.id,
        name: node.label,
        fields: rows.sublist(0, fields),
        methods: rows.sublist(fields),
      );
    }
    final lines = node.label.split('\n');
    final longest = lines.fold<int>(0, (n, l) => l.length > n ? l.length : n);
    var w = 9.0 * longest + 24;
    if (w < 120) w = 120;
    var h = lines.length < 2 ? 56.0 : 24.0 + 20 * lines.length;
    var text = node.label;
    String? color;
    String? outline;
    switch (node.shape) {
      case 'start':
        (w, h, color, outline) = (24, 24, _ink, 'circle');
      case 'end':
        (w, h, text, outline) = (32, 32, '◉', 'circle');
      case 'fork' || 'join':
        (w, h) = horizontal ? (8, 120) : (120, 8);
        color = _ink;
      case 'diamond':
        (w, h, outline) = (40, 40, 'diamond');
      case 'note':
        color = _noteColor;
        h = 16.0 + 20 * lines.length;
      case 'round':
        outline = 'stadium';
        if (lines.length < 2) h = 40;
    }
    return BoardCard(
      id: node.id,
      type: 'note',
      text: text,
      w: w,
      h: h,
      color: color,
      extra: {'shape': ?outline},
    );
  }

  final shapes = {for (final n in diagram.nodes) n.id: shape(n)};

  // Self transitions of one state share one loop.
  final selfLabels = <String, List<String>>{};
  final selfEdge = <String, MermaidEdge>{};
  final lines = <MermaidEdge>[];
  for (final e in diagram.edges) {
    if (e.from != e.to) {
      lines.add(e);
      continue;
    }
    selfEdge[e.from] ??= e;
    final labels = selfLabels[e.from] ??= [];
    if (e.label.isNotEmpty) labels.add(e.label);
  }
  double loopWidth(String node) {
    final w = _labelWidth(selfLabels[node]!.join(', ')) + 16;
    return w < 48 ? 48 : w;
  }

  var widest = 0.0;
  for (final e in lines) {
    final w = _labelWidth(e.label);
    if (w > widest) widest = w;
  }
  var gapX = horizontal ? 60.0 : (widest - 40).clamp(60.0, 240.0);
  final gapY = horizontal && widest + 32 > 80 ? widest + 32 : 80.0;
  for (final node in selfLabels.keys) {
    if (groups.containsKey(node) && loopWidth(node) + 16 > gapX) {
      gapX = loopWidth(node) + 16;
    }
  }

  // A card with a loop keeps room for it (on both sides, to stay centred).
  double room(String node) =>
      selfLabels.containsKey(node) ? loopWidth(node) : 0;
  final ids = diagram.nodes.map((n) => n.id).toList();
  final sizes = {
    for (final n in ids)
      n: (shapes[n]!.w + 2 * room(n), shapes[n]!.h.toDouble()),
  };

  bool inside(String node, String group) {
    var at = groupOf[node];
    while (at != null) {
      if (at == group) return true;
      at = groups[at]!.parent;
    }
    return false;
  }

  // The layout knows only cards: a card inside stands for a composite state.
  String standIn(String end, {required bool source}) {
    if (!groups.containsKey(end)) return end;
    final members = ids.where((n) => inside(n, end));
    return source ? members.last : members.first;
  }

  final pairs = [
    for (final e in lines)
      (standIn(e.from, source: true), standIn(e.to, source: false)),
  ];
  final Map<String, TreePosition> positions;
  final Map<int, List<(double, double)>> routes;
  var frames = const <String, GroupFrame>{};
  if (groups.isEmpty) {
    final layout = layoutLayersRouted(
      ids,
      pairs,
      sizes,
      gapX: gapX,
      gapY: gapY,
      horizontal: horizontal,
      reverse: reverse,
    );
    (positions, routes) = (layout.positions, layout.via);
  } else {
    final layout = layoutLayerGroups(
      ids,
      pairs,
      sizes,
      groupParent: {for (final g in diagram.groups) g.id: g.parent},
      groupOf: groupOf,
      titleWidths: {
        for (final g in diagram.groups) g.id: 8.0 * g.title.length + 32,
      },
      gapX: gapX,
      gapY: gapY,
      horizontal: horizontal,
      reverse: reverse,
    );
    (positions, routes) = (layout.positions, layout.via);
    frames = layout.frames;
  }

  final cards = <String, BoardCard>{
    for (final n in ids)
      n: _placed(
        shapes[n]!,
        positions[n]!.x + room(n),
        positions[n]!.y,
        groupOf[n],
      ),
  };
  var anchors = 0;
  BoardCard anchor((double, double) at, String? frame) {
    final card = BoardCard(
      id: 'point:${anchors++}',
      type: 'point',
      x: at.$1,
      y: at.$2,
      w: 0,
      h: 0,
      frame: frame,
    );
    cards[card.id] = card;
    return card;
  }

  (double, double) centre(String end) {
    if (frames[end] case final f?) return (f.x + f.w / 2, f.y + f.h / 2);
    final c = cards[end]!;
    return (c.x + c.w / 2, c.y + c.h / 2);
  }

  /// Where the line from the middle of [f] to [toward] leaves it.
  (double, double) border(GroupFrame f, (double, double) toward) {
    final (cx, cy) = (f.x + f.w / 2, f.y + f.h / 2);
    final (dx, dy) = (toward.$1 - cx, toward.$2 - cy);
    var t = 1.0;
    if (dx.abs() > f.w / 2) t = f.w / 2 / dx.abs();
    if (dy.abs() * t > f.h / 2) t = f.h / 2 / dy.abs();
    return ((cx + dx * t).roundToDouble(), (cy + dy * t).roundToDouble());
  }

  BoardEdge edge(
    int index,
    MermaidEdge e,
    BoardCard from,
    BoardCard to,
    List<(double, double)> via, {
    String? label,
    double? labelAt,
  }) => BoardEdge(
    id: 'e$index',
    from: from.id,
    to: to.id,
    label: label ?? e.label,
    extra: {
      'head': e.head,
      'tail': e.tail,
      'style': e.style,
      'labelAt': ?labelAt,
      if (via.isNotEmpty)
        ...edgeVia(
          via,
          TreePosition(from.x.toDouble(), from.y.toDouble()),
          TreePosition(to.x.toDouble(), to.y.toDouble()),
        ),
    },
  );

  final edges = <BoardEdge>[];
  final seen = <(String, String), int>{};
  final directed = {for (final t in lines) (t.from, t.to)};
  for (var i = 0; i < lines.length; i++) {
    final e = lines[i];
    var via = [...?routes[i]];
    // Cut what runs inside a composite end and start at its border.
    final ends = <String, BoardCard>{};
    for (final (end, other, source) in [
      (e.from, e.to, true),
      (e.to, e.from, false),
    ]) {
      final f = frames[end];
      if (f == null) {
        ends[end] = cards[end]!;
        continue;
      }
      bool within((double, double) p) =>
          p.$1 >= f.x - 1 &&
          p.$1 <= f.x + f.w + 1 &&
          p.$2 >= f.y - 1 &&
          p.$2 <= f.y + f.h + 1;
      (double, double)? port;
      while (via.isNotEmpty && within(source ? via.first : via.last)) {
        port = source ? via.removeAt(0) : via.removeLast();
      }
      final next = via.isEmpty
          ? centre(other)
          : (source ? via.first : via.last);
      final onBorder =
          port != null &&
          ((port.$1 - f.x).abs() <= 1 ||
              (port.$1 - f.x - f.w).abs() <= 1 ||
              (port.$2 - f.y).abs() <= 1 ||
              (port.$2 - f.y - f.h).abs() <= 1);
      ends[end] = anchor(
        onBorder ? port : border(f, next),
        groups[end]!.parent,
      );
    }
    final from = ends[e.from]!;
    final to = ends[e.to]!;
    // A second line between the same two runs beside the first.
    final again = seen[(e.from, e.to)] ?? 0;
    seen[(e.from, e.to)] = again + 1;
    if (again > 0 && via.isEmpty) {
      final a = (from.x + from.w / 2, from.y + from.h / 2);
      final b = (to.x + to.w / 2, to.y + to.h / 2);
      final side = (again.isOdd ? 1 : -1) * 28.0 * ((again + 1) ~/ 2);
      via = [
        horizontal
            ? ((a.$1 + b.$1) / 2, (a.$2 + b.$2) / 2 + side)
            : ((a.$1 + b.$1) / 2 + side, (a.$2 + b.$2) / 2),
      ];
    }
    final twin = directed.contains((e.to, e.from));
    edges.add(edge(i, e, from, to, via, labelAt: twin ? 0.3 : null));
  }

  // Self loops: out of the right side and back in, between two points.
  for (final MapEntry(key: node, value: e) in selfEdge.entries) {
    final f = frames[node];
    final card = cards[node];
    final right = f == null ? (card!.x + card.w).toDouble() : f.x + f.w;
    final middle = f == null ? card!.y + card.h / 2 : f.y + f.h / 2;
    final half = f == null && card!.h < 32 ? card.h / 4 : 12.0;
    final parent = f == null ? groupOf[node] : groups[node]!.parent;
    final from = anchor((right, middle - half), parent);
    final to = anchor((right, middle + half), parent);
    final out = right + loopWidth(node);
    edges.add(
      edge(edges.length, e, from, to, [
        (out, middle - half),
        (out, middle + half),
      ], label: selfLabels[node]!.join(', ')),
    );
  }

  return Board(
    id: id,
    title: title == 'Mermaid' && diagram.title != null ? diagram.title! : title,
    layout: 'free',
    frames: [
      for (final g in diagram.groups)
        if (frames[g.id] case final f?)
          BoardFrame(id: g.id, title: g.title, x: f.x, y: f.y, w: f.w, h: f.h),
    ],
    cards: cards.values.toList(),
    edges: _spreadLabels(edges, cards),
  );
}

BoardCard _placed(BoardCard c, num x, num y, String? frame) => BoardCard(
  id: c.id,
  type: c.type,
  text: c.text,
  x: x,
  y: y,
  w: c.w,
  h: c.h,
  color: c.color,
  frame: frame,
  extra: c.extra,
);

/// Slides a label along its line until it covers no card and no other label.
List<BoardEdge> _spreadLabels(
  List<BoardEdge> edges,
  Map<String, BoardCard> cards,
) {
  final taken = <EdgeBox>[
    for (final c in cards.values)
      if (c.type != 'point') edgeBoxOf(c),
  ];
  bool free(EdgeBox a) => taken.every(
    (b) =>
        a.x >= b.x + b.w ||
        b.x >= a.x + a.w ||
        a.y >= b.y + b.h ||
        b.y >= a.y + a.h,
  );
  BoardEdge spread(BoardEdge e) {
    if (e.label.isEmpty) return e;
    final from = cards[e.from]!;
    final to = cards[e.to]!;
    final route = edgeRoute(
      e,
      edgeBoxOf(from),
      edgeBoxOf(to),
      fromShape: cardShape(from),
      toShape: cardShape(to),
    );
    if (route == null) return e;
    final w = _labelWidth(e.label);
    EdgeBox box(double at) {
      final (x, y) = routeMidpoint(route, at: at);
      return (x: x - w / 2, y: y - 9, w: w, h: 18.0);
    }

    final wanted = edgeLabelAt(e);
    final at = [
      wanted,
      0.5,
      0.35,
      0.65,
      0.25,
      0.75,
      0.15,
      0.85,
    ].firstWhere((at) => free(box(at)), orElse: () => wanted);
    taken.add(box(at));
    if (at == wanted) return e;
    return BoardEdge(
      id: e.id,
      from: e.from,
      to: e.to,
      label: e.label,
      extra: {...e.extra, 'labelAt': at},
    );
  }

  return [for (final e in edges) spread(e)];
}
