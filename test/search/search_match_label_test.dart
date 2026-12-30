import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/search_match_label.dart';
import 'package:anthorum_core/search_index.dart';

void main() {
  PkmsSearchResult result({
    SearchMatch? matchedIn,
    String? matchedAlias,
    int textHits = 0,
  }) => PkmsSearchResult(
    id: 'note-1',
    path: 'notes/note-1.typ',
    title: 'A note',
    kind: 'note',
    tags: const [],
    score: 1,
    matchedIn: matchedIn,
    matchedAlias: matchedAlias,
    textHits: textHits,
  );

  test('null match uses the kind label alone', () {
    expect(searchMatchLabel('Note', result()), 'Note');
  });

  test('a page that may not be the answer says why it is there', () {
    expect(
      searchMatchLabel('Note', result(matchedIn: SearchMatch.someWords)),
      'Note · some of the words',
    );
    expect(
      searchMatchLabel('Note', result(matchedIn: SearchMatch.meaning)),
      'Note · similar meaning',
    );
  });

  test('title match uses the kind label alone', () {
    expect(
      searchMatchLabel('Note', result(matchedIn: SearchMatch.title)),
      'Note',
    );
  });

  test('alias match includes the matched alias in curly quotes', () {
    expect(
      searchMatchLabel(
        'Note',
        result(matchedIn: SearchMatch.alias, matchedAlias: 'short name'),
      ),
      'Note · alias “short name”',
    );
  });

  test('alias match without an alias omits the quoted value', () {
    expect(
      searchMatchLabel('Note', result(matchedIn: SearchMatch.alias)),
      'Note · alias',
    );
  });

  test('id match identifies the id field', () {
    expect(
      searchMatchLabel('Note', result(matchedIn: SearchMatch.id)),
      'Note · id',
    );
  });

  test('tag match identifies the tag field', () {
    expect(
      searchMatchLabel('Note', result(matchedIn: SearchMatch.tag)),
      'Note · tag',
    );
  });

  test('text match pluralizes one and multiple hits', () {
    expect(
      searchMatchLabel(
        'Note',
        result(matchedIn: SearchMatch.text, textHits: 1),
      ),
      'Note · text, 1 hit',
    );
    expect(
      searchMatchLabel(
        'Note',
        result(matchedIn: SearchMatch.text, textHits: 3),
      ),
      'Note · text, 3 hits',
    );
  });

  test('matchingLine shows the readable line that holds the query', () {
    const source = '''#import "/_system/tylog.typ" as tylog
#tylog.meta(title: "Monday")

= Class notes
- Bauhaus started in Weimar in 1919
#tylog.task(id: "e", text: "Essay on \\"Bauhaus\\" due Friday", due: "2026-12-18")
''';
    expect(matchingLine(source, 'weimar'), 'Bauhaus started in Weimar in 1919');
    expect(matchingLine(source, 'essay'), 'Essay on "Bauhaus" due Friday');
    expect(matchingLine(source, 'class'), 'Class notes');
    // a word of a longer query, when the whole query is not there
    expect(matchingLine(source, 'weimar school'), contains('Weimar'));
    expect(matchingLine(source, 'tylog'), isNull);
    // Nor do the fields of a page's header.
    const header =
        '#show: tylog.note.with(\n  title: "Runa Hill",\n'
        '  properties: ("parents": "Vera Hill",),\n)\n\nBorn on a hill.';
    expect(matchingLine(header, 'hill'), 'Born on a hill.');
    expect(matchingLine(header, 'runa'), isNull);
    // Links between pages show their name, not their code.
    const links =
        'See #tylog.ref-note("n-4")[Old kettle] and '
        '#tylog.ref-note("n-5")[New kettle] #tylog.time("9:00")';
    expect(matchingLine(links, 'old'), 'See Old kettle and New kettle');
    expect(matchingLine(source, 'nothing here'), isNull);
    final long = '${'x' * 120} needle ${'y' * 120}';
    final cut = matchingLine(long, 'needle')!;
    expect(cut, contains('needle'));
    expect(cut, startsWith('…'));
    expect(cut, endsWith('…'));
  });

  test('matchingLine shows the cells of a table, not its code', () {
    const table = '''#table(
  columns: 3,
  align: left,
  table.header([*Crop*], [Bed], [Weeks]),
  [Basil], [Bed 3], [6],
)
#table(columns: 2, [Mint], [Shade])''';
    expect(matchingLine(table, 'basil'), 'Basil · Bed 3 · 6');
    expect(matchingLine(table, 'crop'), 'Crop · Bed · Weeks');
    expect(matchingLine(table, 'mint'), 'Mint · Shade');
    expect(matchingLine(table, 'columns'), isNull);
    expect(matchingLine(table, 'left'), isNull);
  });

  test('a passage shows its words, not the code of the page', () {
    expect(
      passageText(
        '#import "@local/tylog:1.0.0" as tylog\n'
        '#show: tylog.note.with(\n'
        '  id: "garden",\n'
        '  title: "Garden",\n'
        '  tags: ("green",),\n'
        ')\n\n'
        '= Plan\n'
        'Compost for the *beds* #tylog.ref-note("ana")[Ana]\n'
        '#text("Seeds in \\"May\\"")\n',
      ),
      'Plan Compost for the beds Ana Seeds in "May"',
    );
    expect(passageText('#import "a.typ"\n#show: note.with(\n)\n'), isNull);
  });

  test('a passage that starts inside a call shows no code', () {
    const line = '- #tylog.task(id: "t1", text: "Buy milk", status: "done")';
    // Every place a cut can fall in the line, up to its closing bracket.
    for (var at = 0; at < line.length; at++) {
      final text = passageText('${line.substring(at)}\nNext day\n')!;
      expect(text, endsWith('Next day'), reason: line.substring(at));
      expect(
        text,
        isNot(matches(RegExp('[":()#]|status|done|task|t1'))),
        reason: line.substring(at),
      );
      if (at <= line.indexOf('Buy')) {
        expect(text, 'Buy milk Next day', reason: line.substring(at));
      }
    }
    expect(passageText('note("ana")[Ana] came'), 'Ana came');
    expect(passageText('na")[Ana] came'), 'Ana came');
    // Words with brackets and colons of their own stay.
    for (final words in [
      'Bring: bread (two)',
      'as he said "no")',
      'one, two) three',
    ]) {
      expect(passageText(words), words);
    }
  });

  test('the matched line is found without accents and by и for й', () {
    expect(matchingLine('= Йога\n', 'иога'), 'Йога');
    expect(matchingLine('A Ação de hoje\n', 'acao'), 'A Ação de hoje');
  });
}
