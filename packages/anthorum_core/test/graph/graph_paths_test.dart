import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

GraphWays<String> _ways(List<(String, String)> edges) => GraphWays([
  for (final (from, to) in edges) (from: from, to: to, by: '$from-$to'),
]);

List<String> _nodes(List<WayStep<String>>? way) => [
  for (final step in way!) step.to,
];

void main() {
  test('a direct edge wins, in the direction it is walked', () {
    final ways = _ways([('a', 'b'), ('a', 'c'), ('c', 'b')]);
    final there = ways.between('a', 'b')!.single;
    expect(
      (there.from, there.to, there.by, there.forward),
      ('a', 'b', 'a-b', true),
    );
    expect(ways.between('b', 'a')!.single.forward, isFalse);
  });

  test('the same node, no way and a node without edges', () {
    final ways = _ways([('a', 'b'), ('c', 'd'), ('e', 'e')]);
    expect(ways.between('a', 'a'), isEmpty);
    expect(ways.between('a', 'd'), isNull);
    expect(ways.between('a', 'e'), isNull);
    expect(ways.between('a', 'nobody'), isNull);
    expect(ways.closeTo('e'), isEmpty);
  });

  test('a quiet detour beats a busy tag, a small tag does not lose', () {
    List<(String, String)> box(int tagged) => [
      ('boat', '#all'),
      ('harbour', '#all'),
      for (var i = 0; i < tagged; i++) ('page$i', '#all'),
      ('boat', 'rope'),
      ('rope', 'knot'),
      ('knot', 'harbour'),
    ];
    expect(_nodes(_ways(box(2000)).between('boat', 'harbour')), [
      'rope',
      'knot',
      'harbour',
    ]);
    expect(_nodes(_ways(box(3)).between('boat', 'harbour')), [
      '#all',
      'harbour',
    ]);
  });

  test('close but not linked: a rare shared page counts more', () {
    final ways = _ways([
      ('boat', '#all'),
      ('rare', '#rare'),
      ('boat', '#rare'),
      ('rare', '#all'),
      ('common', '#all'),
      for (var i = 0; i < 9; i++) ('page$i', '#all'),
      ('boat', 'linked'),
      ('linked', '#all'),
    ]);
    final close = ways.closeTo('boat', limit: 2, keep: (id) => id[0] != '#');
    expect([for (final c in close) c.id], ['rare', 'common']);
    expect(close.first.shared, ['#rare', '#all']);
  });

  test('a box of 15,000 pages answers without a wait', () {
    final ways = _ways([
      for (var i = 0; i < 85000; i++)
        ('p${i * 7919 % 15000}', 'p${i * 104729 % 14983}'),
    ]);
    final watch = Stopwatch()..start();
    ways.between('p1', 'p14000');
    ways.closeTo('p1');
    printOnFailure('${watch.elapsedMilliseconds} ms');
    expect(watch.elapsedMilliseconds, lessThan(2000));
  });
}
