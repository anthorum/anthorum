import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

const _header = '''#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "fm",
  title: "Fabricio Mardel",
  kind: "person",
  aliases: ("FabricioMardel",),
  properties: (email: "fm@uni.pt",),
)
''';

void main() {
  test('key:: lines at the top of a page become properties', () {
    final note = scanNote('notes/fm.typ', '''$_header
= Fabricio Mardel

Alias:: Mardel, FM
- Work:: [[IADE]]
Part of:: UNIDCOM, Lab
Linked:: my thesis supervisor, professor of emerging technology
Профессия:: преподаватель
email:: other@example.test

Body text with time :: a card, not a property.
''');
    expect(note.aliases, ['FM', 'FabricioMardel', 'Mardel']);
    expect(note.partOf, ['UNIDCOM', 'Lab']);
    expect(note.properties['work'], 'IADE');
    expect(
      note.properties['linked'],
      'my thesis supervisor, professor of emerging technology',
    );
    expect(note.properties['профессия'], 'преподаватель');
    expect(note.properties['email'], 'fm@uni.pt', reason: 'header wins');
    expect(note.properties.containsKey('time'), isFalse);
    expect(note.properties.containsKey('alias'), isFalse);
    expect(note.outgoingLinks, contains('IADE'));
  });

  test('a line is read wherever it stands, under plain text too', () {
    final note = scanNote('people/ana.typ', '''= Ana

Ana Example is a made-up person.
More plain text.
nif:: 1
email:: b@example.org
born:: 01.02.1990
''');
    expect(note.properties, {
      'nif': '1',
      'email': 'b@example.org',
      'born': '01.02.1990',
    });
  });

  test('code, nested bullets and flashcards are not details', () {
    final note = scanNote('notes/a.typ', '''$_header
Some text.
```
inside:: a code block
```
`
span:: inside raw
`
/*
gone:: commented
*/
- A bullet
  collapsed:: true
front :: back
status:: a
status:: b
kept:: 1
''');
    expect(note.properties, {'email': 'fm@uni.pt', 'status': 'a', 'kept': '1'});
  });

  test('two lines of one name are two values, in the order typed', () {
    final note = scanNote('people/ana.typ', '''= Ana
email:: z@example.org
full name:: Ana Example
Plain text.
email:: a@example.org
full name:: Ana B. Example
''');
    expect(note.properties['email'], ['z@example.org', 'a@example.org']);
    expect(note.properties['full_name'], ['Ana Example', 'Ana B. Example']);
  });

  test('a name of your own may have brackets', () {
    final note = scanNote('people/ana.typ', '''= Ana
nif (pt):: 1
inn (ru):: 2
''');
    expect(note.properties, {'nif_(pt)': '1', 'inn_(ru)': '2'});
  });

  test('a detail value that is a date, day first', () {
    for (final text in ['01.02.1990', '1990-02-01', '1/2/1990']) {
      expect(detailDate(text), DateTime(1990, 2, 1), reason: text);
    }
    for (final text in [
      '31.02.1990',
      '1.2/1990',
      '1990',
      'born 1990-02-01',
      '0000-01-01',
    ]) {
      expect(detailDate(text), isNull, reason: text);
    }
  });

  test('legacy tags:: and source:: keep their own meaning', () {
    final note = scanNote('notes/a.typ', '''$_header
tags:: #A #B
source:: [[habr.com]]
''');
    expect(note.properties.containsKey('tags'), isFalse);
    expect(note.properties.containsKey('source'), isFalse);
    expect(note.tags, containsAll(['a', 'b']));
  });

  test('re-derivation drops a removed body property', () {
    const withLine = '$_header\nWork:: IADE\nAlias:: FM\n';
    final first = scanNote('notes/fm.typ', withLine);
    expect(first.properties['work'], 'IADE');
    final cached = first.copyWith(
      queryFacts: {
        'tags': const <String>[],
        'links': const <String>[],
        'dates': const <Object>[],
        'header_properties': {'email': 'fm@uni.pt'},
        'header_aliases': ['FabricioMardel'],
      },
    );
    final again = rederiveNote(cached, '$_header\n', 'f2', 2)!;
    expect(again.properties.containsKey('work'), isFalse);
    expect(again.properties['email'], 'fm@uni.pt');
    expect(again.aliases, ['FabricioMardel']);
  });

  test('Logseq import: keys written as links, tag lines above them', () {
    // As the Logseq import writes a contact card (made-up person): tag
    // lines first, then keys that became ref-note links, spacing as it came.
    final note = scanNote(
      'people/ivan.typ',
      r'''#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "lsq-00000000000000aa",
  title: "Petrov Ivan",
  kind: "person",
  properties: (spouse: "lsq-00000000000000bb",),
)

- #tylog.ref-note("1700000000-1700000000-01")[Card]
#tylog.ref-note("1700000000-1700000000-02")[Contact book]
#tylog.ref-note("1700000000-1700000000-03")[фамилия]::Петров
#tylog.ref-note("1700000000-1700000000-04")[e\-mail work] :: #link("mailto:ivan@example.test")[ivan\@example.test]
#tylog.ref-note("1700000000-1700000000-05")[Компания] :: #tylog.ref-note("acme")[Acme]
#tylog.ref-note("1700000000-1700000000-06")[relation to me] ::husband
#tylog.ref-note("1700000000-1700000000-07")[in relation with] :: #tylog.ref-note("lsq-00000000000000bb")[Petrova Olga]
[[дата рождения]]:: 01.01.1980
#tylog.ref-note("1700000000-1700000000-08")[relation tags] :
- Ivan Petrov
- NISS:: 123
''',
    );
    expect(note.properties['фамилия'], 'Петров');
    expect(note.properties['e_mail_work'], 'ivan@example.test');
    expect(note.properties['компания'], 'acme');
    expect(note.properties['relation_to_me'], 'husband');
    expect(note.properties['in_relation_with'], 'lsq-00000000000000bb');
    expect(note.properties['дата_рождения'], '01.01.1980');
    expect(note.properties['spouse'], 'lsq-00000000000000bb');
    expect(note.properties['niss'], '123');
  });

  test('parsePropertyLine reads a linked key', () {
    expect(parsePropertyLine('#tylog.ref-note("x")[Full name] ::Ivan'), (
      key: 'full_name',
      value: 'Ivan',
    ));
    expect(parsePropertyLine('[[Work|Job]]:: IADE'), (
      key: 'job',
      value: 'IADE',
    ));
    expect(parsePropertyLine('#tylog.ref-note("x")[Card]'), isNull);
  });

  test('a parent is removed from the part of:: lines that are read', () {
    String without(String source, String gone) =>
        removeBodyPartOf(source, (name) => name == gone);
    const page = '''$_header
= Fabricio Mardel

Alias:: FM
Part of:: [[UNIDCOM]], Lab
email:: a@example.org

Text with part of :: UNIDCOM, Lab stays.
''';
    final one = without(page, 'UNIDCOM');
    expect(scanNote('n.typ', one).partOf, ['Lab']);
    expect(one, page.replaceFirst('[[UNIDCOM]], Lab', 'Lab'));
    final none = without(one, 'Lab');
    expect(scanNote('n.typ', none).partOf, isEmpty);
    expect(none, page.replaceFirst('Part of:: [[UNIDCOM]], Lab\n', ''));
    expect(without(page, 'Somebody'), page);
    const lower = '$_header\nPlain text.\npart of:: Lab\n  part of:: Lab\n';
    expect(without(lower, 'Lab'), lower.replaceFirst('\npart of:: Lab', ''));
  });

  test('a line that looks like a secret is never a detail', () {
    final note = scanNote('notes/fm.typ', '''$_header
= Fabricio Mardel

login:: fm
Some text.
pswrd:: made-up
password:: made-up
backup code:: 1234
nif:: 123456789
''');
    expect(note.properties['nif'], '123456789');
    for (final name in ['login', 'pswrd', 'password', 'backup_code']) {
      expect(note.properties.containsKey(name), isFalse, reason: name);
    }
  });

  test('an imported page and a saved article read their top lines only', () {
    const body = '''
= Page

author:: Ana Example

Some text.
status:: read
''';
    final imported = scanNote(
      'notes/old.typ',
      _header.replaceFirst(
            'properties: (',
            'properties: (import_format: "logseq", ',
          ) +
          body,
    );
    expect(imported.properties['author'], 'Ana Example');
    expect(imported.properties.containsKey('status'), isFalse);
    final article = scanNote('articles/2026/a.typ', _header + body);
    expect(article.properties['author'], 'Ana Example');
    expect(article.properties.containsKey('status'), isFalse);
    final own = scanNote('notes/own.typ', _header + body);
    expect(own.properties['status'], 'read');
  });

  test('below the top, a name with no space after :: is plain text', () {
    final note = scanNote('notes/a.typ', '''= A

Plain text.
Call HashMap::new
std::vector
mood:: good
empty::
''');
    expect(note.properties, {'mood': 'good'});
  });

  test('a secret word is no detail, also among other words', () {
    final note = scanNote('notes/a.typ', '''= A
pass (wifi):: x1
wifi pass:: x2
card pin (main):: x3
api key:: x4
apikey:: x5
passport:: AA000000
compass:: north
boarding pass:: gate 4
''');
    expect(note.properties, {
      'passport': 'AA000000',
      'compass': 'north',
      'boarding_pass': 'gate 4',
    });
  });
}
