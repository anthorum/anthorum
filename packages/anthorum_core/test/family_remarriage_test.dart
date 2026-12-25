import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

// The largest tree needs about 0.4 s on a laptop, and once 1.01 s on a busy CI
// machine. The limit only catches work that never ends or grows without bound.
const _limit = Duration(seconds: 10);

void main() {
  test('shared parent sits between partners in one generation', () {
    final people = [
      (id: 'a', parents: <String>[], spouse: null),
      (id: 'b', parents: <String>[], spouse: null),
      (id: 'c', parents: <String>[], spouse: null),
      (id: 'x', parents: ['a', 'b'], spouse: null),
      (id: 'y', parents: ['b', 'c'], spouse: null),
    ];

    final positions = layoutFamily(people);
    expect(positions.keys, containsAll(['a', 'b', 'c', 'x', 'y']));
    expect(positions['a']!.y, positions['b']!.y);
    expect(positions['b']!.y, positions['c']!.y);
    expect(positions['a']!.x, lessThan(positions['b']!.x));
    expect(positions['b']!.x, lessThan(positions['c']!.x));
  });

  test('a shared partner sits between both partners whatever the ids', () {
    final people = [
      (id: 'a', parents: <String>[], spouse: null),
      (id: 'm', parents: <String>[], spouse: null),
      (id: 'z', parents: <String>[], spouse: null),
      (id: 'x', parents: ['a', 'z'], spouse: null),
      (id: 'y', parents: ['m', 'z'], spouse: null),
    ];

    final positions = layoutFamily(people);
    // z has two partners: it sits between them.
    final xs = [positions['a']!.x, positions['m']!.x]..sort();
    expect(positions['z']!.x, greaterThan(xs.first));
    expect(positions['z']!.x, lessThan(xs.last));
  });

  test('parent cycle returns all positions in time', () {
    final people = [
      (id: 'p', parents: ['q'], spouse: null),
      (id: 'q', parents: ['p'], spouse: null),
    ];
    final watch = Stopwatch()..start();
    final positions = layoutFamily(people);
    watch.stop();

    expect(watch.elapsed, lessThan(_limit));
    expect(positions.keys, containsAll(['p', 'q']));
  });

  test('self-parent and unknown spouse return positions', () {
    final people = [
      (id: 'self', parents: ['self'], spouse: null),
      (id: 'unknown-spouse', parents: <String>[], spouse: 'missing'),
    ];
    final watch = Stopwatch()..start();
    final positions = layoutFamily(people);
    watch.stop();

    expect(watch.elapsed, lessThan(_limit));
    expect(positions.keys, containsAll(['self', 'unknown-spouse']));
  });

  test('three-union chain keeps extra partners in id order', () {
    final people = [
      (id: 'm', parents: <String>[], spouse: null),
      (id: 'z', parents: <String>[], spouse: null),
      (id: 'a', parents: <String>[], spouse: null),
      (id: 'c', parents: <String>[], spouse: null),
      (id: 'x', parents: ['m', 'z'], spouse: null),
      (id: 'y', parents: ['a', 'm'], spouse: null),
      (id: 'w', parents: ['c', 'm'], spouse: null),
    ];
    final watch = Stopwatch()..start();
    final positions = layoutFamily(people);
    watch.stop();

    expect(watch.elapsed, lessThan(_limit));
    expect(positions.keys, containsAll(['m', 'z', 'a', 'c', 'x', 'y', 'w']));
    expect(positions['a']!.x, lessThan(positions['c']!.x));
    expect(positions['c']!.x, lessThan(positions['z']!.x));
  });

  test('500-person parent chain finishes with distinct positions', () {
    final people = [
      for (var i = 0; i < 500; i++)
        (
          id: 'p${i.toString().padLeft(3, '0')}',
          parents: <String>[
            if (i >= 1) 'p${(i - 1).toString().padLeft(3, '0')}',
            if (i >= 2) 'p${(i - 2).toString().padLeft(3, '0')}',
          ],
          spouse: null,
        ),
    ];
    final watch = Stopwatch()..start();
    final positions = layoutFamily(people);
    watch.stop();

    expect(watch.elapsed, lessThan(_limit));
    expect(positions, hasLength(500));
    expect(positions.values.toSet(), hasLength(500));
  });
}
