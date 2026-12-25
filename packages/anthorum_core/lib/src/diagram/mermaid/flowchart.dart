import 'text.dart';

class MermaidNode {
  const MermaidNode(this.id, this.label, {this.shape = 'rect'});

  final String id;
  final String label;
  final String shape;

  @override
  bool operator ==(Object other) =>
      other is MermaidNode &&
      other.id == id &&
      other.label == label &&
      other.shape == shape;

  @override
  int get hashCode => Object.hash(id, label, shape);
}

MermaidNode? parseFlowNode(String token) {
  final text = token.trim();
  final match = RegExp(r'^[A-Za-z0-9_]+').firstMatch(text);
  if (match == null) return null;

  final id = match.group(0)!;
  final rest = text.substring(id.length);
  if (rest.isEmpty) return MermaidNode(id, id);

  const shapes = [
    ('((', '))', 'circle'),
    ('([', '])', 'stadium'),
    ('[', ']', 'rect'),
    ('(', ')', 'round'),
    ('{', '}', 'diamond'),
    ('>', ']', 'flag'),
  ];
  for (final (open, close, shape) in shapes) {
    if (!rest.startsWith(open) ||
        !rest.endsWith(close) ||
        rest.length < open.length + close.length) {
      continue;
    }
    var label = rest.substring(open.length, rest.length - close.length).trim();
    var quoted = false;
    for (final char in label.split('')) {
      if (char == '"') {
        quoted = !quoted;
      } else if (!quoted && '[](){}'.contains(char)) {
        return null;
      }
    }
    if (label.length >= 2 && label.startsWith('"') && label.endsWith('"')) {
      label = label.substring(1, label.length - 1);
    }
    return MermaidNode(id, label, shape: shape);
  }
  return null;
}

class MermaidEdge {
  const MermaidEdge({
    required this.from,
    required this.to,
    this.label = '',
    this.head = 'arrow',
    this.tail = 'none',
    this.style = 'solid',
  });

  final String from;
  final String to;
  final String label;
  final String head;
  final String tail;
  final String style;

  @override
  bool operator ==(Object other) =>
      other is MermaidEdge &&
      other.from == from &&
      other.to == to &&
      other.label == label &&
      other.head == head &&
      other.tail == tail &&
      other.style == style;

  @override
  int get hashCode => Object.hash(from, to, label, head, tail, style);
}

/// A flowchart `subgraph ... end` block: drawn as a titled frame around its
/// nodes. [parent] is the enclosing subgraph (null at the top).
class MermaidGroup {
  const MermaidGroup(this.id, this.title, {this.parent, this.nodes = const []});

  final String id;
  final String title;
  final String? parent;

  /// Node ids that belong directly to this group (not to a nested one),
  /// in source order.
  final List<String> nodes;

  @override
  bool operator ==(Object other) =>
      other is MermaidGroup &&
      other.id == id &&
      other.title == title &&
      other.parent == parent &&
      _sameList(other.nodes, nodes);

  @override
  int get hashCode => Object.hash(id, title, parent, Object.hashAll(nodes));
}

bool _sameList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

class MermaidDiagram {
  const MermaidDiagram({
    this.kind = 'flowchart',
    this.direction = 'TD',
    this.nodes = const [],
    this.edges = const [],
    this.members = const {},
    this.title,
    this.sections = const {},
    this.scores = const {},
    this.groups = const [],
  });

  final String kind;
  final String direction;
  final List<MermaidNode> nodes;
  final List<MermaidEdge> edges;

  /// ER attributes / class members per entity, in source order (empty for flowcharts).
  final Map<String, List<String>> members;

  /// The diagram's own `title` line (user journey), if any.
  final String? title;

  /// User journey: each step's section name and score (1 to 5), by node id.
  /// Actors are in [members].
  final Map<String, String> sections;
  final Map<String, int> scores;

  /// Flowchart subgraphs, each before the ones nested in it.
  final List<MermaidGroup> groups;
}

class MermaidParseError extends FormatException {
  /// [reason] replaces the default message, e.g. 'unsupported diagram' or 'empty'.
  const MermaidParseError(this.line, this.text, [String? reason])
    : super(reason ?? 'Invalid Mermaid statement on line $line: $text');

  final int line;
  final String text;
}

MermaidDiagram parseFlowchart(String text) {
  final lines = text.split('\n');
  final nodes = <String, MermaidNode>{};
  final explicit = <String>{};
  final edges = <MermaidEdge>[];
  var direction = 'TD';
  var first = true;
  var sawHeader = false;
  final header = RegExp(r'^(?:flowchart|graph)(?:\s+(TD|TB|LR|RL|BT))?$');
  // Styling only changes colours on a board: skip it instead of refusing the diagram.
  final styling = RegExp(r'^(?:style|classDef|class|click|linkStyle)(?:\s|$)');
  final operator = RegExp(
    r'^(?:--\s+(.+?)\s+-->|-\.\s+(.+?)\s+\.->|==\s+(.+?)\s+==>|-\.->|-\.-|-->|---|==>|===)',
  );

  // Subgraphs: open ones (innermost last), each with the node ids written
  // inside it. A node belongs to the first subgraph that closes around it,
  // so a nested subgraph keeps its own nodes (as Mermaid does).
  final groupOrder = <String>[];
  final groupTitle = <String, String>{};
  final groupParent = <String, String?>{};
  final groupNodes = <String, List<String>>{};
  final open = <(String, List<String>)>[];
  final claimed = <String, String>{};
  var autoGroup = 0;

  for (var index = 0; index < lines.length; index++) {
    final original = lines[index].trim();
    if (original.isEmpty || original.startsWith('%%')) continue;
    var line = original;
    if (line.endsWith(';')) line = line.substring(0, line.length - 1).trim();
    if (line.isEmpty) continue;
    if (first) {
      first = false;
      final match = header.firstMatch(line);
      if (match != null) {
        sawHeader = true;
        direction = match.group(1) ?? 'TD';
        if (direction == 'TB') direction = 'TD';
        continue;
      }
    }
    if (sawHeader && styling.hasMatch(line)) continue;
    // `A(x):::cls` attaches a style class; the class only colours the node.
    line = mermaidDropClasses(line, flowchart: true);

    if (RegExp(r'^subgraph(?:\s|$)').hasMatch(line)) {
      final (id, title) =
          _subgraphHeader(
            line.substring('subgraph'.length).trim(),
            () => 'subGraph${autoGroup++}',
          ) ??
          (throw MermaidParseError(index + 1, original));
      if (groupTitle.containsKey(id)) {
        throw MermaidParseError(index + 1, original);
      }
      groupOrder.add(id);
      groupTitle[id] = title;
      groupParent[id] = open.isEmpty ? null : open.last.$1;
      open.add((id, <String>[]));
      continue;
    }
    if (line == 'end') {
      if (open.isEmpty) throw MermaidParseError(index + 1, original);
      final (id, mentioned) = open.removeLast();
      groupNodes[id] = [
        for (final node in mentioned)
          if (!claimed.containsKey(node) && !groupTitle.containsKey(node)) node,
      ];
      for (final node in groupNodes[id]!) {
        claimed[node] = id;
      }
      continue;
    }
    // A subgraph's own direction: the board lays every group out in the
    // diagram's direction, so the line changes nothing.
    if (RegExp(r'^direction\s+(?:TD|TB|LR|RL|BT)$').hasMatch(line) &&
        open.isNotEmpty) {
      continue;
    }
    if (RegExp(r'^(?:subgraph|end|direction)(?:\s|$)').hasMatch(line)) {
      throw MermaidParseError(index + 1, original);
    }

    MermaidNode readNode(String token) {
      final node = parseFlowNode(token);
      if (node == null) throw MermaidParseError(index + 1, original);
      final isExplicit = token.trim() != node.id;
      if (!nodes.containsKey(node.id) ||
          (isExplicit && !explicit.contains(node.id))) {
        nodes[node.id] = node;
      }
      if (isExplicit) explicit.add(node.id);
      if (open.isNotEmpty) open.last.$2.add(node.id);
      return node;
    }

    // `A & B --> C`: each side of an arrow can list several nodes, and every
    // node on the left links to every node on the right.
    List<MermaidNode> readNodes(String segment, List<int> ands) {
      final out = <MermaidNode>[];
      var from = 0;
      for (final at in [...ands, segment.length]) {
        final token = segment.substring(from, at);
        if (token.trim().isEmpty) throw MermaidParseError(index + 1, original);
        out.add(readNode(token));
        from = at + 1;
      }
      return out;
    }

    var start = 0;
    var previous = <MermaidNode>[];
    String? pendingHead;
    var pendingStyle = 'solid';
    var pendingLabel = '';
    var depth = 0;
    var quoted = false;
    final ands = <int>[];
    for (var i = 0; i <= line.length; i++) {
      if (i < line.length) {
        final char = line[i];
        if (char == '"') quoted = !quoted;
        if (!quoted) {
          if ('[({'.contains(char)) depth++;
          if (char == '>' &&
              depth == 0 &&
              RegExp(r'^[A-Za-z0-9_]+$').hasMatch(
                line.substring(start, i).trim().split('&').last.trim(),
              )) {
            depth++;
          }
          if ('])}'.contains(char) && depth > 0) depth--;
          if (depth == 0 && char == '&') {
            ands.add(i - start);
            continue;
          }
        }
      }
      final match = i < line.length && depth == 0 && !quoted
          ? operator.matchAsPrefix(line.substring(i))
          : null;
      if (match == null && i < line.length) continue;
      final current = readNodes(line.substring(start, i), ands);
      ands.clear();
      for (final from in previous) {
        for (final to in current) {
          edges.add(
            MermaidEdge(
              from: from.id,
              to: to.id,
              label: pendingLabel,
              head: pendingHead!,
              style: pendingStyle,
            ),
          );
        }
      }
      previous = current;
      if (match == null) break;
      final op = match.group(0)!;
      pendingHead = op.endsWith('>') ? 'arrow' : 'none';
      pendingStyle = op.startsWith('-.') ? 'dashed' : 'solid';
      pendingLabel = (match.group(1) ?? match.group(2) ?? match.group(3) ?? '')
          .trim();
      i += op.length;
      if (i < line.length && line[i] == '|') {
        final end = line.indexOf('|', i + 1);
        if (end < 0) throw MermaidParseError(index + 1, original);
        pendingLabel = line.substring(i + 1, end);
        i = end + 1;
      }
      start = i;
      i--;
    }
  }
  // A subgraph left open at the end of the text closes there.
  while (open.isNotEmpty) {
    final (id, mentioned) = open.removeLast();
    groupNodes[id] = [
      for (final node in mentioned)
        if (!claimed.containsKey(node) && !groupTitle.containsKey(node)) node,
    ];
    for (final node in groupNodes[id]!) {
      claimed[node] = id;
    }
  }
  if (groupOrder.isEmpty) {
    return MermaidDiagram(
      direction: direction,
      nodes: nodes.values.toList(),
      edges: edges,
    );
  }

  // A line to a subgraph (`A --> group`) goes to its first node; a line from
  // one leaves from its last node. The group is not a node of its own.
  final groupIds = groupTitle.keys.toSet();
  List<String> membersOf(String group) {
    final all = <String>{...groupNodes[group]!};
    for (final child in groupOrder) {
      if (groupParent[child] == group) all.addAll(membersOf(child));
    }
    return [
      for (final id in nodes.keys)
        if (all.contains(id)) id,
    ];
  }

  final standIns = {
    for (final id in groupIds)
      if (nodes.containsKey(id) && !explicit.contains(id)) id,
  };
  for (final id in standIns) {
    nodes.remove(id);
  }
  final redirected = <MermaidEdge>[];
  for (final edge in edges) {
    final fromMembers = standIns.contains(edge.from)
        ? membersOf(edge.from)
        : [edge.from];
    final toMembers = standIns.contains(edge.to)
        ? membersOf(edge.to)
        : [edge.to];
    if (fromMembers.isEmpty || toMembers.isEmpty) continue;
    final from = fromMembers.last;
    final to = toMembers.first;
    if (from == to) continue;
    redirected.add(
      MermaidEdge(
        from: from,
        to: to,
        label: edge.label,
        head: edge.head,
        tail: edge.tail,
        style: edge.style,
      ),
    );
  }
  return MermaidDiagram(
    direction: direction,
    nodes: nodes.values.toList(),
    edges: redirected,
    groups: [
      for (final id in groupOrder)
        MermaidGroup(
          id,
          groupTitle[id]!,
          parent: groupParent[id],
          nodes: [
            for (final node in groupNodes[id]!)
              if (nodes.containsKey(node)) node,
          ],
        ),
    ],
  );
}

/// `id`, `id[Title]`, `id ["Title"]`, `"Title"` or `Title with spaces`
/// (the last two get [autoId], as in Mermaid). Null when it is not one.
(String, String)? _subgraphHeader(String rest, String Function() autoId) {
  String unquote(String text) {
    final t = text.trim();
    return t.length >= 2 && t.startsWith('"') && t.endsWith('"')
        ? t.substring(1, t.length - 1).trim()
        : t;
  }

  if (rest.isEmpty) return null;
  final titled = RegExp(r'^([A-Za-z0-9_-]+)\s*\[(.*)\]$').firstMatch(rest);
  if (titled != null) {
    final title = unquote(titled.group(2)!);
    return (titled.group(1)!, title.isEmpty ? titled.group(1)! : title);
  }
  if (RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(rest)) return (rest, rest);
  if (RegExp(r'[\[\](){}]').hasMatch(rest)) return null;
  final title = unquote(rest);
  if (title.isEmpty) return null;
  return (autoId(), title);
}
