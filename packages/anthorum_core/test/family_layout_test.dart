import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

double _row(Map<String, TreePosition> p, String id) => p[id]!.y;
double _left(Map<String, TreePosition> p, String id) => p[id]!.x;
double _centre(Map<String, TreePosition> p, String id) =>
    p[id]!.x + familyCardWidth / 2;

/// Made-up three-family tree like the one on the phone: the Smiths' son Tom
/// married Ann, whose mother Rose has a grandmother (May) in the tree, so
/// Ann's side is one generation deeper; Tom's sister Kate had Lily with her
/// ex-husband Max (no spouse link, only the shared child); Ann's uncle Paul
/// and his wife Iris have two sons.
final List<FamilyPerson> _tree = [
  (id: 'may', parents: [], spouse: null),
  (id: 'rose', parents: ['may'], spouse: 'bob'),
  (id: 'bob', parents: [], spouse: 'rose'),
  (id: 'paul', parents: ['may'], spouse: 'iris'),
  (id: 'iris', parents: [], spouse: 'paul'),
  (id: 'john', parents: [], spouse: 'jane'),
  (id: 'jane', parents: [], spouse: 'john'),
  (id: 'ann', parents: ['rose', 'bob'], spouse: 'tom'),
  (id: 'tom', parents: ['john', 'jane'], spouse: 'ann'),
  (id: 'kate', parents: ['john', 'jane'], spouse: null),
  (id: 'max', parents: [], spouse: null),
  (id: 'lily', parents: ['kate', 'max'], spouse: null),
  (id: 'sam', parents: ['paul', 'iris'], spouse: null),
  (id: 'gus', parents: ['paul', 'iris'], spouse: null),
];

void main() {
  test('returns an empty map for no people', () {
    expect(layoutFamily([]), isEmpty);
  });

  test('ignores unknown parents', () {
    final p = layoutFamily([
      (id: 'a', parents: ['missing'], spouse: null),
    ]);
    expect(p.keys, ['a']);
    expect(p['a']!.y, 32);
  });

  test('children sit one row below their parents, centred under them', () {
    final p = layoutFamily([
      (id: 'a', parents: <String>[], spouse: null),
      (id: 'b', parents: ['a'], spouse: null),
      (id: 'c', parents: ['a'], spouse: null),
    ]);
    expect(_row(p, 'b'), _row(p, 'a') + familyCardHeight + familyRowGap);
    expect(_row(p, 'c'), _row(p, 'b'));
    expect(_left(p, 'c') - _left(p, 'b'), familyCardWidth + familySiblingGap);
    expect(_centre(p, 'a'), (_centre(p, 'b') + _centre(p, 'c')) / 2);
  });

  test('generations: spouses, in-laws and an ex share a row', () {
    final g = familyGenerations(_tree);
    expect(g['may'], 0);
    for (final id in ['rose', 'bob', 'paul', 'iris', 'john', 'jane']) {
      expect(g[id], 1, reason: id);
    }
    // Tom and his sister on Ann's row, with Kate's ex who has no parents.
    for (final id in ['ann', 'tom', 'kate', 'max', 'sam', 'gus']) {
      expect(g[id], 2, reason: id);
    }
    expect(g['lily'], 3);
  });

  test('couples sit side by side and siblings next to each other', () {
    final p = layoutFamily(_tree);
    bool adjacent(String a, String b, double gap) =>
        (_left(p, a) - _left(p, b)).abs() == familyCardWidth + gap &&
        _row(p, a) == _row(p, b);
    for (final (a, b) in [
      ('rose', 'bob'),
      ('paul', 'iris'),
      ('john', 'jane'),
      ('ann', 'tom'),
      ('kate', 'max'),
    ]) {
      expect(adjacent(a, b, familyPartnerGap), isTrue, reason: '$a+$b');
    }
    expect(adjacent('sam', 'gus', familySiblingGap), isTrue);
    // Tom next to his sister, Rose next to her brother Paul.
    expect(adjacent('tom', 'kate', familySiblingGap), isTrue);
    final rose = _left(p, 'rose'),
        paul = _left(p, 'paul'),
        bob = _left(p, 'bob');
    expect((rose - paul).abs(), lessThan((bob - paul).abs()));
  });

  test('no two cards overlap', () {
    final p = layoutFamily(_tree);
    final ids = p.keys.toList();
    for (var i = 0; i < ids.length; i++) {
      for (var j = i + 1; j < ids.length; j++) {
        final a = p[ids[i]]!, b = p[ids[j]]!;
        if (a.y != b.y) continue;
        expect(
          (a.x - b.x).abs(),
          greaterThanOrEqualTo(familyCardWidth + familySiblingGap),
          reason: '${ids[i]} ${ids[j]}',
        );
      }
    }
  });

  test('same people in a different order produce equal positions', () {
    Map<String, (double, double)> xy(List<FamilyPerson> people) => {
      for (final e in layoutFamily(people).entries)
        e.key: (e.value.x, e.value.y),
    };
    expect(xy(_tree.reversed.toList()), xy(_tree));
  });
}
