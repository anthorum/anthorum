import '../../board.dart';
import 'flowchart.dart';

/// A UML sequence diagram (`sequenceDiagram`) as a board.
Board mermaidSequenceBoard(
  String text, {
  String id = 'mermaid',
  String title = 'Mermaid',
}) => throw const MermaidParseError(1, '', 'unsupported diagram');
