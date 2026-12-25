import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef _person(String id, Map<String, Object?> properties) => NoteRef(
  id: id,
  path: 'people/$id.typ',
  title: 'Name $id',
  kind: 'person',
  outgoingLinks: const [],
  properties: properties,
);

void main() {
  group('familyPartnerItem', () {
    test('a bare link is a partnership of unknown status', () {
      expect(familyPartnerItem('[[x|X]]'), ('x', '', null, null));
    });
    test('words after the link give status and years', () {
      expect(familyPartnerItem('[[x|X]] divorced 2015'), (
        'x',
        'divorced',
        null,
        '2015',
      ));
      expect(familyPartnerItem('[[x|X]] married 1998'), (
        'x',
        'married',
        '1998',
        null,
      ));
      expect(familyPartnerItem('[[x|X]] married 1998, divorced 2015'), (
        'x',
        'divorced',
        '1998',
        '2015',
      ));
      expect(familyPartnerItem('[[x|X]] widowed 2020'), (
        'x',
        'widowed',
        null,
        '2020',
      ));
      expect(familyPartnerItem('[[x|X]] partner since 2019'), (
        'x',
        'partner',
        '2019',
        null,
      ));
      expect(familyPartnerItem('[[x|X]] (ex)'), ('x', 'divorced', null, null));
    });
    test('a dictionary item', () {
      expect(
        familyPartnerItem({
          'person': '[[x|X]]',
          'status': 'Divorced',
          'from': '1998-06-01',
          'to': 2015,
        }),
        ('x', 'divorced', '1998-06-01', '2015'),
      );
    });
    test('no link, no partnership', () {
      expect(familyPartnerItem('divorced 2015'), isNull);
    });
  });

  test('second marriage, a child from each, and an adopted child', () {
    final notes = [
      _person('dad', {
        'partners': [
          '[[mum1|M1]] married 1990, divorced 2000',
          '[[mum2|M2]] married 2003',
        ],
      }),
      _person('mum1', {}),
      _person('mum2', {'spouse': '[[dad|D]]'}),
      _person('a', {'parents': '[[dad|D]], [[mum1|M1]]'}),
      _person('b', {'parents': '[[dad|D]], [[mum2|M2]]'}),
      _person('c', {'adoptive_parents': '[[dad|D]], [[mum2|M2]]'}),
      _person('stranger', {}),
    ];
    final data = familyOf('a', notes);
    expect(data.people.map((p) => p.id), [
      'a',
      'b',
      'c',
      'dad',
      'mum1',
      'mum2',
    ]);
    expect(data.titles['dad'], 'Name dad');
    expect(data.extras.adoptiveParents, {
      'c': ['dad', 'mum2'],
    });

    final unions = {
      for (final u in familyUnions(data.people, extras: data.extras)) u.id: u,
    };
    expect(unions['u:dad+mum1']!.status, 'divorced');
    expect(unions['u:dad+mum1']!.children, ['a']);
    expect(unions['u:dad+mum2']!.status, 'married');
    expect(unions['u:dad+mum2']!.children, ['b']);
    expect(unions['u:dad+mum2']!.adopted, ['c']);

    final board = familyBoard(
      data.people,
      titleOf: (id) => id,
      extras: data.extras,
    );
    final cards = {for (final c in board.cards) c.id: c};
    // Dad between his two wives; each wife's children under her couple.
    final xs = [cards['mum1']!.x, cards['dad']!.x, cards['mum2']!.x];
    expect(xs[1], greaterThan(xs[0] < xs[2] ? xs[0] : xs[2]));
    expect(xs[1], lessThan(xs[0] > xs[2] ? xs[0] : xs[2]));
    final edges = {for (final e in board.edges) e.id: e};
    expect(edges['e:u:dad+mum1']!.extra['style'], 'dashed');
    expect(edges['e:u:dad+mum1']!.label, '1990–2000');
    expect(edges['e:u:dad+mum2']!.extra['style'], isNull);
    expect(edges['e:u:dad+mum2']!.label, 'm. 2003');
    expect(edges['e:u:dad+mum2>c']!.extra['style'], 'dashed');
    expect(edges['e:u:dad+mum2>b']!.extra['style'], isNull);
  });

  test('a partner with only an older spouse field keeps working', () {
    final data = familyOf('k', [
      _person('p', {'spouse': '[[q|Q]]'}),
      _person('q', {}),
      _person('k', {
        'parents': ['[[p|P]]', '[[q|Q]]'],
      }),
    ]);
    expect(data.people.map((p) => p.id), ['k', 'p', 'q']);
    expect(data.extras.partnerships, isEmpty);
    final u = familyUnions(data.people, extras: data.extras).single;
    expect(u.status, 'married');
    expect(u.children, ['k']);
  });

  test('several partners in one string', () {
    final data = familyOf('p', [
      _person('p', {'partners': '[[a|A]] divorced 2001, [[b|B]] married 2004'}),
      _person('a', {}),
      _person('b', {}),
    ]);
    expect(data.extras.partnerships.map((x) => (x.b, x.status, x.from, x.to)), [
      ('p', 'divorced', null, '2001'),
      ('p', 'married', '2004', null),
    ]);
  });

  // Regression: 0.38.3 read `spouse` with slotValues (bare ids and names
  // too); 0.38.4 read only `[[id…]]` links, so a spouse written as a bare
  // value or as `[[Title]]` showed in the People chip but not in the tree.
  group('spouse written on the other page, any link form', () {
    NoteRef named(
      String id,
      String title,
      Map<String, Object?> properties, {
      List<String> aliases = const [],
    }) => NoteRef(
      id: id,
      path: 'people/$id.typ',
      title: title,
      kind: 'person',
      outgoingLinks: const [],
      properties: properties,
      aliases: aliases,
    );
    for (final (label, value) in [
      ('a bare id', 'john-roe'),
      ('a link to the id', '[[john-roe|John Roe]]'),
      ('a link to the title', '[[John Roe]]'),
      ('a bare title', 'John Roe'),
      ('the title in other case', 'john roe'),
      ('an alias', '[[Johnny]]'),
      ('a one-item list', ['[[John Roe]]']),
    ]) {
      test(label, () {
        final data = familyOf('john-roe', [
          named('john-roe', 'John Roe', {}, aliases: ['Johnny']),
          named('jane-roe', 'Jane Roe', {'spouse': value}),
        ]);
        expect(data.people.map((p) => p.id), ['jane-roe', 'john-roe']);
        expect(
          data.people.firstWhere((p) => p.id == 'jane-roe').spouse,
          'john-roe',
        );
        expect(
          familyUnions(data.people, extras: data.extras).single.status,
          'married',
        );
      });
    }

    test('Logseq import: bare lsq ids in spouse, a tuple of parent ids', () {
      // As a Logseq import writes them: `spouse: "lsq-…"`,
      // `parents: ("family-…", "family-…",)`.
      final data = familyOf('lsq-00000000000000aa', [
        named('lsq-00000000000000aa', 'Ivan Petrov', {
          'spouse': 'lsq-00000000000000bb',
          'parents': ['family-ivan-father', 'family-ivan-mother'],
          'import_format': 'logseq',
        }),
        named('lsq-00000000000000bb', 'Olga Petrova', {
          'spouse': 'lsq-00000000000000aa',
          'parents': ['family-olga-father', 'family-olga-mother'],
        }),
        named('family-ivan-father', 'Pyotr Petrov', {}),
        named('family-ivan-mother', 'Anna Petrova', {}),
        named('family-olga-father', 'Sergei Smirnov', {}),
        named('family-olga-mother', 'Maria Smirnova', {}),
      ]);
      expect(data.people, hasLength(6));
      final ivan = data.people.firstWhere(
        (p) => p.id == 'lsq-00000000000000aa',
      );
      expect(ivan.spouse, 'lsq-00000000000000bb');
      expect(ivan.parents, ['family-ivan-father', 'family-ivan-mother']);
    });

    test('parents by title, partners by bare name', () {
      final data = familyOf('kid', [
        named('kid', 'Kid Roe', {'parents': 'John Roe, Jane Roe'}),
        named('john-roe', 'John Roe', {'partners': 'Ann Poe, divorced 2010'}),
        named('jane-roe', 'Jane Roe', {}),
        named('ann-poe', 'Ann Poe', {}),
      ]);
      expect(data.people.map((p) => p.id), [
        'ann-poe',
        'jane-roe',
        'john-roe',
        'kid',
      ]);
      expect(data.extras.partnerships.map((x) => (x.a, x.b, x.status, x.to)), [
        ('ann-poe', 'john-roe', 'divorced', '2010'),
      ]);
    });

    test('a name two people share links neither', () {
      final data = familyOf('a', [
        named('a', 'Alex', {'spouse': 'Sam'}),
        named('s1', 'Sam', {}),
        named('s2', 'Sam', {}),
      ]);
      expect(data.people.map((p) => p.id), ['a']);
    });

    test('Logseq relation lines: in relation with + relation to me', () {
      final data = familyOf('john-roe', [
        named('john-roe', 'John Roe', {
          'relation_to_me': 'husband',
          'in_relation_with': 'Jane Roe',
        }),
        named('jane-roe', 'Jane Roe', {}),
      ]);
      expect(data.people.map((p) => p.id), ['jane-roe', 'john-roe']);
      expect(data.extras.partnerships.map((x) => (x.a, x.b, x.status)), [
        ('jane-roe', 'john-roe', 'married'),
      ]);
    });
  });

  test('labels', () {
    expect(partnershipLabel('married', '1998-05-02', null), 'm. 1998');
    expect(partnershipLabel('divorced', null, '2015'), 'div. 2015');
    expect(partnershipLabel('divorced', '1998', '2015'), '1998–2015');
    expect(partnershipLabel('widowed', null, '2020'), 'wid. 2020');
    expect(partnershipLabel('', null, null), '');
  });
}
