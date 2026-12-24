import '../../board.dart';
import 'class.dart';
import 'er.dart';
import 'flowchart.dart';
import 'gantt.dart';
import 'journey.dart';
import 'mermaid_board.dart';
import 'mindmap.dart';
import 'sequence.dart';
import 'state.dart';
import 'timeline.dart';
import 'usecase.dart';

export 'mindmap.dart';

/// The first word of a Mermaid text (`flowchart`, `classDiagram`, `pie`, ...),
/// its line, and the text with a leading `---` settings block blanked, so
/// line numbers stay those of the note.
({String kind, int line, String text, String? title}) mermaidHeader(
  String text,
) {
  final lines = text.split('\n');
  String? title;
  final start = lines.indexWhere((line) => line.trim().isNotEmpty);
  if (start >= 0 && lines[start].trim() == '---') {
    final end = lines.indexWhere((line) => line.trim() == '---', start + 1);
    if (end > 0) {
      for (var i = start; i <= end; i++) {
        final match = RegExp(r'^title:\s*(.+)$').firstMatch(lines[i].trim());
        title ??= match?.group(1)!.replaceAll(RegExp(r'''^["']|["']$'''), '');
        lines[i] = '';
      }
    }
  }
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index].trim();
    if (line.isEmpty || line.startsWith('%%')) continue;
    return (
      kind: line.split(RegExp(r'[\s:;]')).first,
      line: index + 1,
      text: lines.join('\n'),
      title: title,
    );
  }
  throw const MermaidParseError(1, '', 'empty');
}

/// Whether [kind] (see [mermaidHeader]) is a chart: drawn, but no board.
bool isMermaidChart(String kind) =>
    const {'pie', 'xychart', 'xychart-beta'}.contains(kind);

/// The diagram types that are a graph of nodes and lines; [mermaidTextBoard]
/// reads these and the ones that are drawn along an axis.
MermaidDiagram parseMermaid(String text) {
  final head = mermaidHeader(text);
  return switch (head.kind) {
    'flowchart' || 'graph' => parseFlowchart(head.text),
    'erDiagram' => parseMermaidEr(head.text),
    'mindmap' => parseMermaidMindmap(head.text),
    'journey' => parseMermaidJourney(head.text),
    'classDiagram' || 'classDiagram-v2' => parseMermaidClass(head.text),
    'stateDiagram' || 'stateDiagram-v2' => parseMermaidState(head.text),
    _ => throw MermaidParseError(
      head.line,
      head.text.split('\n')[head.line - 1].trim(),
      'unsupported diagram',
    ),
  };
}

/// Any Mermaid text that can be a board, laid out. Without a [title] the
/// board takes the one in the text's settings block.
Board mermaidTextBoard(
  String text, {
  String id = 'mermaid',
  String title = 'Mermaid',
}) {
  final head = mermaidHeader(text);
  if (title == 'Mermaid') title = head.title ?? title;
  final draw = switch (head.kind) {
    'sequenceDiagram' => mermaidSequenceBoard,
    'usecase' || 'usecase-beta' => mermaidUseCaseBoard,
    'gantt' => mermaidGanttBoard,
    'timeline' => mermaidTimelineBoard,
    _ => null,
  };
  return draw == null
      ? mermaidBoard(parseMermaid(text), id: id, title: title)
      : draw(head.text, id: id, title: title);
}
