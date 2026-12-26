import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('flowchart TD creates note cards and directed edge metadata', () {
    final board = mermaidBoard(parseMermaid('flowchart TD\nA-->B'));

    expect(board.layout, 'free');
    expect(board.cards.map((card) => card.toJson()).toList(), [
      containsPair('id', 'A'),
      containsPair('id', 'B'),
    ]);
    for (final card in board.cards) {
      expect(card.type, 'note');
      expect(card.text, card.id);
      expect(card.w, 120);
      expect(card.h, 56);
    }
    expect(board.cards[1].y, greaterThan(board.cards[0].y));
    expect(board.edges.single.toJson(), {
      'id': 'e0',
      'from': 'A',
      'to': 'B',
      'label': '',
      'head': 'arrow',
      'tail': 'none',
      'style': 'solid',
    });
  });

  test('flowchart LR lays cards out horizontally', () {
    final board = mermaidBoard(parseMermaid('flowchart LR\nA-->B'));

    expect(board.cards[1].x, greaterThan(board.cards[0].x));
    expect(board.cards[1].y, board.cards[0].y);
  });

  test('ER diagrams create records and preserve members and cardinalities', () {
    final board = mermaidBoard(
      parseMermaid(
        'erDiagram\n  CUSTOMER ||--o{ ORDER : places\n  CUSTOMER {\n    string name\n    int id PK\n  }\n  ORDER ||..|{ LINE-ITEM : contains',
      ),
    );

    expect(board.cards.map((card) => card.id), [
      'CUSTOMER',
      'ORDER',
      'LINE-ITEM',
    ]);
    expect(board.cards.map((card) => card.type), [
      'record',
      'record',
      'record',
    ]);
    expect(board.cards.first.extra, {
      'rows': ['name: string', 'id: int PK'],
      'sections': [],
    });
    expect(board.edges.first.toJson(), {
      'id': 'e0',
      'from': 'CUSTOMER',
      'to': 'ORDER',
      'label': 'places',
      'head': 'zero-many',
      'tail': 'crow-one',
      'style': 'solid',
    });
  });

  test('flowchart cards do not overlap', () {
    final board = mermaidBoard(parseMermaid('flowchart TD\nA-->B'));

    for (var i = 0; i < board.cards.length; i++) {
      for (var j = i + 1; j < board.cards.length; j++) {
        final a = board.cards[i];
        final b = board.cards[j];
        final overlaps =
            a.x < b.x + b.w &&
            b.x < a.x + a.w &&
            a.y < b.y + b.h &&
            b.y < a.y + a.h;
        expect(overlaps, isFalse);
      }
    }
  });

  test('building the same Mermaid board twice is deterministic', () {
    final diagram = parseMermaid('flowchart TD\nA-->B');

    expect(mermaidBoard(diagram).toJson(), mermaidBoard(diagram).toJson());
  });

  test('a subgraph becomes a titled frame around its cards', () {
    final board = mermaidBoard(
      parseMermaid(
        'flowchart TD\n'
        'Edit --> Save\n'
        'subgraph phone [Phone]\n'
        '  subgraph local [On disk]\n'
        '    Save --> Index\n'
        '  end\n'
        '  Index --> Queue\n'
        'end\n'
        'Queue --> Server',
      ),
    );
    expect(board.frames.map((f) => (f.id, f.title)), [
      ('phone', 'Phone'),
      ('local', 'On disk'),
    ]);
    final frameOf = {for (final c in board.cards) c.id: c.frame};
    expect(frameOf, {
      'Edit': null,
      'Save': 'local',
      'Index': 'local',
      'Queue': 'phone',
      'Server': null,
    });
    // A saved board keeps the frames.
    final again = Board.fromJson(board.toJson());
    expect(again.frames.map((f) => f.id), ['phone', 'local']);
    expect(again.cards.firstWhere((c) => c.id == 'Save').frame, 'local');
  });

  test('a diagram without subgraphs has no frames', () {
    final board = mermaidBoard(parseMermaid('flowchart TD\nA & B --> C'));
    expect(board.frames, isEmpty);
    expect(board.edges.map((e) => '${e.from}-${e.to}'), ['A-C', 'B-C']);
  });
}
