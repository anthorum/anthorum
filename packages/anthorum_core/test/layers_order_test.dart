import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('orders nodes by barycenter within later layers', () {
    expect(
      orderLayers(
        {'a': 0, 'b': 0, 'c': 1, 'd': 1},
        [('b', 'c'), ('a', 'd')],
      ),
      [
        ['a', 'b'],
        ['d', 'c'],
      ],
    );
  });

  test('sorts nodes without predecessors by id', () {
    expect(orderLayers({'a': 0, 'b': 1, 'c': 1}, []), [
      ['a'],
      ['b', 'c'],
    ]);
  });

  test('keeps empty layers', () {
    expect(orderLayers({'a': 0, 'c': 2}, []), [
      ['a'],
      [],
      ['c'],
    ]);
  });

  test('ignores edges naming unknown ids', () {
    expect(
      orderLayers({'a': 0, 'b': 1}, [('missing', 'b'), ('a', 'missing')]),
      [
        ['a'],
        ['b'],
      ],
    );
  });

  test('edge order does not affect the result', () {
    final layers = {'a': 0, 'b': 0, 'c': 1, 'd': 1};
    expect(
      orderLayers(layers, [('b', 'c'), ('a', 'd')]),
      orderLayers(layers, [('a', 'd'), ('b', 'c')]),
    );
  });
}
