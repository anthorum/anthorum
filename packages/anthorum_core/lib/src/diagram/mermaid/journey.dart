import 'flowchart.dart';

/// User journey:
///
/// ```
/// journey
///   title My working day
///   section Go to work
///     Make tea: 5: Me
///     Go upstairs: 3: Me, Cat
/// ```
///
/// Each step is `task: score: actors` with a score from 1 (bad) to 5 (good);
/// actors are optional. Steps before the first `section` belong to an
/// unnamed one. Ids are positional (`j0`, `j1`, ...) because tasks repeat.
MermaidDiagram parseMermaidJourney(String text) {
  final lines = text.split('\n');
  final nodes = <MermaidNode>[];
  final sections = <String, String>{};
  final scores = <String, int>{};
  final actors = <String, List<String>>{};
  String? title;
  var section = '';
  var seenHeader = false;
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index].trim();
    if (line.isEmpty || line.startsWith('%%')) continue;
    if (!seenHeader) {
      seenHeader = true;
      if (line != 'journey') {
        throw MermaidParseError(index + 1, line, 'expected journey');
      }
      continue;
    }
    if (line.startsWith('title ') || line == 'title') {
      title = line.substring(5).trim();
      continue;
    }
    if (line.startsWith('section ') || line == 'section') {
      section = line.substring(7).trim();
      continue;
    }
    final parts = line.split(':');
    final score = parts.length >= 2 ? int.tryParse(parts[1].trim()) : null;
    if (parts.length < 2 || parts[0].trim().isEmpty || score == null) {
      throw MermaidParseError(index + 1, line);
    }
    final id = 'j${nodes.length}';
    nodes.add(MermaidNode(id, parts[0].trim()));
    sections[id] = section;
    scores[id] = score.clamp(1, 5);
    actors[id] = parts.length > 2
        ? parts
              .sublist(2)
              .join(':')
              .split(',')
              .map((a) => a.trim())
              .where((a) => a.isNotEmpty)
              .toList()
        : <String>[];
  }
  if (nodes.isEmpty) throw const MermaidParseError(1, '', 'empty');
  return MermaidDiagram(
    kind: 'journey',
    direction: 'LR',
    nodes: nodes,
    edges: [
      for (var i = 1; i < nodes.length; i++)
        MermaidEdge(from: nodes[i - 1].id, to: nodes[i].id, head: 'none'),
    ],
    members: actors,
    title: title,
    sections: sections,
    scores: scores,
  );
}
