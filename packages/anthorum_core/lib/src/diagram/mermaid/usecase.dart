import 'dart:math' as math;

import '../../board.dart';
import '../../tree_layout.dart';
import '../edge_style.dart';
import '../layers_layout.dart';
import 'flowchart.dart';
import 'sequence.dart';
import 'text.dart';

class _Node {
  _Node(this.name) : label = sequenceMermaidText(name);

  final String name;
  String label;
  String shape = 'stadium';
  bool actor = false;
  bool note = false;

  /// Index of the boundary the use case is in.
  int? boundary;

  /// Screen size.
  double w = 120, h = 56;

  /// Centre along the lines (u) and across them (v).
  double u = 0, v = 0;
  int column = 0, row = 0;
  _Node? attached;

  String get text => actor ? '«actor»\n$label' : label;
}

typedef _Link = ({
  _Node from,
  _Node to,
  String label,
  String head,
  String tail,
  String style,
});

class _UseCases {
  final nodes = <String, _Node>{};
  final boundaries = <String>[];
  final links = <_Link>[];

  /// (target name, text, line, source line).
  final notes = <(String, String, int, String)>[];
  String direction = 'LR';
  String? title;
}

final _line = RegExp(
  r'<\|--|--\|>|<\.\.|\.\.>|<-->|-->|<--|--o|o--|--x|x--|--',
);

/// The position of the relation in [text], outside quotes and brackets.
(int, String)? _operator(String text) {
  var depth = 0;
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final char = text[i];
    if (char == '"') quoted = !quoted;
    if (quoted) continue;
    if (char == '(' || char == '[') depth++;
    if ((char == ')' || char == ']') && depth > 0) depth--;
    if (depth > 0) continue;
    final match = _line.matchAsPrefix(text, i);
    if (match == null) continue;
    final op = match.group(0)!;
    // `o--` and `x--` only count as a word of their own.
    if ((op == 'o--' || op == 'x--') && i > 0 && text[i - 1].trim() != '') {
      continue;
    }
    return (i, op);
  }
  return null;
}

_UseCases _parse(String text) {
  final out = _UseCases();
  final lines = text.split('\n');
  int? boundary;
  (int, String)? boundaryAt;
  var header = false;
  var description = false;

  for (var index = 0; index < lines.length; index++) {
    final original = lines[index].trim();
    Never fail() => throw MermaidParseError(index + 1, original);
    if (description) {
      if (original.contains('}')) description = false;
      continue;
    }
    if (original.isEmpty || original.startsWith('%%')) continue;
    var line = mermaidDropClasses(
      original.replaceFirst(sequenceTrailingSemicolon, ''),
    ).trim();
    if (line.isEmpty) continue;
    if (!header) {
      if (line != 'usecase' && line != 'usecase-beta') fail();
      header = true;
      continue;
    }
    if (RegExp(r'^accDescr\s*\{').hasMatch(line)) {
      description = !line.contains('}');
      continue;
    }
    if (RegExp(
      r'^(?:accTitle|accDescr)\s*:|^(?:style|classDef|class|click|linkStyle)\s+(?![-<.])',
    ).hasMatch(line)) {
      continue;
    }

    /// The node written as [spec]; a later, fuller form sets its label.
    _Node node(String spec, {bool actor = false}) {
      var s = spec.trim();
      String? label, shape, name;
      final alias = RegExp(r'^(.+?)\s+as\s+("[^"]*"|\S+)$').firstMatch(s);
      if (actor && alias != null) {
        name = alias.group(1)!.trim();
        label = alias.group(2);
        if (name.startsWith('"')) (name, label) = (label!, name);
        s = name;
      }
      final shaped = RegExp(
        r'^([^()\[\]"]*?)\s*(?:\((.*)\)|\[(.*)\])$',
      ).firstMatch(s);
      if (shaped != null) {
        final inside = (shaped.group(2) ?? shaped.group(3))!.trim();
        final quoted =
            inside.length >= 2 &&
            inside.startsWith('"') &&
            inside.endsWith('"') &&
            !inside.substring(1, inside.length - 1).contains('"');
        if (inside.isEmpty || (!quoted && RegExp(r'[()\[\]"]').hasMatch(inside))) {
          fail();
        }
        final before = shaped.group(1)!.trim();
        shape = shaped.group(2) != null ? 'stadium' : 'rect';
        label = inside;
        name = before.isEmpty ? sequenceMermaidText(inside) : before;
      } else if (name == null) {
        final quoted = RegExp(r'^"[^"]*"$').hasMatch(s);
        if (!quoted && RegExp(r'[()\[\]{}<>"|@]').hasMatch(s)) fail();
        name = quoted ? sequenceMermaidText(s) : s;
      }
      if (name.isEmpty) fail();
      final n = out.nodes.putIfAbsent(name, () => _Node(name!));
      if (label != null) n.label = sequenceMermaidText(label);
      if (actor) n.actor = true;
      if (shape != null && !n.actor) n.shape = shape;
      if (boundary != null && !n.actor) n.boundary ??= boundary;
      return n;
    }

    if (line == 'end') {
      if (boundary == null) fail();
      boundary = null;
      continue;
    }
    final space = line.indexOf(RegExp(r'\s'));
    final word = space < 0 ? line : line.substring(0, space);
    final rest = space < 0 ? '' : line.substring(space).trim();
    final related = _operator(line);

    if (related == null) {
      if (word == 'title') {
        out.title = sequenceMermaidText(
          rest.replaceFirst(RegExp(r'^:\s*'), ''),
        ).replaceAll('\n', ' ');
      } else if (word == 'direction') {
        if (!const {'LR', 'RL', 'TB', 'TD', 'BT'}.contains(rest)) fail();
        out.direction = rest == 'TD' ? 'TB' : rest;
      } else if (word == 'actor') {
        if (rest.isEmpty) fail();
        for (final spec in rest.split(RegExp(r',(?=(?:[^"]*"[^"]*")*[^"]*$)'))) {
          node(spec, actor: true);
        }
      } else if (word == 'systemBoundary') {
        // Boundaries inside boundaries are not drawn.
        if (boundary != null || rest.isEmpty) fail();
        final titled = RegExp(r'^[^\[\]"]*\[(.*)\]$').firstMatch(rest);
        if (titled == null && RegExp(r'[\[\](){}@]').hasMatch(rest)) fail();
        boundary = out.boundaries.length;
        boundaryAt = (index + 1, original);
        out.boundaries.add(
          sequenceMermaidText(titled?.group(1) ?? rest).replaceAll('\n', ' '),
        );
      } else if (word == 'note') {
        final match = RegExp(r'^for\s+(.+?)\s+("[^"]*")$').firstMatch(rest);
        if (match == null) fail();
        out.notes.add((
          match.group(1)!,
          sequenceMermaidText(match.group(2)!),
          index + 1,
          original,
        ));
      } else if (word == 'usecase') {
        if (rest.isEmpty) fail();
        node(rest);
      } else if (word == 'json') {
        fail();
      } else {
        // A use case on its own line: `(Label)`, `id(Label)`, `id[Label]`.
        if (!RegExp(r'[\])]$').hasMatch(line)) fail();
        node(line);
      }
      continue;
    }

    final (at, op) = related;
    var left = line.substring(0, at).trim();
    var right = line.substring(at + op.length).trim();
    var label = '';
    final piped = RegExp(r'^\|([^|]*)\|\s*(.*)$').firstMatch(right);
    if (piped != null) {
      label = piped.group(1)!;
      right = piped.group(2)!;
    } else {
      // `A -- text --> B`
      final second = op == '--' ? _operator(right) : null;
      if (second != null && second.$2 != '--') {
        label = right.substring(0, second.$1);
        right = right.substring(second.$1 + second.$2.length).trim();
      }
      // The first `:` outside quotes and brackets: `(Pay: cash) : later`.
      final colon = RegExp(
        r'^((?:[^:"()\[\]]|"[^"]*"|\((?:[^()"]|"[^"]*")*\)|\[(?:[^\[\]"]|"[^"]*")*\])*):',
      ).firstMatch(right);
      if (colon != null) {
        label = right.substring(colon.end);
        right = colon.group(1)!.trim();
      }
    }
    final usedOp = op == '--' && label.isNotEmpty
        ? (_operator(line.substring(at + 2))?.$2 ?? op)
        : op;
    label = sequenceMermaidText(label);
    final dotted = usedOp == '..>' || usedOp == '<..';
    if (dotted) {
      final kind = RegExp(
        r'^(?:<<|«)?\s*(include|extend)s?\s*(?:>>|»)?(?:\s+(.*))?$',
        dotAll: true,
      ).firstMatch(label);
      if (kind != null) {
        var more = kind.group(2)?.trim() ?? '';
        // `A ..> : include B` names the other end after the word.
        if (right.isEmpty) {
          right = more;
          more = '';
        }
        label = '«${kind.group(1)}» $more'.trim();
      }
    }
    if (left.isEmpty || right.isEmpty) fail();
    final a = node(left), b = node(right);
    if (a == b) fail();
    if (usedOp.endsWith('x') || usedOp.startsWith('x')) {
      label = label.isEmpty ? '✕' : '$label ✕';
    }
    // Written backwards: swap the ends so the head is at `to`.
    final reversed = const {'<|--', '<..', '<--', 'o--', 'x--'}.contains(usedOp);
    out.links.add((
      from: reversed ? b : a,
      to: reversed ? a : b,
      label: label,
      head: switch (usedOp) {
        '--|>' || '<|--' => 'inherit',
        '-->' || '<--' || '<-->' || '..>' || '<..' => 'arrow',
        '--o' || 'o--' => 'zero-one',
        _ => 'none',
      },
      tail: usedOp == '<-->' ? 'arrow' : 'none',
      style: dotted ? 'dashed' : 'solid',
    ));
  }

  if (!header) throw const MermaidParseError(1, '', 'empty');
  if (boundary != null) {
    throw MermaidParseError(boundaryAt!.$1, boundaryAt.$2);
  }
  return out;
}

int _longest(String text) =>
    text.split('\n').fold(0, (n, line) => math.max(n, line.length));

int _rowsOf(String text) => '\n'.allMatches(text).length + 1;

bool _overlap(EdgeBox a, EdgeBox b) =>
    a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;

/// A UML use case diagram (`usecase`, `usecase-beta`) as a board.
///
/// Actors stand outside the boundaries, use cases in columns inside them
/// (an included or extending one further along). Every line bends through the
/// empty space between columns and rows, so none runs through a card.
Board mermaidUseCaseBoard(
  String text, {
  String id = 'mermaid',
  String title = 'Mermaid',
}) {
  final diagram = _parse(text);
  final links = [...diagram.links];
  final all = diagram.nodes.values.toList();
  final horizontal = diagram.direction == 'LR' || diagram.direction == 'RL';
  final reverse = diagram.direction == 'RL' || diagram.direction == 'BT';

  // Notes: one card per target, placed right after it.
  final noteTexts = <_Node, List<String>>{};
  for (final (target, note, line, source) in diagram.notes) {
    final name = target.replaceAll(RegExp(r'^[("\[]+|[)"\]]+$'), '');
    final node = diagram.nodes[target] ?? diagram.nodes[name];
    if (node == null) throw MermaidParseError(line, source);
    (noteTexts[node] ??= []).add(note);
  }
  for (final MapEntry(key: target, value: texts) in noteTexts.entries) {
    target.attached = _Node('note ${target.name}')
      ..label = texts.join('\n')
      ..shape = 'rect'
      ..note = true
      ..boundary = target.boundary;
  }

  void size(_Node n) {
    final lines = _rowsOf(n.text);
    n.w = math.max(120, 9.0 * _longest(n.text) + 24);
    n.h = n.actor
        ? math.max(48, 14 + 18.0 * lines)
        : (lines == 1 ? 44 : 28 + 18.0 * lines);
  }

  final actors = all.where((n) => n.actor).toList();
  final cases = all.where((n) => !n.actor).toList();
  for (final n in all) {
    size(n);
    if (n.attached case final note?) size(note);
  }
  final placed = [
    ...all,
    for (final n in all) ?n.attached,
  ];
  double du(_Node n) => horizontal ? n.w : n.h;
  double dv(_Node n) => horizontal ? n.h : n.w;

  // Columns: what is included, and what extends, stands further along.
  final ranks = assignLayers(
    [for (final n in cases) n.name],
    [
      for (final l in links)
        if (!l.from.actor && !l.to.actor && l.style == 'dashed')
          l.label.startsWith('«extend»')
              ? (l.to.name, l.from.name)
              : (l.from.name, l.to.name),
    ],
  );
  for (final n in cases) {
    n.column = ranks[n.name] ?? 0;
  }
  final columns = cases.fold(1, (n, c) => math.max(n, c.column + 1));

  // Sides: actors that are only pointed to stand at the far end; actors
  // related to each other stay together.
  final group = {for (final a in actors) a: a};
  _Node root(_Node a) => group[a] == a ? a : root(group[a]!);
  for (final l in links) {
    if (l.from.actor && l.to.actor) group[root(l.from)] = root(l.to);
  }
  final groups = <_Node, List<_Node>>{};
  for (final a in actors) {
    (groups[root(a)] ??= []).add(a);
  }
  bool pointedTo(_Node a) {
    final uses = links.where((l) => (l.from == a) != (l.to == a)).where(
      (l) => !l.from.actor || !l.to.actor,
    );
    return uses.isNotEmpty && uses.every((l) => l.to == a && l.head == 'arrow');
  }

  final right = <_Node>{
    for (final members in groups.values)
      if (members.any(pointedTo)) ...members,
  };
  if (right.isEmpty && groups.length > 1) {
    var count = 0;
    for (final members in groups.values.toList().reversed) {
      if (count + members.length > actors.length ~/ 2) break;
      count += members.length;
      right.addAll(members);
    }
  }
  final sides = [
    actors.where((a) => !right.contains(a)).toList(),
    actors.where(right.contains).toList(),
  ];

  // Widths of the columns and of the gaps between them.
  final labelWidth = links.fold(
    0.0,
    (n, l) => l.label.isEmpty ? n : math.max(n, 8.0 * _longest(l.label) + 16),
  );
  double slot(Iterable<_Node> nodes) => nodes.fold(
    0.0,
    (n, c) => math.max(n, math.max(du(c), c.attached == null ? 0 : du(c.attached!))),
  );
  final slots = [
    for (var c = 0; c < columns; c++)
      slot(cases.where((n) => n.column == c)),
  ];
  final sideSlots = [slot(sides[0]), slot(sides[1])];
  final widest = [...slots, ...sideSlots].fold(0.0, math.max);
  final gap = [160.0, labelWidth + 64, widest / 2 + 40].reduce(math.max);
  final rowGap = horizontal ? 32.0 : math.max(32.0, labelWidth + 16);

  final columnStart = <double>[];
  var u = sides[0].isEmpty ? 20.0 : sideSlots[0] + gap;
  final contentStart = u;
  for (var c = 0; c < columns; c++) {
    columnStart.add(u);
    u += slots[c] + (c + 1 < columns ? gap : 0);
  }
  final titleSpan = diagram.boundaries.fold(
    0.0,
    (n, t) => math.max(n, 8.0 * t.length + 32),
  );
  final contentEnd = horizontal
      ? math.max(u, contentStart + titleSpan - 40)
      : u;

  // Rows, one band per boundary; use cases outside any boundary come last.
  final rowDv = [
    for (final n in cases) ...[
      dv(n),
      if (n.attached case final note?) dv(note),
    ],
  ].fold(56.0, math.max);
  final pitch = rowDv + rowGap;
  final bands = <(int?, List<_Node>)>[
    for (var b = 0; b < diagram.boundaries.length; b++)
      (b, cases.where((n) => n.boundary == b).toList()),
    (null, cases.where((n) => n.boundary == null).toList()),
  ];
  final frameSpans = <(String, double, double)>[];
  var v = 40.0;
  for (final (boundary, members) in bands) {
    if (boundary == null && members.isEmpty) continue;
    var rows = 1;
    for (var c = 0; c < columns; c++) {
      final column = members.where((n) => n.column == c).toList();
      // Next to the actors or cases it is linked from.
      double order(_Node n) {
        final near = [
          for (final l in links)
            if (l.from == n || l.to == n)
              if ((l.from == n ? l.to : l.from) case final other)
                if (c == 0
                    ? other.actor
                    : !other.actor && other.column < c)
                  c == 0 ? actors.indexOf(other).toDouble() : other.v,
        ];
        return near.isEmpty
            ? double.maxFinite
            : near.reduce((a, b) => a + b) / near.length;
      }

      final keys = {for (final n in column) n: order(n)};
      column.sort((a, b) {
        final by = keys[a]!.compareTo(keys[b]!);
        return by != 0 ? by : cases.indexOf(a).compareTo(cases.indexOf(b));
      });
      var row = 0;
      for (final n in column) {
        n.row = row++;
        n.v = v + n.row * pitch + rowDv / 2;
        if (n.attached case final note?) {
          note
            ..column = c
            ..v = v + row++ * pitch + rowDv / 2;
        }
      }
      rows = math.max(rows, row);
    }
    var end = v + rows * pitch - rowGap;
    if (boundary != null) {
      if (!horizontal) end = math.max(end, v + titleSpan - 40);
      frameSpans.add((diagram.boundaries[boundary], v, end));
    }
    v = end + math.max(72, rowGap);
  }
  for (final n in placed) {
    if (!n.actor && !(n.note && actors.any((a) => a.attached == n))) {
      n.u = columnStart[n.column] + slots[n.column] / 2;
    }
  }

  // Actors level with what they use, then pushed apart.
  final sideStart = [20.0, contentEnd + gap];
  for (var side = 0; side < 2; side++) {
    final wanted = <_Node, double>{};
    for (final a in sides[side]) {
      final near = [
        for (final l in links)
          if (l.from == a && !l.to.actor)
            l.to.v
          else if (l.to == a && !l.from.actor)
            l.from.v,
      ];
      wanted[a] = near.isEmpty
          ? double.maxFinite
          : near.reduce((x, y) => x + y) / near.length;
    }
    final sorted = [...sides[side]]
      ..sort((a, b) {
        final by = wanted[a]!.compareTo(wanted[b]!);
        return by != 0 ? by : actors.indexOf(a).compareTo(actors.indexOf(b));
      });
    var free = 40.0;
    for (final a in sorted) {
      final want = wanted[a] == double.maxFinite ? free : wanted[a]!;
      a.u = sideStart[side] + sideSlots[side] / 2;
      a.v = math.max(want, free + dv(a) / 2);
      free = a.v + dv(a) / 2 + rowGap;
      if (a.attached case final note?) {
        note
          ..u = a.u
          ..v = free + dv(note) / 2;
        free = note.v + dv(note) / 2 + rowGap;
      }
    }
  }

  // Screen coordinates.
  final end = sides[1].isEmpty ? contentEnd + 20 : sideStart[1] + sideSlots[1];
  (double, double) screen(double u, double v) {
    final along = reverse ? end - u : u;
    return horizontal ? (along, v) : (v, along);
  }

  final cardId = {for (var i = 0; i < placed.length; i++) placed[i]: 'u$i'};
  final boxes = <_Node, EdgeBox>{};
  for (final n in placed) {
    final (x, y) = screen(n.u, n.v);
    boxes[n] = (
      x: (x - n.w / 2).roundToDouble(),
      y: (y - n.h / 2).roundToDouble(),
      w: n.w,
      h: n.h,
    );
  }
  final rects = <(String, EdgeBox)>[];
  for (final (name, from, to) in frameSpans) {
    final (ax, ay) = screen(contentStart, from);
    final (bx, by) = screen(contentEnd, to);
    var width = (ax - bx).abs() + 40;
    width = math.max(width, 8.0 * name.length + 32);
    rects.add((
      name,
      (
        x: math.min(ax, bx) - 20,
        y: math.min(ay, by) - 40,
        w: width,
        h: (by - ay).abs() + 60,
      ),
    ));
  }

  // Routes, in (u, v).
  double slotStart(_Node n) => n.actor
      ? sideStart[right.contains(n) ? 1 : 0]
      : columnStart[n.column];
  double slotWidth(_Node n) =>
      n.actor ? sideSlots[right.contains(n) ? 1 : 0] : slots[n.column];
  int order(_Node n) => n.actor ? (right.contains(n) ? columns : -1) : n.column;

  List<(double, double)> route(_Node a, _Node b) {
    if (order(a) == order(b)) {
      // Out of the column and back: actors on their outer side.
      final out = a.actor && !right.contains(a)
          ? math.max(4.0, slotStart(a) - 16)
          : slotStart(a) + slotWidth(a) + 24;
      return [(out, a.v), (out, b.v)];
    }
    final forward = order(a) < order(b);
    final (low, high) = forward ? (a, b) : (b, a);
    final from = (slotStart(low) + slotWidth(low) + 4, low.v);
    final to = (slotStart(high) - 4, high.v);
    final points = <(double, double)>[from];
    if (order(high) - order(low) > 1) {
      // Past other columns: along the free strip between two rows.
      final middle = (low.v + high.v) / 2;
      final strips = [
        for (final (_, members) in bands)
          for (final n in members) ...[
            n.v - rowDv / 2 - rowGap / 2,
            n.v + rowDv / 2 + rowGap / 2,
          ],
      ];
      final strip = strips.reduce(
        (x, y) => (x - middle).abs() <= (y - middle).abs() ? x : y,
      );
      points
        ..add((from.$1 + gap - 8, strip))
        ..add((to.$1 - gap + 8, strip));
    }
    points.add(to);
    return forward ? points : points.reversed.toList();
  }

  final edges = <BoardEdge>[];
  final labels = <EdgeBox>[];
  for (var i = 0; i < links.length; i++) {
    final l = links[i];
    final a = boxes[l.from]!, b = boxes[l.to]!;
    var edge = BoardEdge(
      id: 'e$i',
      from: cardId[l.from]!,
      to: cardId[l.to]!,
      label: l.label,
      extra: {
        'head': l.head,
        'tail': l.tail,
        'style': l.style,
        ...edgeVia(
          [for (final (pu, pv) in route(l.from, l.to)) screen(pu, pv)],
          TreePosition(a.x, a.y),
          TreePosition(b.x, b.y),
        ),
      },
    );
    if (l.label.isNotEmpty) {
      // Slide the label along its line until it covers nothing.
      final line = edgeRoute(edge, a, b)!;
      final w = 8.0 * _longest(l.label) + 8, h = 18.0 * _rowsOf(l.label);
      EdgeBox at(double t) {
        final (x, y) = routeMidpoint(line, at: t);
        return (x: x - w / 2, y: y - h / 2, w: w, h: h);
      }

      const tries = [0.5, 0.35, 0.65, 0.25, 0.75, 0.15, 0.85, 0.42, 0.58];
      final t = tries.firstWhere(
        (t) =>
            !labels.any((o) => _overlap(at(t), o)) &&
            !boxes.values.any((o) => _overlap(at(t), o)),
        orElse: () => 0.5,
      );
      labels.add(at(t));
      edge = BoardEdge(
        id: edge.id,
        from: edge.from,
        to: edge.to,
        label: edge.label,
        extra: {...edge.extra, 'labelAt': t},
      );
    }
    edges.add(edge);
  }
  for (final n in all) {
    if (n.attached case final note?) {
      edges.add(
        BoardEdge(
          id: 'n${cardId[n]}',
          from: cardId[note]!,
          to: cardId[n]!,
          extra: const {'head': 'none', 'style': 'dotted'},
        ),
      );
    }
  }

  String? frameOf(_Node n) => n.boundary == null ? null : 'b${n.boundary}';
  final ownTitle = diagram.title;
  return Board(
    id: id,
    title: title == 'Mermaid' && ownTitle != null ? ownTitle : title,
    layout: 'free',
    frames: [
      for (var i = 0; i < rects.length; i++)
        BoardFrame(
          id: 'b$i',
          title: rects[i].$1,
          x: rects[i].$2.x,
          y: rects[i].$2.y,
          w: rects[i].$2.w,
          h: rects[i].$2.h,
        ),
    ],
    cards: [
      for (final n in placed)
        BoardCard(
          id: cardId[n]!,
          type: 'note',
          text: n.text,
          x: boxes[n]!.x,
          y: boxes[n]!.y,
          w: n.w,
          h: n.h,
          frame: frameOf(n),
          extra: {
            'shape': ?(n.actor
                ? 'round'
                : (n.shape == 'stadium' ? 'stadium' : null)),
          },
        ),
    ],
    edges: edges,
  );
}
