import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  const ids = ['a', 'b', 'c'];
  const edges = [('a', 'b'), ('a', 'c')];
  const sizes = {'a': (100.0, 40.0), 'b': (100.0, 40.0), 'c': (100.0, 40.0)};

  test('vertical layout positions and centers layers', () {
    final positions = layoutLayers(ids, edges, sizes);

    expect(positions.keys.toSet(), {'a', 'b', 'c'});
    expect((positions['a']!.x, positions['a']!.y), (112.0, 32.0));
    expect((positions['b']!.x, positions['b']!.y), (32.0, 152.0));
    expect((positions['c']!.x, positions['c']!.y), (192.0, 152.0));
  });

  test('horizontal layout swaps the axes', () {
    final positions = layoutLayers(ids, edges, sizes, horizontal: true);

    expect(
      (positions['a']!.x, positions['a']!.y),
      (32.0, 82.0),
    ); // centered on b and c
    expect((positions['b']!.x, positions['b']!.y), (212.0, 32.0));
    expect((positions['c']!.x, positions['c']!.y), (212.0, 132.0));
  });

  test('30 layered nodes do not overlap', () {
    final ids = List.generate(30, (i) => 'n$i');
    final edges = <(String, String)>[];
    for (var i = 0; i < ids.length; i++) {
      for (final child in [i * 2 + 1, i * 2 + 2]) {
        if (child < ids.length) edges.add((ids[i], ids[child]));
      }
    }
    final sizes = {for (final id in ids) id: (120.0, 50.0)};
    final positions = layoutLayers(ids, edges, sizes);

    expect(positions.keys.toSet(), ids.toSet());
    for (var i = 0; i < ids.length; i++) {
      final a = positions[ids[i]]!;
      for (var j = i + 1; j < ids.length; j++) {
        final b = positions[ids[j]]!;
        final intersects =
            a.x < b.x + 120 &&
            b.x < a.x + 120 &&
            a.y < b.y + 50 &&
            b.y < a.y + 50;
        expect(intersects, isFalse, reason: '${ids[i]} overlaps ${ids[j]}');
      }
    }
  });

  test('unknown sizes use the default dimensions', () {
    final positions = layoutLayers(['solo'], [], {});

    expect(positions.keys, ['solo']);
    expect((positions['solo']!.x, positions['solo']!.y), (32.0, 32.0));
  });

  test('cycle terminates and positions every id', () {
    final positions = layoutLayers(['a', 'b'], [('a', 'b'), ('b', 'a')], {});

    expect(positions.keys.toSet(), {'a', 'b'});
  });

  test('same input twice gives equal position maps', () {
    final first = layoutLayers(ids, edges, sizes);
    final second = layoutLayers(ids, edges, sizes);

    expect(first.keys.toSet(), second.keys.toSet());
    for (final id in ids) {
      expect((first[id]!.x, first[id]!.y), (second[id]!.x, second[id]!.y));
    }
  });

  test('empty ids returns an empty map', () {
    expect(layoutLayers([], [], {}), isEmpty);
  });

  test('a wide layer wraps into rows of maxPerLayer (W64.38f)', () {
    final many = [for (var i = 0; i < 30; i++) 'r$i'];
    final positions = layoutLayers(many, [], {});
    final rows = positions.values.map((p) => p.y).toSet();
    expect(rows, hasLength(3));
    expect(positions, hasLength(30));
  });
}
