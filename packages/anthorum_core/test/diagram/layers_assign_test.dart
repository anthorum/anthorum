import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/timing.dart';

void main() {
  test('assigns layers along a chain', () {
    expect(assignLayers(['a', 'b', 'c'], [('a', 'b'), ('b', 'c')]), {
      'a': 0,
      'b': 1,
      'c': 2,
    });
  });

  test('uses the longest path when paths merge', () {
    expect(
      assignLayers(
        ['a', 'b', 'c', 'd'],
        [('a', 'b'), ('a', 'c'), ('b', 'd'), ('c', 'd'), ('a', 'd')],
      ),
      {'a': 0, 'b': 1, 'c': 1, 'd': 2},
    );
  });

  test('assigns zero to every node without edges', () {
    expect(assignLayers(['b', 'a', 'c'], []), {'a': 0, 'b': 0, 'c': 0});
  });

  test('ignores edges with unknown ids and self-links', () {
    expect(assignLayers(['a'], [('a', 'zz'), ('a', 'a')]), {'a': 0});
  });

  test('drops a back edge to terminate a cycle', () {
    expect(assignLayers(['a', 'b'], [('a', 'b'), ('b', 'a')]), {
      'a': 0,
      'b': 1,
    });
  });

  test('is independent of id and edge order', () {
    final first = assignLayers(
      ['a', 'b', 'c', 'd'],
      [('a', 'b'), ('a', 'c'), ('b', 'd'), ('c', 'd'), ('a', 'd')],
    );
    final shuffled = assignLayers(
      ['d', 'c', 'b', 'a'],
      [('a', 'd'), ('c', 'd'), ('b', 'd'), ('a', 'c'), ('a', 'b')],
    );
    expect(shuffled, first);
  });

  test('finishes a 2,000-node chain in under one second', () {
    final ids = List.generate(2000, (index) => 'n$index');
    final edges = List.generate(
      1999,
      (index) => ('n$index', 'n${index + 1}'),
    );
    final stopwatch = Stopwatch()..start();
    final layers = assignLayers(ids, edges);
    stopwatch.stop();

    expect(stopwatch.elapsed, lessThan(timeLimit(const Duration(seconds: 1))));
    expect(layers.length, 2000);
    expect(layers['n0'], 0);
    expect(layers['n1999'], 1999);
  });
}
