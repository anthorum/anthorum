import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

import '../support/mermaid_uml_checks.dart';

const _library = '''
classDiagram
  title Library
  Book "1" *-- "1..*" Copy : has
  Member "1" --> "0..5" Loan : takes
  Loan "*" --> "1" Copy
  Person <|-- Member
  Person <|-- Librarian
  class Book {
    +String isbn
    +String title
    +reserve(Member m) bool
  }
  class Person {
    <<abstract>>
    #String name
    +email()* String
  }
  Copy : +int shelf
  note for Loan "Due after\\n21 days"
''';

const _storage = '''
classDiagram
  direction LR
  class Repository~T~ {
    <<interface>>
    +find(String id) T
    +save(T item)
  }
  Repository <|.. SqliteRepository
  Repository <|.. MemoryRepository
  SqliteRepository ..> Database : opens
  class Database { +String path }
  Service o-- Repository
  Service --> Logger
  Logger : -List~List~int~~ buffer
  Logger : +flush()\$
''';

const _lab = '''
classDiagram-v2
  namespace Vimes {
    class Amostra {
      +String código
    }
    class Fibra
  }
  namespace Ensaios {
    class Tração
    class Flexão
  }
  Amostra "1" o-- "20" Fibra : contém
  Ensaio <|-- Tração
  Ensaio <|-- Flexão
  Amostra --> Ensaio : sofre
''';

String _big() => [
  'classDiagram',
  for (var i = 1; i < 24; i++) 'Node${(i - 1) ~/ 3} <|-- Node$i',
  'Node3 : +int weight',
  'Node3 --> Node3 : parent',
  'Node1 --> Node2 : left',
  'Node1 --> Node2 : right',
].join('\n');

void main() {
  for (final (name, source) in [
    ('library', _library),
    ('storage', _storage),
    ('lab', _lab),
    ('big', _big()),
  ]) {
    test('$name keeps the layout rules', () {
      expect(layoutProblems(mermaidBoard(parseMermaid(source))), isEmpty);
    });
  }

  test('records, sections, generics, marks and annotations', () {
    final board = mermaidBoard(parseMermaid(_storage));
    final cards = {for (final c in board.cards) c.id: c};
    expect(cards['Repository']!.type, 'record');
    expect(cards['Repository']!.text, '«interface» Repository<T>');
    expect(cards['Logger']!.extra['rows'], [
      '-List<List<int>> buffer',
      '+flush()',
    ]);
    expect(cards['Logger']!.extra['sections'], [1]);
    final library = parseMermaid(_library);
    expect(library.members['Person'], ['#String name', '+email() String']);
    expect(mermaidBoard(library).title, 'Library');
  });

  test('fields come before methods', () {
    final d = parseMermaid('classDiagram\nA : +go()\nA : ~int n\$');
    expect(d.members['A'], ['~int n', '+go()']);
    expect(d.scores['A'], 1);
  });

  test('every relation end', () {
    String ends(String op) {
      final e = parseMermaid('classDiagram\nA $op B').edges.single;
      expect((e.from, e.to), ('A', 'B'));
      return '${e.tail} ${e.head} ${e.style}';
    }

    expect(ends('<|--'), 'inherit none solid');
    expect(ends('*--'), 'compose none solid');
    expect(ends('o--'), 'aggregate none solid');
    expect(ends('-->'), 'none arrow solid');
    expect(ends('--'), 'none none solid');
    expect(ends('..>'), 'none arrow dashed');
    expect(ends('..|>'), 'none inherit dashed');
    expect(ends('..'), 'none none dashed');
    expect(ends('--()'), 'none zero-one solid');
    expect(ends('<|--|>'), 'inherit inherit solid');
    expect(ends('*--o'), 'compose aggregate solid');
  });

  test('multiplicity reads in the order written', () {
    final e = parseMermaid('classDiagram\nA "1" --> "0..*" B : has').edges;
    expect(e.single.label, '1 has 0..*');
  });

  test('declarations, namespaces, notes and skipped lines', () {
    final d = parseMermaid(
      'classDiagram;\r\n'
      '%% comment\r\n'
      'class Animal["Um #quot;animal#quot;"]:::warm;\r\n'
      '<<service>> Zoo\r\n'
      'class Cage <<entity>>\r\n'
      'class `Big Cat`\r\n'
      'namespace Park {\r\n class Gate\r\n}\r\n'
      'note "free<br/>note"\r\n'
      'style Animal fill:#f00\r\nclassDef warm fill:#f00\r\n'
      'click Zoo href "x"\r\ncssClass "Zoo" warm\r\n'
      'accTitle: t\r\naccDescr {\r\n long\r\n}\r\n',
    );
    expect(d.nodes.map((n) => n.label), [
      'Um "animal"',
      '«service» Zoo',
      '«entity» Cage',
      'Big Cat',
      'Gate',
      'free\nnote',
    ]);
    expect(d.groups.single.nodes, ['Gate']);
  });

  for (final line in [
    'A -> B',
    'A <-- ',
    'just some words here',
    '}',
    'direction up',
    'class',
  ]) {
    test('refuses "$line"', () {
      expect(
        () => parseMermaid('classDiagram\nclass A\n$line'),
        throwsA(isA<MermaidParseError>().having((e) => e.line, 'line', 3)),
      );
    });
  }

  test('refuses an open body or namespace at its line', () {
    for (final source in ['class A {\n+x', 'namespace N {\nclass A']) {
      expect(
        () => parseMermaid('classDiagram\n$source'),
        throwsA(isA<MermaidParseError>().having((e) => e.line, 'line', 2)),
      );
    }
  });
}
