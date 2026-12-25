import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('prints edge endpoints, label and default style', () {
    final result = diagramEdge(
      BoardEdge(id: 'e1', from: 'a', to: 'b', label: 'uses'),
    );

    expect(result, {
      'from': 'a',
      'to': 'b',
      'label': 'uses',
      'head': 'arrow',
      'tail': 'none',
      'style': 'solid',
    });
  });

  test('prints valid head, tail and style values from extra', () {
    final result = diagramEdge(
      BoardEdge(
        id: 'e1',
        from: 'a',
        to: 'b',
        extra: {'head': 'crow-many', 'tail': 'zero-one', 'style': 'dashed'},
      ),
    );

    expect(result, {
      'from': 'a',
      'to': 'b',
      'label': '',
      'head': 'crow-many',
      'tail': 'zero-one',
      'style': 'dashed',
    });
  });

  test('defaults an invalid head', () {
    final result = diagramEdge(
      BoardEdge(id: 'e1', from: 'a', to: 'b', extra: {'head': 'bogus'}),
    );

    expect(result['head'], 'arrow');
  });

  test('contains exactly the six print edge keys', () {
    final result = diagramEdge(BoardEdge(id: 'e1', from: 'a', to: 'b'));

    expect(result.keys.toSet(), {
      'from',
      'to',
      'label',
      'head',
      'tail',
      'style',
    });
  });
}
