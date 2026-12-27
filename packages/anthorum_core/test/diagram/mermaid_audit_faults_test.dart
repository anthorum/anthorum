import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

const _flow = 'flowchart TD\n  A --> B';

void main() {
  group('drawn fences', () {
    test('indented, list-item and longer fences are drawn', () {
      for (final note in [
        '  ```mermaid\n  $_flow\n  ```',
        '- ```mermaid\n  flowchart TD\n    A --> B\n  ```\n- next',
        '````mermaid\n$_flow\n````',
        '```mermaid\n$_flow\n``` \nafter',
      ]) {
        final out = withMermaidDrawings(note);
        expect(out, contains('#tylog-board'), reason: note);
      }
    });

    test('a list item keeps its drawing inside it', () {
      final out = withMermaidDrawings(
        '- ```mermaid\n  sequenceDiagram\n  A->>B: hi\n  ```\n- next',
      );
      final lines = out.split('\n').skip(1).toList();
      expect(lines.first, startsWith('- #'));
      expect(lines.last, '- next');
      for (final line in lines.sublist(1, lines.length - 1)) {
        expect(line, startsWith('  '));
      }
    });

    test('an example inside a longer fence is left alone', () {
      const note = '````text\n```mermaid\n$_flow\n```\n````';
      expect(withMermaidDrawings(note), note);
    });

    test('an indented family fence is drawn', () {
      const ann = NoteRef(
        id: 'ann',
        path: 'people/ann.typ',
        title: 'Ann',
        kind: 'person',
        outgoingLinks: [],
      );
      expect(
        withMermaidDrawings('- ```family\n  ann\n  ```', notes: [ann]),
        contains('Ann family tree'),
      );
    });
  });

  test(':::class is kept inside labels and member text', () {
    final flow = parseMermaid(
      'flowchart TD\n'
      '  A["Use :::warning here"]:::hot -->|a :::b| B>c :::d]:::x',
    );
    expect(flow.nodes.map((n) => n.label), ['Use :::warning here', 'c :::d']);
    expect(flow.edges.single.label, 'a :::b');
    final uml = parseMermaid(
      'classDiagram\n  class Foo:::hot {\n    +Map{a}\n    +say :::loud\n  }\n'
      '  Foo : +shout :::louder',
    );
    expect(
      uml.members['Foo']!.join(' '),
      allOf(contains(':::loud'), contains(':::louder')),
    );
    final uses = mermaidTextBoard(
      'usecase\n  actor U:::a\n  U --> (Read :::me)',
    );
    expect(uses.cards.map((c) => c.text).join(), contains('Read :::me'));
    // Only a brace on its own ends the members, so `+Map{a}` above does not.
    expect(uml.members['Foo'], hasLength(3));
  });

  test('gantt refuses an impossible time of day', () {
    for (final time in ['12:99', '25:00', '12:00:99']) {
      final format = time.length > 5 ? 'HH:mm:ss' : 'HH:mm';
      expect(
        () => mermaidTextBoard(
          'gantt\n  dateFormat YYYY-MM-DD $format\n  A :2020-01-01 $time, 1d',
        ),
        throwsA(isA<MermaidParseError>()),
        reason: time,
      );
    }
  });

  test('autonumber refuses numbers it cannot count with', () {
    for (final value in ['Infinity', 'NaN', '1e999', '1e308 1e308']) {
      expect(
        () => mermaidTextBoard(
          'sequenceDiagram\n  autonumber $value\n  A->>B: a\n  A->>B: b',
        ),
        throwsA(isA<MermaidParseError>().having((e) => e.line, 'line', 2)),
        reason: value,
      );
    }
  });

  test('every label reads breaks and entities alike', () {
    const label = 'a<BR/>b #quot;c#quot; #9829; #apos;';
    const want = 'a\nb "c" ♥ \'';
    for (final source in [
      'classDiagram\n  note "$label"',
      'sequenceDiagram\n  Note over A: $label',
      'timeline\n  2020 : $label',
    ]) {
      final board = mermaidTextBoard(source);
      final text = board.cards.map((c) => c.text).join('\n');
      expect(text, contains(want), reason: source);
    }
    final gantt = mermaidTextBoard(
      'gantt\n  section $label\n  T :2020-01-01, 1d',
    );
    expect(gantt.toJson().toString(), contains('b "c" ♥ \''));
    final pie = withMermaidDrawings('```mermaid\npie\n  "$label" : 1\n```');
    expect(pie, contains('b \\"c\\" ♥ \''));
  });

  test(':::word inside the label of an arrow is kept', () {
    final flow = parseFlowchart(
      'flowchart TD\n  A:::hot -- say :::loud --> B:::hot\n'
      '  B -. a:::b .-> C\n  C == d :::e ==> A\n  A --- D:::x --> B',
    );
    expect(flow.edges.map((e) => e.label), [
      'say :::loud',
      'a:::b',
      'd :::e',
      '',
      '',
    ]);
    expect(flow.nodes.map((n) => n.id), ['A', 'B', 'C', 'D']);
  });
}
