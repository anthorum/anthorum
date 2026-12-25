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
    expect(
      parseMermaid('erDiagram\nCUSTOMER ||--o{ ORDER : places').kind,
      'er',
    );
  });

  test('dispatches class and state text', () {
    expect(parseMermaid('classDiagram\nclass Foo').kind, 'class');
    expect(parseMermaid('stateDiagram-v2\n[*] --> A').kind, 'state');
  });

  test('a type nobody draws is unsupported, on its own line', () {
    expect(
      () => mermaidTextBoard('%% x\n\ngitGraph\ncommit'),
      throwsA(
        isA<MermaidParseError>()
            .having((error) => error.line, 'line', 3)
            .having(mermaidProblem, 'problem', contains('gitGraph')),
      ),
    );
  });

  test('rejects sequence diagrams as unsupported', () {
    expect(
      () => parseMermaid('sequenceDiagram\nAlice->>Bob: hi'),
      throwsA(
        isA<MermaidParseError>()
            .having((error) => error.line, 'line', 1)
            .having((error) => error.text, 'text', 'sequenceDiagram')
            .having((error) => error.message, 'message', 'unsupported diagram'),
      ),
    );
  });

  test('ignores comments and blank lines before the flowchart header', () {
    expect(parseMermaid('%% hi\n\nflowchart LR\nA-->B').kind, 'flowchart');
  });

  test('rejects pie diagrams as unsupported', () {
    expect(
      () => parseMermaid('pie title Pets'),
      throwsA(
        isA<MermaidParseError>()
            .having((error) => error.line, 'line', 1)
            .having((error) => error.text, 'text', 'pie title Pets')
            .having((error) => error.message, 'message', 'unsupported diagram'),
      ),
    );
  });

  test('reads past the settings block and keeps the line numbers', () {
    const text =
        '---\ntitle: "x"\nconfig:\n  theme: base\n---\nflowchart TD\nA-->B\nend';
    expect(
      mermaidHeader(text),
      isA<Object>().having(
        (h) =>
            (h as ({String kind, int line, String text, String? title})).title,
        'title',
        'x',
      ),
    );
    expect(
      () => parseMermaid(text),
      throwsA(
        isA<MermaidParseError>().having((error) => error.line, 'line', 8),
      ),
    );
  });

  test('rejects empty input', () {
    expect(
      () => parseMermaid(''),
      throwsA(
        isA<MermaidParseError>()
            .having((error) => error.line, 'line', 1)
            .having((error) => error.text, 'text', '')
            .having((error) => error.message, 'message', 'empty'),
      ),
    );
  });

  test('rejects whitespace-only input', () {
    expect(
      () => parseMermaid('  \n'),
      throwsA(
        isA<MermaidParseError>()
            .having((error) => error.line, 'line', 1)
            .having((error) => error.text, 'text', '')
            .having((error) => error.message, 'message', 'empty'),
      ),
    );
  });

  test('passes through flowchart parser errors', () {
    expect(
      () => parseMermaid('flowchart TD\nA-->B\nend'),
      throwsA(
        isA<MermaidParseError>()
            .having((error) => error.line, 'line', 3)
            .having((error) => error.text, 'text', 'end'),
      ),
    );
  });
}
