import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('places partners next to each other within their generation', () {
    final p = layoutFamily([
      (id: 'a', parents: <String>[], spouse: 'c'),
      (id: 'b', parents: <String>[], spouse: null),
      (id: 'c', parents: <String>[], spouse: null),
      (id: 'd', parents: <String>[], spouse: null),
    ]);
    expect((p['a']!.x - p['c']!.x).abs(), familyCardWidth + familyPartnerGap);
    expect({p['a']!.y, p['b']!.y, p['c']!.y, p['d']!.y}, hasLength(1));
  });

  test('a partner without parents joins the other partner\'s row', () {
    final p = layoutFamily([
      (id: 'a', parents: <String>[], spouse: 'b'),
      (id: 'b', parents: ['x'], spouse: null),
      (id: 'x', parents: <String>[], spouse: null),
    ]);
    expect(p['a']!.y, p['b']!.y);
    expect(p['b']!.y, greaterThan(p['x']!.y));
    expect((p['a']!.x - p['b']!.x).abs(), familyCardWidth + familyPartnerGap);
  });

  test('an ex-partner (shared child, no spouse link) is a couple too', () {
    final p = layoutFamily([
      (id: 'gp', parents: <String>[], spouse: null),
      (id: 'mum', parents: ['gp'], spouse: null),
      (id: 'ex', parents: <String>[], spouse: null),
      (id: 'kid', parents: ['mum', 'ex'], spouse: null),
    ]);
    expect(p['ex']!.y, p['mum']!.y);
    expect(
      (p['ex']!.x - p['mum']!.x).abs(),
      familyCardWidth + familyPartnerGap,
    );
  });

  test('people without a union keep id order', () {
    final p = layoutFamily([
      (id: 'c', parents: <String>[], spouse: null),
      (id: 'a', parents: <String>[], spouse: null),
      (id: 'b', parents: <String>[], spouse: null),
    ]);
    expect(p['a']!.x, lessThan(p['b']!.x));
    expect(p['b']!.x, lessThan(p['c']!.x));
  });
}
