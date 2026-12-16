import 'flowchart.dart';

/// Mindmap: indentation is depth; `::icon(...)` lines and `:::class` suffixes are ignored.
/// Ids are positional (`m0`, `m1`, ...) because labels repeat.
MermaidDiagram parseMermaidMindmap(String text) {
  final lines = text.split('\n');
  final shaped = RegExp(r'^[^\s()\[\]{}]*(\(\(|\[|\(|\{\{)(.*?)(\)\)|\]|\)|\}\})$');
  final nodes = <MermaidNode>[];
  final edges = <MermaidEdge>[];
  final stack = <(int, String)>[]; // (indent, id)
  var seenHeader = false;

  for (var index = 0; index < lines.length; index++) {
    final raw = lines[index].replaceAll('\t', '    ');
    var line = raw.trim();
    if (line.isEmpty || line.startsWith('%%')) continue;
    if (!seenHeader) {
      seenHeader = true;
      if (line != 'mindmap') throw MermaidParseError(index + 1, line, 'expected mindmap');
      continue;
    }
    if (line.startsWith('::')) continue;
    line = line.replaceFirst(RegExp(r':::\S+$'), '').replaceFirst(RegExp(r'::icon\(.*\)$'), '').trim();
    if (line.isEmpty) continue;
    final indent = raw.length - raw.trimLeft().length;
    var label = line;
    var shape = 'rect';
    final match = shaped.firstMatch(line);
    if (match != null) {
      label = match.group(2)!.trim();
      shape = switch (match.group(1)) { '((' => 'circle', '(' => 'round', _ => 'rect' };
    }
    if (label.length >= 2 && label.startsWith('"') && label.endsWith('"')) {
      label = label.substring(1, label.length - 1);
    }
    final id = 'm${nodes.length}';
    nodes.add(MermaidNode(id, label, shape: shape));
    while (stack.isNotEmpty && stack.last.$1 >= indent) {
      stack.removeLast();
    }
    // A second top-level line joins the first root so the diagram stays a tree.
    final parent = stack.isNotEmpty ? stack.last.$2 : (nodes.length > 1 ? 'm0' : null);
    if (parent != null) {
      edges.add(MermaidEdge(from: parent, to: id, head: 'none'));
    }
    stack.add((indent, id));
  }
  if (nodes.isEmpty) throw const MermaidParseError(1, '', 'empty');
  return MermaidDiagram(kind: 'mindmap', direction: 'LR', nodes: nodes, edges: edges);
}
