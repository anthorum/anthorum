import 'flowchart.dart';

MermaidDiagram parseMermaidEr(String text) {
  final lines = text.split('\n');
  final nodes = <String, MermaidNode>{};
  final edges = <MermaidEdge>[];
  final members = <String, List<String>>{};
  final relationship = RegExp(
    r'^([A-Za-z0-9_-]+)\s+(\|\||\|o|\}\||\}o)(--|\.\.)(\|\||o\||\|\{|o\{)\s+([A-Za-z0-9_-]+)(?:\s*:\s*("[^"]*"|[^"\s][^"]*))?\s*$',
  );
  final block = RegExp(r'^([A-Za-z0-9_-]+)\s*\{$');
  final attribute = RegExp(
    r'^([^\s"{}]+)\s+([^\s"{}]+)((?:\s+(?:PK|FK|UK))*)(?:\s+"[^"]*")?\s*$',
  );
  const tails = {'||': 'crow-one', '|o': 'zero-one', '}|': 'crow-many', '}o': 'zero-many'};
  const heads = {'||': 'crow-one', 'o|': 'zero-one', '|{': 'crow-many', 'o{': 'zero-many'};
  String? entity;
  var blockLine = 0;
  var first = true;

  void addNode(String name) {
    nodes.putIfAbsent(name, () => MermaidNode(name, name));
  }

  for (var index = 0; index < lines.length; index++) {
    final line = lines[index].trim();
    if (line.isEmpty || line.startsWith('%%')) continue;
    if (first) {
      first = false;
      if (line == 'erDiagram') continue;
    }
    if (entity != null) {
      if (line == '}') {
        entity = null;
        continue;
      }
      final match = attribute.firstMatch(line);
      if (match == null) throw MermaidParseError(index + 1, line);
      final keys = match.group(3)!.trim().split(RegExp(r'\s+')).where((key) => key.isNotEmpty).join(' ');
      members[entity]!.add('${match.group(2)}: ${match.group(1)}${keys.isEmpty ? '' : ' $keys'}');
      continue;
    }
    final blockMatch = block.firstMatch(line);
    if (blockMatch != null) {
      entity = blockMatch.group(1)!;
      blockLine = index;
      addNode(entity);
      members.putIfAbsent(entity, () => []);
      continue;
    }
    final match = relationship.firstMatch(line);
    if (match == null) throw MermaidParseError(index + 1, line);
    final from = match.group(1)!;
    final to = match.group(5)!;
    addNode(from);
    addNode(to);
    var label = (match.group(6) ?? '').trim();
    if (label.startsWith('"') && label.endsWith('"')) {
      label = label.substring(1, label.length - 1);
    }
    edges.add(MermaidEdge(
      from: from,
      to: to,
      label: label,
      tail: tails[match.group(2)]!,
      head: heads[match.group(4)]!,
      style: match.group(3) == '--' ? 'solid' : 'dashed',
    ));
  }
  if (entity != null) throw MermaidParseError(blockLine + 1, lines[blockLine].trim());
  return MermaidDiagram(kind: 'er', nodes: nodes.values.toList(), edges: edges, members: members);
}
