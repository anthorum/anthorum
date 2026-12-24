import '../../board.dart';
import 'flowchart.dart';

/// A UML use case diagram (`usecase`, `usecase-beta`) as a board.
Board mermaidUseCaseBoard(
  String text, {
  String id = 'mermaid',
  String title = 'Mermaid',
}) => throw const MermaidParseError(1, '', 'unsupported diagram');
