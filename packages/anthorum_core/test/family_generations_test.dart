import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('uses the longest parent chain', () {
    final people = [
      (id: 'a', parents: <String>[], spouse: null),
      (id: 'b', parents: ['a'], spouse: null),
      (id: 'c', parents: ['a', 'b'], spouse: null),
    ];

    expect(familyGenerations(people), {'a': 0, 'b': 1, 'c': 2});
  });

  test('moves spouses to the larger generation', () {
    final people = [
      (id: 'a', parents: <String>[], spouse: 'b'),
      (id: 'b', parents: ['x'], spouse: null),
      (id: 'x', parents: <String>[], spouse: null),
    ];

    expect(familyGenerations(people), {'x': 0, 'b': 1, 'a': 1});
  });

  test('ignores unknown parent ids', () {
    expect(
      familyGenerations([
        (id: 'a', parents: ['zz'], spouse: null),
      ]),
      {'a': 0},
    );
  });

  test('ignores a self-parent link', () {
    expect(
      familyGenerations([
        (id: 'a', parents: ['a'], spouse: null),
      ]),
      {'a': 0},
    );
  });

  test('drops a parent on the current DFS stack', () {
    final people = [
      (id: 'a', parents: ['b'], spouse: null),
      (id: 'b', parents: ['a'], spouse: null),
    ];

    expect(familyGenerations(people), {'a': 1, 'b': 0});
  });

  test('is independent of people order', () {
    final people = [
      (id: 'a', parents: <String>[], spouse: null),
      (id: 'b', parents: ['a'], spouse: null),
      (id: 'c', parents: ['a', 'b'], spouse: null),
    ];

    expect(
      familyGenerations([people[2], people[0], people[1]]),
      familyGenerations(people),
    );
  });

  test('finishes a 1,000 person chain under one second', () {
    final people = List.generate(
      1000,
      (i) => (
        id: 'p${i.toString().padLeft(4, '0')}',
        parents: i == 0
            ? <String>[]
            : ['p${(i - 1).toString().padLeft(4, '0')}'],
        spouse: null,
      ),
    );
    final stopwatch = Stopwatch()..start();

    final generations = familyGenerations(people);

    stopwatch.stop();
    expect(generations['p0999'], 999);
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 1)));
  });
}
