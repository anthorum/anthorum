import 'er.dart';
import 'flowchart.dart';
import 'journey.dart';
import 'mindmap.dart';

export 'mindmap.dart';

MermaidDiagram parseMermaid(String text) {
  final lines = text.split('\n');
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index].trim();
    if (line.isEmpty || line.startsWith('%%')) continue;
    if (line.startsWith('flowchart') || line.startsWith('graph')) {
      return parseFlowchart(text);
    }
    if (line.startsWith('erDiagram')) return parseMermaidEr(text);
    if (line == 'mindmap') return parseMermaidMindmap(text);
    if (line == 'journey') return parseMermaidJourney(text);
    throw MermaidParseError(index + 1, line, 'unsupported diagram');
  }
  throw const MermaidParseError(1, '', 'empty');
}
