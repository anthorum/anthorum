import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('exports parser and parses ER entities and relationships', () {
    final dynamic diagram = parseMermaidEr(
      'erDiagram\n  CUSTOMER ||--o{ ORDER : places\n  CUSTOMER {\n    string name\n    int id PK\n  }\n  ORDER ||..|{ LINE-ITEM : contains',
    );

    expect(diagram.kind, 'er');
    expect(diagram.nodes.map((node) => node.id), [
      'CUSTOMER',
      'ORDER',
      'LINE-ITEM',
    ]);
    expect(diagram.nodes.map((node) => [node.label, node.shape]), [
      ['CUSTOMER', 'rect'],
      ['ORDER', 'rect'],
      ['LINE-ITEM', 'rect'],
    ]);
    expect(
      diagram.edges.map(
        (edge) => [
          edge.from,
          edge.to,
          edge.label,
          edge.tail,
          edge.head,
          edge.style,
        ],
      ),
      [
        ['CUSTOMER', 'ORDER', 'places', 'crow-one', 'zero-many', 'solid'],
        ['ORDER', 'LINE-ITEM', 'contains', 'crow-one', 'crow-many', 'dashed'],
      ],
    );
    expect(diagram.members, {
      'CUSTOMER': ['name: string', 'id: int PK'],
    });
  });

  test('parses zero-many tail and crow-one head', () {
    final dynamic diagram = parseMermaidEr('A }o--|| B : x');

    expect(
      [diagram.edges.single.tail, diagram.edges.single.head],
      ['zero-many', 'crow-one'],
    );
  });

  test('parses zero-one markers on both ends', () {
    final dynamic diagram = parseMermaidEr('A |o--o| B : x');

    expect(
      [diagram.edges.single.tail, diagram.edges.single.head],
      ['zero-one', 'zero-one'],
    );
  });

  test('entities without a block have no members entry', () {
    final dynamic diagram = parseMermaidEr('A ||--|| B : links');

    expect(diagram.members, isEmpty);
  });

  test('relationship label defaults to empty', () {
    final dynamic diagram = parseMermaidEr('erDiagram\n  A ||--o{ B');

    expect(diagram.edges.single.label, '');
  });

  test('rejects unsupported title statement with its line number', () {
    expect(
      () => parseMermaidEr('erDiagram\n  title X'),
      throwsA(
        isA<MermaidParseError>().having((error) => error.line, 'line', 2),
      ),
    );
  });

  test('rejects an unclosed entity block', () {
    expect(
      () => parseMermaidEr('erDiagram\n A {\n  int x'),
      throwsA(isA<MermaidParseError>()),
    );
  });

  test('rejects a non-ER header with its line number', () {
    expect(
      () => parseMermaidEr('classDiagram'),
      throwsA(
        isA<MermaidParseError>().having((error) => error.line, 'line', 1),
      ),
    );
  });
}
