import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

const _fixture = '''
mindmap
  root((Garden))
    Plants
      [Herbs]
      (Trees)::icon(fa fa-tree)
        Oak
    Tools:::big
      Spade
    Soil
''';

void main() {
  test('parses depth, shapes and ignores icons and classes', () {
    final d = parseMermaid(_fixture);
    expect(d.kind, 'mindmap');
    expect(
      d.nodes.map((n) => [n.label, n.shape]).toList(),
      [
        ['Garden', 'circle'],
        ['Plants', 'rect'],
        ['Herbs', 'rect'],
        ['Trees', 'round'],
        ['Oak', 'rect'],
        ['Tools', 'rect'],
        ['Spade', 'rect'],
        ['Soil', 'rect'],
      ],
    );
    String label(String id) => d.nodes.firstWhere((n) => n.id == id).label;
    expect(
      d.edges.map((e) => [label(e.from), label(e.to), e.head]).toList(),
      [
        ['Garden', 'Plants', 'none'],
        ['Plants', 'Herbs', 'none'],
        ['Plants', 'Trees', 'none'],
        ['Trees', 'Oak', 'none'],
        ['Garden', 'Tools', 'none'],
        ['Tools', 'Spade', 'none'],
        ['Garden', 'Soil', 'none'],
      ],
    );
  });

  test('duplicate labels stay separate nodes', () {
    final d = parseMermaid('mindmap\n  a\n    x\n    x\n    y');
    expect(d.nodes.length, 4);
    expect(d.nodes.map((n) => n.id).toSet().length, 4);
  });

  test('a second top-level line attaches to the first root', () {
    final d = parseMermaid('mindmap\n  a\n  b');
    expect(d.edges.length, 1);
  });

  test('mermaidBoard lays the tree out without overlap', () {
    final board = mermaidBoard(parseMermaid(_fixture));
    expect(board.cards.length, 8);
    expect(board.edges.length, 7);
    for (var i = 0; i < board.cards.length; i++) {
      for (var j = i + 1; j < board.cards.length; j++) {
        final a = board.cards[i], b = board.cards[j];
        final apart = a.x + a.w <= b.x || b.x + b.w <= a.x || a.y + a.h <= b.y || b.y + b.h <= a.y;
        expect(apart, isTrue, reason: '${a.id} overlaps ${b.id}');
      }
    }
  });
}
