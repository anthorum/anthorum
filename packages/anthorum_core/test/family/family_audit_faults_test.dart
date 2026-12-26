import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

FamilyTreeData _data({
  Map<String, List<String>> adoptive = const {},
  Map<String, List<FamilyName>> names = const {},
  Map<String, String> born = const {},
}) => (
  people: [
    (id: 'kid', parents: ['ben', 'bea'], spouse: null),
    (id: 'ben', parents: <String>[], spouse: null),
    (id: 'bea', parents: <String>[], spouse: null),
    (id: 'ada', parents: <String>[], spouse: null),
  ],
  extras: FamilyExtras(adoptiveParents: adoptive),
  titles: const {},
  born: born,
  unsure: const {},
  names: names,
  sexes: const {},
  died: const {},
  adopted: const {},
);

void main() {
  test('birth and adoptive parents are not partners of each other', () {
    final data = _data(
      adoptive: {
        'kid': ['ada'],
      },
    );
    expect(familyPath(data, 'ben', 'ada').map((s) => s.relation), [
      'child',
      'parent',
    ]);
    expect(familyPath(data, 'ben', 'bea').single.relation, 'partner');
  });

  test('dated names sort by year, not as text', () {
    final names = familyNames([
      'Nora Moss, married 2000',
      {'name': 'Nora Reed', 'kind': 'married', 'from': 'c. 1980'},
    ]);
    expect(names.map((n) => n.name), ['Nora Reed', 'Nora Moss']);
  });

  test('a life line never goes backwards', () {
    final lines = familyLifeLines(
      _data(
        born: {'kid': '1950'},
        names: {
          'kid': [
            (name: 'B', kind: FamilyNameKind.married, from: '2000'),
            (name: 'C', kind: FamilyNameKind.changed, from: '1980'),
          ],
        },
      ),
      today: 2020,
    );
    final segments = lines.rows.singleWhere((r) => r.id == 'kid').segments;
    for (var i = 1; i < segments.length; i++) {
      expect(segments[i].from, segments[i - 1].to);
    }
  });
}
