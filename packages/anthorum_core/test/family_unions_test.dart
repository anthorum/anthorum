import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

List<Map<String, Object>> _values(List<FamilyUnion> unions) => [
  for (final union in unions)
    {'id': union.id, 'partners': union.partners, 'children': union.children},
];

void main() {
  test('known spouses and shared child form one union', () {
    final people = <FamilyPerson>[
      (id: 'a', parents: [], spouse: null),
      (id: 'b', parents: [], spouse: 'a'),
      (id: 'c', parents: ['a', 'b'], spouse: null),
    ];

    expect(_values(familyUnions(people)), [
      {
        'id': 'u:a+b',
        'partners': ['a', 'b'],
        'children': ['c'],
      },
    ]);
  });

  test('parent order does not change the union', () {
    final people = <FamilyPerson>[
      (id: 'a', parents: [], spouse: null),
      (id: 'b', parents: [], spouse: null),
      (id: 'c', parents: ['b', 'a'], spouse: null),
    ];

    expect(_values(familyUnions(people)), [
      {
        'id': 'u:a+b',
        'partners': ['a', 'b'],
        'children': ['c'],
      },
    ]);
  });

  test('spouse pair without children forms an empty union', () {
    final people = <FamilyPerson>[
      (id: 'a', parents: [], spouse: null),
      (id: 'b', parents: [], spouse: 'a'),
    ];

    expect(_values(familyUnions(people)), [
      {
        'id': 'u:a+b',
        'partners': ['a', 'b'],
        'children': <String>[],
      },
    ]);
  });

  test('single known parent forms a union', () {
    final people = <FamilyPerson>[
      (id: 'a', parents: [], spouse: null),
      (id: 'd', parents: ['a'], spouse: null),
    ];

    expect(_values(familyUnions(people)), [
      {
        'id': 'u:a',
        'partners': ['a'],
        'children': ['d'],
      },
    ]);
  });

  test('unknown parents are dropped from each parent set', () {
    final people = <FamilyPerson>[
      (id: 'a', parents: [], spouse: null),
      (id: 'b', parents: [], spouse: null),
      (id: 'c', parents: ['a', 'b'], spouse: null),
      (id: 'e', parents: ['a', 'x'], spouse: null),
    ];

    expect(_values(familyUnions(people)), [
      {
        'id': 'u:a',
        'partners': ['a'],
        'children': ['e'],
      },
      {
        'id': 'u:a+b',
        'partners': ['a', 'b'],
        'children': ['c'],
      },
    ]);
  });

  test('shuffling people does not change unions', () {
    final people = <FamilyPerson>[
      (id: 'a', parents: [], spouse: null),
      (id: 'b', parents: [], spouse: 'a'),
      (id: 'c', parents: ['a', 'b'], spouse: null),
      (id: 'd', parents: ['a'], spouse: null),
    ];

    expect(
      _values(familyUnions([people[3], people[1], people[0], people[2]])),
      _values(familyUnions(people)),
    );
  });
}
