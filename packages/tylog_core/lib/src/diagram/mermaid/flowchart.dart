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
  final unsupported = RegExp(r'^(?:subgraph|end|direction)(?:\s|$)');
  // Styling only changes colours on a board: skip it instead of refusing the diagram.
  final styling = RegExp(r'^(?:style|classDef|class|click|linkStyle)(?:\s|$)');
  final operator = RegExp(
    r'^(?:--\s+(.+?)\s+-->|-\.\s+(.+?)\s+\.->|==\s+(.+?)\s+==>|-\.->|-\.-|-->|---|==>|===)',
  );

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
    line = line.replaceAll(RegExp(r':::\w+(?:-\w+)*'), '');
    if (unsupported.hasMatch(line)) {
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
      return node;
    }

    var start = 0;
    MermaidNode? previous;
    String? pendingHead;
    var pendingStyle = 'solid';
    var pendingLabel = '';
    var depth = 0;
    var quoted = false;
    for (var i = 0; i <= line.length; i++) {
      if (i < line.length) {
        final char = line[i];
        if (char == '"') quoted = !quoted;
        if (!quoted) {
          if ('[({'.contains(char)) depth++;
          if (char == '>' && depth == 0 &&
              RegExp(r'^[A-Za-z0-9_]+$').hasMatch(line.substring(start, i).trim())) {
            depth++;
          }
          if ('])}'.contains(char) && depth > 0) depth--;
          if (depth == 0 && char == '&') {
            throw MermaidParseError(index + 1, original);
          }
        }
      }
      final match = i < line.length && depth == 0 && !quoted
          ? operator.matchAsPrefix(line.substring(i))
          : null;
      if (match == null && i < line.length) continue;
      final node = readNode(line.substring(start, i));
      if (previous != null) {
        edges.add(MermaidEdge(
          from: previous.id,
          to: node.id,
          label: pendingLabel,
          head: pendingHead!,
          style: pendingStyle,
        ));
      }
      previous = node;
      if (match == null) break;
      final op = match.group(0)!;
      pendingHead = op.endsWith('>') ? 'arrow' : 'none';
      pendingStyle = op.startsWith('-.') ? 'dashed' : 'solid';
      pendingLabel = (match.group(1) ?? match.group(2) ?? match.group(3) ?? '').trim();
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
  return MermaidDiagram(direction: direction, nodes: nodes.values.toList(), edges: edges);
}
