import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart';

// A made-up family over four generations (no real people):
//
//   gpa-smith + gma-smith      gpa-jones + gma-jones
//          |                          |
//   +------+------+            +------+------+
//   |             |            |             |
// uncle-ann   dad-smith  +  mum-jones     aunt-kay + aunt-husband
//   |                |                         |
// cousin-cid   +-----+-----+                cousin-dee
//              |           |
//        me-smith + wife  sis-smith
//              |
//         kid-smith + kid-partner
//              |
//         grandkid-smith
NoteRef _person(
  String id,
  String title,
  Map<String, Object?> properties, {
  List<String> tags = const [],
}) => NoteRef(
  id: id,
  path: 'people/$id.typ',
  title: title,
  kind: 'person',
  outgoingLinks: const [],
  tags: tags,
  properties: properties,
);

final _notes = [
  _person('gpa-smith', 'Smith George', {
    'spouse': '[[gma-smith]]',
    'born': '1900',
  }),
  _person('gma-smith', 'Smith Grace', {'born': '1903-02-01'}),
  _person('gpa-jones', 'Jones Henry', {
    'spouse': '[[gma-jones]]',
    'born': '1898',
  }),
  _person('gma-jones', 'Jones Ida', {}),
  _person('uncle-ann', 'Smith Ann', {
    'parents': '[[gpa-smith]], [[gma-smith]]',
    'born': '1925',
  }),
  _person('dad-smith', 'Smith Bob', {
    'parents': '[[gpa-smith]], [[gma-smith]]',
    'spouse': '[[mum-jones]]',
    'born': '1930',
  }),
  _person('mum-jones', 'Jones Clara', {
    'parents': '[[gpa-jones]], [[gma-jones]]',
    'born': '1932',
  }),
  _person('aunt-kay', 'Jones Kay', {
    'parents': '[[gpa-jones]], [[gma-jones]]',
    'spouse': '[[aunt-husband]]',
  }),
  _person('aunt-husband', 'Brown Leo', {}, tags: [familyUnsureTag]),
  _person('cousin-cid', 'Smith Cid', {
    'parents': '[[uncle-ann]]',
    'born': '1950',
  }),
  _person('cousin-dee', 'Brown Dee', {
    'parents': '[[aunt-kay]], [[aunt-husband]]',
    'born': '1958',
  }),
  _person('me-smith', 'Smith Max', {
    'parents': '[[dad-smith]], [[mum-jones]]',
    'spouse': '[[wife]]',
    'born': '1960',
  }),
  _person('wife', 'White Eve', {'born': '1962'}),
  _person('sis-smith', 'Smith Sue', {
    'parents': '[[dad-smith]], [[mum-jones]]',
    'born': '1955',
  }),
  _person('kid-smith', 'Smith Tom', {
    'parents': '[[me-smith]], [[wife]]',
    'partners': '[[kid-partner]] partner',
    'born': '1990',
  }),
  _person('kid-partner', 'Grey Uma', {}),
  _person('grandkid-smith', 'Smith Val', {
    'parents': '[[kid-smith]], [[kid-partner]]',
    'born': '2020',
  }),
];

void main() {
  final data = familyOf('me-smith', _notes);
  BoardCard card(Board b, String id) => b.cards.singleWhere((c) => c.id == id);

  test('familyOf reads birth dates and the unsure tag', () {
    expect(data.born['gma-smith'], '1903-02-01');
    expect(data.born.containsKey('gma-jones'), isFalse);
    expect(data.unsure, {'aunt-husband'});
    expect(familyBornYears(data)['gma-smith'], 1903);
  });

  group('hourglass', () {
    test('ancestors and descendants with partners, no siblings or cousins', () {
      final ids = familyHourglassIds(data, 'me-smith', up: 1, down: 1);
      expect(ids, {
        'me-smith',
        'wife',
        'dad-smith',
        'mum-jones',
        'kid-smith',
        'kid-partner',
      });
    });
    test('more generations reach grandparents and grandchildren', () {
      final ids = familyHourglassIds(data, 'me-smith', up: 3, down: 2);
      expect(
        ids,
        containsAll([
          'gpa-smith',
          'gma-smith',
          'gpa-jones',
          'gma-jones',
          'grandkid-smith',
        ]),
      );
      expect(ids, isNot(contains('sis-smith')));
      expect(ids, isNot(contains('uncle-ann')));
      expect(ids, isNot(contains('cousin-cid')));
    });
    test('zero generations is the person and their partners', () {
      expect(familyHourglassIds(data, 'me-smith', up: 0, down: 0), {
        'me-smith',
        'wife',
      });
      expect(familyHourglassIds(data, 'nobody'), isEmpty);
    });
    test('the cut data keeps only links inside it', () {
      final cut = familyHourglass(data, 'kid-smith', up: 1, down: 0);
      expect(cut.people.map((p) => p.id), [
        'kid-partner',
        'kid-smith',
        'me-smith',
        'wife',
      ]);
      expect(
        cut.titles.keys,
        unorderedEquals(['kid-partner', 'kid-smith', 'me-smith', 'wife']),
      );
      expect(cut.extras.partnerships.map((p) => '${p.a}+${p.b}'), [
        'kid-partner+kid-smith',
      ]);
      // A board of the cut data draws.
      final board = familyBoard(
        cut.people,
        titleOf: (id) => id,
        extras: cut.extras,
      );
      expect(board.cards.where((c) => c.type == 'person'), hasLength(4));
    });
    test('depths bound the steppers', () {
      expect(familyDepths(data, 'me-smith'), (up: 2, down: 2));
      expect(familyDepths(data, 'gpa-smith'), (up: 0, down: 4));
    });
  });

  group('relationship path', () {
    test('cousins meet through a grandparent', () {
      final path = familyPath(data, 'me-smith', 'cousin-cid');
      expect(path.map((s) => s.relation), [
        'parent',
        'parent',
        'child',
        'child',
      ]);
      expect(path.last.id, 'cousin-cid');
      expect(path.map((s) => s.id).take(2), ['dad-smith', 'gma-smith']);
    });
    test('partners and in-laws', () {
      expect(familyPath(data, 'me-smith', 'wife'), [
        (id: 'wife', relation: 'partner'),
      ]);
      expect(familyPath(data, 'wife', 'sis-smith').map((s) => s.relation), [
        'partner',
        'parent',
        'child',
      ]);
    });
    test('the same person or a stranger has no path', () {
      expect(familyPath(data, 'me-smith', 'me-smith'), isEmpty);
      expect(familyPath(data, 'me-smith', 'nobody'), isEmpty);
    });
  });

  group('sides', () {
    test('one side per parent, with collateral lines and partners', () {
      final sides = familySides(data, 'me-smith');
      expect(sides.keys.toSet(), {'dad-smith', 'mum-jones'});
      expect(
        sides['dad-smith'],
        containsAll([
          'gpa-smith',
          'uncle-ann',
          'cousin-cid',
          'me-smith',
          'sis-smith',
        ]),
      );
      expect(sides['dad-smith'], isNot(contains('gpa-jones')));
      expect(
        sides['mum-jones'],
        containsAll(['gpa-jones', 'aunt-kay', 'aunt-husband', 'cousin-dee']),
      );
      expect(sides['mum-jones'], isNot(contains('cousin-cid')));
    });
  });

  group('surnames', () {
    test('male and female forms share a key', () {
      expect(familySurnameKey('Ivanova'), familySurnameKey('Ivanov'));
      expect(familySurnameKey('Dainovskaya'), familySurnameKey('Dainovskiy'));
      expect(familySurnameKey('Петрова'), familySurnameKey('Петров'));
      expect(familySurnameKey('Лесовская'), familySurnameKey('Лесовский'));
      expect(familySurnameKey('(Smith)'), 'smith');
      expect(familySurnameKey('Ivanova'), isNot(familySurnameKey('Ivanenko')));
    });
    test('surname is found whether it is written first or last', () {
      final mixed = familyOf('kid', [
        _person('dad', 'Воронцов Остап', {'spouse': '[[mum]]'}),
        _person('mum', 'Мария Воронцова', {}),
        _person('kid', 'Тимофей Воронцов', {'parents': '[[dad]], [[mum]]'}),
        _person('aunt', 'Anna Lindqvist', {'parents': '[[dad]]'}),
        _person('uncle', 'Mark Petrov', {'parents': '[[dad]]'}),
        // Two people share a first name; the surname ending still wins.
        _person('cousin1', 'Белова Нина', {'parents': '[[aunt]]'}),
        _person('cousin2', 'Нина Зуева', {'parents': '[[uncle]]'}),
        _person('gran', "Anna's grandmother", {'parents': '[[aunt]]'}),
        // Mother and daughter share a first name; the ending still wins.
        _person('mother', 'Зайцева Ирина', {'parents': '[[uncle]]'}),
        _person('daughter', 'Ирина Орлова', {'parents': '[[mother]]'}),
      ]);
      final words = familySurnameWords(mixed);
      expect(words['kid'], 'Воронцов');
      expect(words['mum'], 'Воронцова');
      expect(words['dad'], 'Воронцов');
      // Nothing shared: a surname ending decides, else the first word.
      expect(words['uncle'], 'Petrov');
      expect(words['aunt'], 'Anna');
      expect(words['cousin1'], 'Белова');
      expect(words['cousin2'], 'Зуева');
      expect(words['gran'], isNull);
      expect(words['mother'], 'Зайцева');
      expect(words['daughter'], 'Орлова');
      expect(familySurnames(mixed).map((c) => (c.key, c.count)), [
        (familySurnameKey('Воронцов'), 3),
      ]);
    });
    test('chips: shared first words, most common first', () {
      final chips = familySurnames(data);
      expect(chips.map((c) => (c.label, c.count)), [
        ('Smith', 9),
        ('Jones', 4),
        ('Brown', 2),
      ]);
    });
  });

  group('filters', () {
    test('no filter fades nobody', () {
      expect(familyFaded(data, 'me-smith', const FamilyFilter()), isEmpty);
      expect(const FamilyFilter().isEmpty, isTrue);
    });
    test('side, surname and unsure', () {
      final mum = familyFaded(
        data,
        'me-smith',
        const FamilyFilter(side: 'mum-jones'),
      );
      expect(mum, containsAll(['gpa-smith', 'uncle-ann', 'cousin-cid']));
      expect(mum, isNot(contains('me-smith')));
      final jones = familyFaded(
        data,
        'me-smith',
        FamilyFilter(surname: familySurnameKey('Jones')),
      );
      expect(
        data.people.map((p) => p.id).where((id) => !jones.contains(id)).toSet(),
        {'gpa-jones', 'gma-jones', 'mum-jones', 'aunt-kay'},
      );
      expect(
        familyFaded(data, 'me-smith', const FamilyFilter(showUnsure: false)),
        {'aunt-husband'},
      );
    });
    test('a year window keeps people without a year', () {
      final faded = familyFaded(
        data,
        'me-smith',
        const FamilyFilter(fromYear: 1950, toYear: 1960),
      );
      expect(
        faded,
        containsAll(['gpa-smith', 'dad-smith', 'kid-smith', 'wife']),
      );
      expect(faded, isNot(contains('me-smith')));
      expect(faded, isNot(contains('cousin-cid')));
      expect(faded, isNot(contains('gma-jones'))); // no birth year
    });
    test('copyWith sets and clears parts', () {
      const f = FamilyFilter(side: 'x', fromYear: 1900);
      expect(f.copyWith(side: () => null), const FamilyFilter(fromYear: 1900));
      expect(f.copyWith(toYear: () => 2000).toYear, 2000);
    });
  });

  group('board', () {
    void axisAligned(Board b) {
      final byId = {for (final c in b.cards) c.id: c};
      for (final e in b.edges) {
        final a = byId[e.from]!, z = byId[e.to]!;
        final ax = a.x + a.w / 2,
            ay = a.y + a.h / 2,
            zx = z.x + z.w / 2,
            zy = z.y + z.h / 2;
        expect(ax == zx || ay == zy, isTrue, reason: e.id);
      }
    }

    void noOverlap(Board b) {
      final people = b.cards.where((c) => c.type == 'person').toList();
      for (var i = 0; i < people.length; i++) {
        for (var j = i + 1; j < people.length; j++) {
          final a = people[i], z = people[j];
          final apart =
              a.x + a.w <= z.x ||
              z.x + z.w <= a.x ||
              a.y + a.h <= z.y ||
              z.y + z.h <= a.y;
          expect(apart, isTrue, reason: '${a.id} / ${z.id}');
        }
      }
    }

    test('right: the oldest on the left, partners stacked', () {
      final b = familyBoard(
        data.people,
        titleOf: (id) => id,
        extras: data.extras,
        direction: FamilyDirection.right,
      );
      expect(card(b, 'gpa-smith').x, lessThan(card(b, 'dad-smith').x));
      expect(card(b, 'dad-smith').x, lessThan(card(b, 'me-smith').x));
      expect(card(b, 'me-smith').x, lessThan(card(b, 'kid-smith').x));
      expect(card(b, 'me-smith').x, card(b, 'wife').x);
      expect(card(b, 'me-smith').y, isNot(card(b, 'wife').y));
      axisAligned(b);
      noOverlap(b);
    });

    test('down is unchanged by the new options', () {
      final plain = familyBoard(
        data.people,
        titleOf: (id) => id,
        extras: data.extras,
      );
      expect(card(plain, 'gpa-smith').y, lessThan(card(plain, 'dad-smith').y));
      expect(plain.cards.where((c) => c.type == 'text'), isEmpty);
      axisAligned(plain);
      noOverlap(plain);
    });

    for (final direction in FamilyDirection.values) {
      test(
        'years ($direction): placed by birth year, after parents, with a ruler',
        () {
          final b = familyBoard(
            data.people,
            titleOf: (id) => id,
            extras: data.extras,
            direction: direction,
            bornYears: familyBornYears(data),
          );
          double m(String id) => direction == FamilyDirection.right
              ? card(b, id).x.toDouble()
              : card(b, id).y.toDouble();
          final size = direction == FamilyDirection.right
              ? familyCardWidth
              : familyCardHeight;
          // Earlier-born sibling first; children after their parents' cards.
          expect(m('sis-smith'), lessThan(m('me-smith')));
          expect(m('me-smith'), greaterThan(m('dad-smith') + size));
          expect(m('grandkid-smith'), greaterThan(m('kid-smith') + size));
          expect(m('me-smith'), m('wife'));
          final ticks = b.cards
              .where((c) => c.extra['role'] == 'year')
              .map((c) => c.text)
              .toList();
          expect(ticks, containsAll(['1900', '1950', '2000']));
          axisAligned(b);
          noOverlap(b);
        },
      );
    }

    test('faded and focus marks', () {
      final b = familyBoard(
        data.people,
        titleOf: (id) => id,
        extras: data.extras,
        faded: {'wife'},
        focus: 'me-smith',
      );
      expect(card(b, 'wife').extra['faded'], isTrue);
      expect(card(b, 'me-smith').extra['focus'], isTrue);
      expect(card(b, 'me-smith').extra.containsKey('faded'), isFalse);
    });
  });

  test('familyTable has one row per person that tables can slice', () {
    final table = familyTable(data, 'me-smith', _notes);
    final ids = [for (final p in data.people) p.id];
    int column(String name) => table.columns.indexWhere((c) => c.name == name);
    String cell(String id, String name) =>
        table.rows[ids.indexOf(id)][column(name)];
    Set<String> slice(String field, FilterOp op, Object value) => {
      for (final row in queryRows(
        table,
        filter: FilterCondition(field, op, value),
      ))
        ids[row],
    };

    expect(table.rowPaths[ids.indexOf('wife')], 'people/wife.typ');
    expect(cell('me-smith', FamilyField.generation), 'Own generation');
    expect(cell('gpa-smith', FamilyField.generation), 'Grandparents');
    expect(cell('grandkid-smith', FamilyField.generation), 'Grandchildren');
    expect(cell('gma-smith', FamilyField.born), '1903');
    expect(cell('gma-smith', FamilyField.decade), '1900s');
    expect(cell('gma-jones', FamilyField.born), '');
    expect(cell('dad-smith', FamilyField.partners), 'Jones Clara');
    expect(cell('mum-jones', FamilyField.partners), 'Smith Bob');
    expect(cell('kid-smith', FamilyField.partners), 'Grey Uma');
    expect(cell('me-smith', FamilyField.parents), 'Smith Bob, Jones Clara');
    expect(cell('aunt-husband', FamilyField.unsure), 'true');

    final sides = familySides(data, 'me-smith');
    expect(
      slice(FamilyField.side, FilterOp.anyOf, ['Jones Clara']),
      sides['mum-jones'],
    );
    expect(slice(FamilyField.surname, FilterOp.anyOf, ['Brown']), {
      'aunt-husband',
      'cousin-dee',
    });
    expect(slice(FamilyField.born, FilterOp.gt, '1960'), {
      'wife',
      'kid-smith',
      'grandkid-smith',
    });
    // Oldest generation first.
    final groups = groupRows(table, queryRows(table), FamilyField.generation);
    expect(groups.map((g) => g.name), [
      'Grandparents',
      'Parents',
      'Own generation',
      'Children',
      'Grandchildren',
    ]);
  });
}
