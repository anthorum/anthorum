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

Body text with time:: not a property.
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

  test('lines after other text are not properties', () {
    final note = scanNote('notes/fm.typ', '''$_header
Some intro.
Work:: IADE
''');
    expect(note.properties.containsKey('work'), isFalse);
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
    expect(
      note.properties.containsKey('niss'),
      isFalse,
      reason: 'after other text',
    );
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

  test('a parent is removed from the part of:: lines at the top only', () {
    String without(String source, String gone) =>
        removeBodyPartOf(source, (name) => name == gone);
    const page = '''$_header
= Fabricio Mardel

Alias:: FM
Part of:: [[UNIDCOM]], Lab
email:: a@example.org

Text with part of:: UNIDCOM, Lab stays.
''';
    final one = without(page, 'UNIDCOM');
    expect(scanNote('n.typ', one).partOf, ['Lab']);
    expect(one, page.replaceFirst('[[UNIDCOM]], Lab', 'Lab'));
    final none = without(one, 'Lab');
    expect(scanNote('n.typ', none).partOf, isEmpty);
    expect(none, page.replaceFirst('Part of:: [[UNIDCOM]], Lab\n', ''));
    expect(without(page, 'Somebody'), page);
  });
}
