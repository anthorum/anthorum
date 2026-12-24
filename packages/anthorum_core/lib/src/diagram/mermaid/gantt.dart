import '../../board.dart';
import 'flowchart.dart';

/// A plan with bars on a time axis (`gantt`) as a board.
Board mermaidGanttBoard(
  String text, {
  String id = 'mermaid',
  String title = 'Mermaid',
}) => throw const MermaidParseError(1, '', 'unsupported diagram');
