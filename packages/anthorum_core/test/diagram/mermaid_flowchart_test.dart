import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('parses nodes, labels and labelled edges', () {
    final diagram = parseFlowchart(
      'flowchart TD\n  A[Start] --> B{Is it?}\n  B -->|Yes| C[OK]\n  B -- No --> D[End]',
    );

    expect(diagram.kind, 'flowchart');
    expect(diagram.direction, 'TD');
    expect(diagram.nodes, const [
      MermaidNode('A', 'Start'),
      MermaidNode('B', 'Is it?', shape: 'diamond'),
      MermaidNode('C', 'OK'),
      MermaidNode('D', 'End'),
    ]);
    expect(diagram.edges, const [
      MermaidEdge(from: 'A', to: 'B'),
      MermaidEdge(from: 'B', to: 'C', label: 'Yes'),
      MermaidEdge(from: 'B', to: 'D', label: 'No'),
    ]);
  });

  test('parses graph direction', () {
    expect(parseFlowchart('graph LR\nA-->B').direction, 'LR');
  });

  test('normalizes TB to TD', () {
    expect(parseFlowchart('flowchart TB\nA-->B').direction, 'TD');
  });

  test('defaults direction when the header omits it', () {
    expect(parseFlowchart('flowchart\nA-->B').direction, 'TD');
  });

  test('parses a dashed arrow', () {
    expect(parseFlowchart('A -.-> B').edges, const [
      MermaidEdge(from: 'A', to: 'B', style: 'dashed'),
    ]);
  });

  test('parses a labelled dashed arrow', () {
    expect(parseFlowchart('A -. Yes .-> B').edges, const [
      MermaidEdge(from: 'A', to: 'B', label: 'Yes', style: 'dashed'),
    ]);
  });

  test('parses a double-line arrow as solid', () {
    expect(parseFlowchart('A ==> B').edges, const [
      MermaidEdge(from: 'A', to: 'B'),
    ]);
  });

  test('parses a labelled double-line arrow', () {
    expect(parseFlowchart('A == Yes ==> B').edges, const [
      MermaidEdge(from: 'A', to: 'B', label: 'Yes'),
    ]);
  });

  test('parses an edge without a head', () {
    expect(parseFlowchart('A --- B').edges, const [
      MermaidEdge(from: 'A', to: 'B', head: 'none'),
    ]);
  });

  test('parses a dashed edge without a head', () {
    expect(parseFlowchart('A -.- B').edges, const [
      MermaidEdge(from: 'A', to: 'B', head: 'none', style: 'dashed'),
    ]);
  });

  test('parses a chain as adjacent edges', () {
    expect(parseFlowchart('A --> B --> C').edges, const [
      MermaidEdge(from: 'A', to: 'B'),
      MermaidEdge(from: 'B', to: 'C'),
    ]);
  });

  test('skips comments and blank lines', () {
    final diagram = parseFlowchart('\n%% note\n\nA --> B');
    expect(diagram.nodes.map((node) => node.id), ['A', 'B']);
  });

  test('accepts a trailing semicolon', () {
    expect(parseFlowchart('A --> B;').edges, const [
      MermaidEdge(from: 'A', to: 'B'),
    ]);
  });

  test('an explicit label replaces a bare reference label', () {
    final diagram = parseFlowchart('A[One] --> B\nA --> C');
    expect(diagram.nodes.first, const MermaidNode('A', 'One'));
  });

  test('reports a stray end with line and trimmed text', () {
    expect(
      () => parseFlowchart('flowchart TD\nA-->B\n  end  '),
      throwsA(
        isA<MermaidParseError>()
            .having((error) => error.line, 'line', 3)
            .having((error) => error.text, 'text', 'end'),
      ),
    );
  });

  group('subgraph', () {
    test('reads id, title and the nodes inside', () {
      final diagram = parseFlowchart(
        'flowchart TD\n'
        'Edit --> Save\n'
        'subgraph phone [Phone app]\n'
        '  Save --> Queue[Queue upload]\n'
        'end\n'
        'Queue --> Inbox',
      );
      expect(diagram.groups, const [
        MermaidGroup('phone', 'Phone app', nodes: ['Save', 'Queue']),
      ]);
      expect(diagram.nodes.map((n) => n.id), [
        'Edit',
        'Save',
        'Queue',
        'Inbox',
      ]);
      expect(diagram.edges, hasLength(3));
    });

    test('title forms: bare id, quoted title, title with spaces', () {
      final diagram = parseFlowchart(
        'flowchart TD\n'
        'subgraph one\nA\nend\n'
        'subgraph two ["Second step"]\nB\nend\n'
        'subgraph "Third step"\nC\nend\n'
        'subgraph Fourth step\nD\nend',
      );
      expect(diagram.groups.map((g) => (g.id, g.title)), [
        ('one', 'one'),
        ('two', 'Second step'),
        ('subGraph0', 'Third step'),
        ('subGraph1', 'Fourth step'),
      ]);
    });

    test('nested subgraphs keep their own nodes, direction is skipped', () {
      final diagram = parseFlowchart(
        'flowchart LR\n'
        'subgraph outer [Thesis]\n'
        '  direction TB\n'
        '  subgraph inner [Draft]\n'
        '    Intro --> Review\n'
        '  end\n'
        '  Review --> Final\n'
        'end',
      );
      expect(diagram.groups, const [
        MermaidGroup('outer', 'Thesis', nodes: ['Final']),
        MermaidGroup(
          'inner',
          'Draft',
          parent: 'outer',
          nodes: ['Intro', 'Review'],
        ),
      ]);
      expect(diagram.direction, 'LR');
    });

    test('a node stays in the first subgraph that closes around it', () {
      final diagram = parseFlowchart(
        'subgraph a\nX --> Y\nend\nsubgraph b\nY --> Z\nend',
      );
      expect(diagram.groups.map((g) => g.nodes), [
        ['X', 'Y'],
        ['Z'],
      ]);
    });

    test(
      'a line to a subgraph goes to its first node, from one leaves its last',
      () {
        final diagram = parseFlowchart(
          'flowchart TD\n'
          'Start --> work\n'
          'subgraph work [Work]\n  A --> B\nend\n'
          'work --> Done',
        );
        expect(diagram.nodes.map((n) => n.id), ['Start', 'A', 'B', 'Done']);
        expect(diagram.edges.map((e) => '${e.from}-${e.to}'), [
          'Start-A',
          'A-B',
          'B-Done',
        ]);
      },
    );

    test('an unclosed subgraph closes at the end of the text', () {
      final diagram = parseFlowchart('flowchart TD\nsubgraph X\nA --> B');
      expect(diagram.groups.single.nodes, ['A', 'B']);
    });

    test('rejects a subgraph without a name and a repeated id', () {
      expect(
        () => parseFlowchart('flowchart TD\nsubgraph\nA\nend'),
        throwsA(isA<MermaidParseError>().having((e) => e.line, 'line', 2)),
      );
      expect(
        () => parseFlowchart('subgraph X\nA\nend\nsubgraph X\nB\nend'),
        throwsA(isA<MermaidParseError>().having((e) => e.line, 'line', 4)),
      );
    });

    test('direction outside a subgraph is still refused', () {
      expect(
        () => parseFlowchart('flowchart TD\ndirection LR'),
        throwsA(isA<MermaidParseError>()),
      );
    });
  });

  test('skips styling statements after the header (real vault fence)', () {
    final diagram = parseFlowchart(
      'flowchart LR\nA:::hot-->B(Bee):::cold\nclassDef blue fill:#66deff,stroke:#000\nclass A blue\nstyle B fill:#f9f\nlinkStyle 0 stroke:#f00\nclick A callback',
    );
    expect(diagram.nodes.map((node) => node.id), ['A', 'B']);
    expect(diagram.edges, hasLength(1));
  });

  test('rejects style statements', () {
    expect(
      () => parseFlowchart('style A fill:#f9f'),
      throwsA(isA<MermaidParseError>()),
    );
  });

  group('A & B', () {
    List<String> links(String text) => [
      for (final e in parseFlowchart(text).edges) '${e.from}-${e.to}',
    ];

    test('links every node on the left to every node on the right', () {
      expect(links('A & B --> C & D'), ['A-C', 'A-D', 'B-C', 'B-D']);
    });

    test('works inside a chain and keeps label and style', () {
      final diagram = parseFlowchart('A --> B & C -.->|later| D');
      expect(diagram.edges.map((e) => '${e.from}-${e.to}'), [
        'A-B',
        'A-C',
        'B-D',
        'C-D',
      ]);
      expect(diagram.edges.last.label, 'later');
      expect(diagram.edges.last.style, 'dashed');
    });

    test('nodes in a list keep their own shapes and labels', () {
      final diagram = parseFlowchart('A[Tom & Jerry] & B{"Q & A"} --> C');
      expect(diagram.nodes, const [
        MermaidNode('A', 'Tom & Jerry'),
        MermaidNode('B', 'Q & A', shape: 'diamond'),
        MermaidNode('C', 'C'),
      ]);
      expect(diagram.edges, hasLength(2));
    });

    test('a list on its own declares the nodes', () {
      final diagram = parseFlowchart('A & B');
      expect(diagram.nodes.map((n) => n.id), ['A', 'B']);
      expect(diagram.edges, isEmpty);
    });

    test('rejects an empty entry', () {
      expect(
        () => parseFlowchart('A & --> C'),
        throwsA(isA<MermaidParseError>()),
      );
      expect(
        () => parseFlowchart('A && B --> C'),
        throwsA(isA<MermaidParseError>()),
      );
    });
  });

  test('rejects a non-flowchart header', () {
    expect(
      () => parseFlowchart('pie title X'),
      throwsA(
        isA<MermaidParseError>()
            .having((error) => error.line, 'line', 1)
            .having((error) => error.text, 'text', 'pie title X'),
      ),
    );
  });
}
