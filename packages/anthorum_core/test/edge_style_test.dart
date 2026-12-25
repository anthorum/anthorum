import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('uses defaults for an edge without extra fields', () {
    final edge = BoardEdge(id: 'e1', from: 'a', to: 'b');

    expect(edgeStyleOf(edge), (head: 'arrow', tail: 'none', style: 'solid'));
  });

  test('reads valid head, tail and style values', () {
    final edge = BoardEdge(
      id: 'e1',
      from: 'a',
      to: 'b',
      extra: {'head': 'crow-many', 'tail': 'inherit', 'style': 'dashed'},
    );

    expect(edgeStyleOf(edge), (
      head: 'crow-many',
      tail: 'inherit',
      style: 'dashed',
    ));
  });

  test('uses defaults for unknown and non-string values', () {
    final edge = BoardEdge(
      id: 'e1',
      from: 'a',
      to: 'b',
      extra: {'head': 'bogus', 'tail': 5, 'style': null},
    );

    expect(edgeStyleOf(edge), (head: 'arrow', tail: 'none', style: 'solid'));
  });

  test('reads a valid head while defaulting omitted fields', () {
    final edge = BoardEdge(
      id: 'e1',
      from: 'a',
      to: 'b',
      extra: {'head': 'none'},
    );

    expect(edgeStyleOf(edge), (head: 'none', tail: 'none', style: 'solid'));
  });

  test('reads style and ignores unrelated extra fields', () {
    final edge = BoardEdge(
      id: 'e1',
      from: 'a',
      to: 'b',
      extra: {'style': 'dotted', 'other': 1},
    );

    expect(edgeStyleOf(edge), (head: 'arrow', tail: 'none', style: 'dotted'));
  });
}
