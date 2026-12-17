import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('sets head and preserves the other edge fields', () {
    final edge = BoardEdge(
      id: 'e1',
      from: 'a',
      to: 'b',
      label: 'x',
      extra: {'keep': 1},
    );

    final copy = edgeWithStyle(edge, head: 'crow-many');

    expect(copy.extra, {'keep': 1, 'head': 'crow-many'});
    expect(copy.label, 'x');
    expect([copy.id, copy.from, copy.to], ['e1', 'a', 'b']);
  });

  test('sets head, tail and style and reads the values back', () {
    final edge = BoardEdge(id: 'e1', from: 'a', to: 'b');

    final copy = edgeWithStyle(
      edge,
      head: 'arrow',
      tail: 'inherit',
      style: 'dashed',
    );

    expect(copy.extra, {'head': 'arrow', 'tail': 'inherit', 'style': 'dashed'});
    expect(edgeStyleOf(copy), (head: 'arrow', tail: 'inherit', style: 'dashed'));
  });

  test('null arguments leave the edge JSON unchanged', () {
    final edge = BoardEdge(
      id: 'e1',
      from: 'a',
      to: 'b',
      label: 'x',
      extra: {'keep': 1, 'head': 'open'},
    );

    expect(edgeWithStyle(edge).toJson(), edge.toJson());
  });

  test('rejects an invalid head', () {
    final edge = BoardEdge(id: 'e1', from: 'a', to: 'b');

    expect(() => edgeWithStyle(edge, head: 'bogus'), throwsArgumentError);
  });

  test('rejects an invalid style', () {
    final edge = BoardEdge(id: 'e1', from: 'a', to: 'b');

    expect(() => edgeWithStyle(edge, style: 'wavy'), throwsArgumentError);
  });

  test('round trips head, tail, style and unrelated extra fields', () {
    final edge = BoardEdge(
      id: 'e1',
      from: 'a',
      to: 'b',
      extra: {'keep': 1},
    );
    final copy = edgeWithStyle(
      edge,
      head: 'arrow',
      tail: 'inherit',
      style: 'dashed',
    );

    final roundTrip = BoardEdge.fromJson(copy.toJson());

    expect(roundTrip.extra, {
      'keep': 1,
      'head': 'arrow',
      'tail': 'inherit',
      'style': 'dashed',
    });
    expect(roundTrip.toJson(), copy.toJson());
  });
}
