import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('dispatches flowchart text', () {
    expect(parseMermaid('flowchart TD\nA-->B').kind, 'flowchart');
  });

  test('dispatches graph text', () {
    expect(parseMermaid('graph LR\nA-->B').kind, 'flowchart');
  });

  test('dispatches ER text', () {
    expect(parseMermaid('erDiagram\nCUSTOMER ||--o{ ORDER : places').kind, 'er');
  });

  test('rejects class diagrams as unsupported', () {
    expect(
      () => parseMermaid('classDiagram\nclass Foo'),
      throwsA(isA<MermaidParseError>()
          .having((error) => error.line, 'line', 1)
          .having((error) => error.text, 'text', 'classDiagram')
          .having((error) => error.message, 'message', 'unsupported diagram')),
    );
  });

  test('rejects sequence diagrams as unsupported', () {
    expect(
      () => parseMermaid('sequenceDiagram\nAlice->>Bob: hi'),
      throwsA(isA<MermaidParseError>()
          .having((error) => error.line, 'line', 1)
          .having((error) => error.text, 'text', 'sequenceDiagram')
          .having((error) => error.message, 'message', 'unsupported diagram')),
    );
  });

  test('ignores comments and blank lines before the flowchart header', () {
    expect(parseMermaid('%% hi\n\nflowchart LR\nA-->B').kind, 'flowchart');
  });

  test('rejects pie diagrams as unsupported', () {
    expect(
      () => parseMermaid('pie title Pets'),
      throwsA(isA<MermaidParseError>()
          .having((error) => error.line, 'line', 1)
          .having((error) => error.text, 'text', 'pie title Pets')
          .having((error) => error.message, 'message', 'unsupported diagram')),
    );
  });

  test('rejects front matter as unsupported', () {
    expect(
      () => parseMermaid('---\ntitle: x\n---\nflowchart TD'),
      throwsA(isA<MermaidParseError>()
          .having((error) => error.line, 'line', 1)
          .having((error) => error.text, 'text', '---')
          .having((error) => error.message, 'message', 'unsupported diagram')),
    );
  });

  test('rejects empty input', () {
    expect(
      () => parseMermaid(''),
      throwsA(isA<MermaidParseError>()
          .having((error) => error.line, 'line', 1)
          .having((error) => error.text, 'text', '')
          .having((error) => error.message, 'message', 'empty')),
    );
  });

  test('rejects whitespace-only input', () {
    expect(
      () => parseMermaid('  \n'),
      throwsA(isA<MermaidParseError>()
          .having((error) => error.line, 'line', 1)
          .having((error) => error.text, 'text', '')
          .having((error) => error.message, 'message', 'empty')),
    );
  });

  test('passes through flowchart parser errors', () {
    expect(
      () => parseMermaid('flowchart TD\nA-->B\nend'),
      throwsA(isA<MermaidParseError>().having((error) => error.line, 'line', 3).having((error) => error.text, 'text', 'end')),
    );
  });
}
