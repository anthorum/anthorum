import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/metadata_lines.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        bodyDetailKeys,
        partOfWritesLinks,
        removeBodyAliases,
        removeBodyPartOf,
        replaceDetail,
        scanNote;

const _iade = NoteRef(
  id: '20260715-001621-iade',
  path: 'notes/iade.typ',
  title: 'IADE',
  outgoingLinks: [],
);

void main() {
  test('single-text detail list stays hidden and unchanged', () {
    const note = NoteRef(
      id: 'a',
      path: 'a.typ',
      title: 'A',
      outgoingLinks: [],
      properties: {
        'status': ['one', 'two'],
        'other': 'old',
      },
    );
    expect(metadataLines(note, []), 'other:: old');
    expect(applyMetadataLines(note, 'other:: new', []).properties['status'], [
      'one',
      'two',
    ]);
  });
  setUp(() => partOfWritesLinks = false);

  const fabricio = NoteRef(
    id: 'fm',
    path: 'notes/fm.typ',
    title: 'Fabricio Mardel',
    kind: 'person',
    aliases: ['FM', 'Mardel'],
    tags: ['person', 'thesis'],
    outgoingLinks: [],
    properties: {
      'email': 'fm@uni.pt',
      'part_of': ['20260715-001621-iade'],
      'keywords': ['a', 'b'],
    },
  );

  test('a note reads as key:: lines, parents by title', () {
    expect(
      metadataLines(fabricio, [_iade]),
      'alias:: FM, Mardel\n'
      'tags:: thesis\n'
      'part of:: IADE\n'
      'email:: fm@uni.pt',
    );
  });

  test('lines write back aliases, tags, parents by id and text properties', () {
    final draft = applyMetadataLines(
      fabricio,
      'Alias:: Mardel, Fabricio\n'
      'tags:: thesis, supervisor\n'
      'Part of:: IADE, UNIDCOM\n'
      'Work:: emerging technology\n'
      'not a property line\n',
      [_iade],
    );
    expect(draft.aliases, ['Mardel', 'Fabricio']);
    expect(draft.tags, ['thesis', 'supervisor']);
    expect(draft.properties['part_of'], ['20260715-001621-iade', 'UNIDCOM']);
    expect(draft.properties['work'], 'emerging technology');
    expect(
      draft.properties.containsKey('email'),
      isFalse,
      reason: 'line removed',
    );
    expect(draft.properties['keywords'], ['a', 'b'], reason: 'non-text kept');
    expect(draft.title, 'Fabricio Mardel');
    expect(draft.kind, 'person');
  });

  test('no part of line removes parents', () {
    final draft = applyMetadataLines(fabricio, 'alias:: FM', [_iade]);
    expect(draft.properties.containsKey('part_of'), isFalse);
    expect(draft.tags, isEmpty);
  });

  test('a kept parent title keeps its id when titles repeat', () {
    const otherIade = NoteRef(
      id: 'iade-note',
      path: 'notes/iade-2.typ',
      title: 'IADE',
      outgoingLinks: [],
    );
    final draft = applyMetadataLines(fabricio, 'part of:: IADE', [
      otherIade,
      _iade,
    ]);
    expect(draft.properties['part_of'], ['20260715-001621-iade']);
  });

  group('Edit details changes only what the person changed', () {
    const source =
        '#import "/_system/tylog.typ" as tylog\n'
        '#show: tylog.note.with(\n'
        '  id: "a",\n'
        '  title: "Page",\n'
        '  kind: "note",\n'
        '  cover: image("/assets/a.png"),\n'
        '  aliases: ("Lisbon, Portugal",),\n'
        '  properties: (\n'
        '    "og:title": "Web title",\n'
        '    "Reading status": "new",\n'
        '    born: datetime(year: 2026, month: 1, day: 1),\n'
        '    summary: "first\nsecond",\n'
        '    empty: "",\n'
        '    url: "https://example.org",\n'
        '  ),\n'
        ')\n\n'
        'mood:: good\n\nText\n';
    final note = scanNote('notes/a.typ', source);

    test('saved unchanged, the page has the same bytes', () {
      expect(
        editMetadataLines(source, note, metadataLines(note, []), []),
        source,
      );
    });

    test('the lines leave out what they cannot hold, and say so', () {
      final lines = metadataLines(note, []);
      expect(lines, contains('Reading status:: new'));
      expect(lines, isNot(contains('og:title')));
      expect(metadataNotInLines(note), ['og:title', 'summary']);
    });

    test('one changed line changes one property', () {
      final lines = metadataLines(
        note,
        [],
      ).replaceFirst('Reading status:: new', 'reading status:: done');
      expect(
        editMetadataLines(source, note, lines, []),
        source.replaceFirst(
          '"Reading status": "new"',
          '"Reading status": "done"',
        ),
      );
    });

    test('a removed line removes its property, a new one adds it', () {
      final lines = metadataLines(
        note,
        [],
      ).replaceFirst('url:: https://example.org', 'phone:: 12');
      final after = scanNote(
        'notes/a.typ',
        editMetadataLines(source, note, lines, [], title: 'New'),
      );
      expect(after.title, 'New');
      expect(after.properties.containsKey('url'), isFalse);
      expect(after.properties['phone'], '12');
      expect(after.properties['og:title'], 'Web title');
      expect(after.properties['summary'], 'first\nsecond');
      expect(after.aliases, ['Lisbon, Portugal']);
    });

    test('a page without a header gets one', () {
      const bare = NoteRef(
        id: 'b',
        path: 'notes/b.typ',
        title: 'Bare',
        outgoingLinks: [],
      );
      final after = editMetadataLines('Text\n', bare, 'mood:: good', []);
      expect(scanNote('notes/b.typ', after).properties['mood'], 'good');
      expect(after, endsWith('Text\n'));
    });

    test('a line that is not name:: value is reported', () {
      expect(unreadableMetadataLine('a:: 1\n\n b '), 'b');
      expect(unreadableMetadataLine('a:: 1\nb::\n'), isNull);
    });
  });

  group('several values', () {
    const body =
        '\n= Ana\nPlain text.\nemail:: a@example.org\n'
        'email:: b@example.org\n';
    const header =
        '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(\n  id: "ana",\n  title: "Ana",\n)\n';

    test('one line per value, in and out', () {
      final note = scanNote('people/ana.typ', '$header$body');
      final lines = metadataLines(note, []);
      expect(lines, 'email:: a@example.org\nemail:: b@example.org');
      expect(applyMetadataLines(note, lines, []).properties['email'], [
        'a@example.org',
        'b@example.org',
      ]);
    });

    test('an unrelated edit leaves body details in the body', () {
      for (final source in ['$header$body', body]) {
        final note = scanNote('people/ana.typ', source);
        final after = editMetadataLines(
          source,
          note,
          '${metadataLines(note, [])}\nmood:: good',
          [],
        );
        expect(after, isNot(contains('email: ')));
        expect(after, contains('mood'));
        expect(scanNote('people/ana.typ', after).properties['email'], [
          'a@example.org',
          'b@example.org',
        ]);
      }
    });

    test('a changed value is written once, in the header', () {
      final note = scanNote('people/ana.typ', '$header$body');
      final after = editMetadataLines(
        '$header$body',
        note,
        'email:: a@example.org\nemail:: c@example.org',
        [],
      );
      final read = scanNote('people/ana.typ', after);
      expect(read.properties['email'], ['a@example.org', 'c@example.org']);
      expect(
        metadataLines(read, []),
        'email:: a@example.org\nemail:: c@example.org',
      );
    });
  });

  // Found by hand before 0.54.0: the change went into the header, the line on
  // the page kept its old value, and a detail taken away came back.
  group('a detail typed on the page changes on the page', () {
    const header =
        '#import "/_system/anthorum.typ" as anthorum\n'
        '#show: anthorum.note.with(id: "ana", title: "Ana", kind: "person", '
        'properties: (email: "ana@example.org"))\n\n';
    const body =
        'nickname:: Nanny\nnickname:: Nan\nalias:: Annie, Anna\n\n'
        'Met at the harbour.\n\ntax number:: 123 456\n';
    String edited(String Function(String lines) change) {
      final note = scanNote('notes/ana.typ', '$header$body');
      return editMetadataLines(
        '$header$body',
        note,
        change(metadataLines(note, [note])),
        [note],
      );
    }

    test('one of two values', () {
      final out = edited((l) => l.replaceFirst('Nan\n', 'Nancy\n'));
      expect(out, '$header${body.replaceFirst('Nan\n', 'Nancy\n')}');
    });

    test('taken away, one value more, a value less', () {
      final out = edited(
        (l) => l
            .replaceFirst('tax_number:: 123 456', 'nickname:: Nora')
            .replaceFirst('nickname:: Nanny\n', ''),
      );
      expect(out, isNot(contains('tax number')));
      final note = scanNote('notes/ana.typ', out);
      expect(note.properties['nickname'], unorderedEquals(['Nan', 'Nora']));
      expect(note.properties, isNot(contains('tax_number')));
      expect(note.properties['email'], 'ana@example.org');
      expect(out, startsWith(header));
    });

    test('another name', () {
      final out = edited(
        (l) => l.replaceFirst(RegExp('alias::.*'), 'alias:: Anna'),
      );
      expect(scanNote('notes/ana.typ', out).aliases, ['Anna']);
    });

    test('from its row in Details', () {
      final out = replaceDetail('$header$body', 'nickname', ['Nan', 'Nora']);
      expect(out, '$header${body.replaceFirst('Nanny', 'Nora')}');
      expect(
        replaceDetail('$header$body', 'email', 'a@example.org'),
        contains('"a@example.org"'),
      );
    });

    test('links between words of a line stay links', () {
      const ref = '#anthorum.ref-note("bo")[Bo]';
      const source = '${header}team:: [[Ada]] (lead), $ref and #1\n\nText\n';
      final out = replaceDetail(source, 'team', '[[Ada]] (lead *), $ref, #2');
      expect(out, '${header}team:: [[Ada]] (lead \\*), $ref, \\#2\n\nText\n');
      expect(
        scanNote('notes/ana.typ', out).outgoingLinks,
        containsAll(['Ada', 'bo']),
      );
    });

    test('a link to a title with markup in it does not break the page', () {
      const source = '${header}team:: x\n\nText\n';
      for (final (item, line) in [
        ('see [[C#]] now', r'see \[\[C\#\]\] now'),
        (r'[[Costs $5]], [[a_b]]', r'\[\[Costs \$5\]\], [[a_b]]'),
        ('see [[c-sharp|C#]] now', r'see [[c-sharp|C\#]] now'),
        ('[[c-sharp|C#]]', r'[[c-sharp|C\#]]'),
        (
          'see #anthorum.ref-note("cs")[C#] now',
          r'see #anthorum.ref-note("cs")[C\#] now',
        ),
        (
          r'see #link("https://example.org")[a $5 b] now',
          r'see #link("https://example.org")[a \$5 b] now',
        ),
      ]) {
        final out = replaceDetail(source, 'team', item);
        expect(out, '${header}team:: $line\n\nText\n');
        // Written once more, as Details shows it, it stays the same.
        expect(replaceDetail(out, 'team', item), out);
      }
      final out = replaceDetail(source, 'team', 'see [[c-sharp|C#]] now');
      final note = scanNote('notes/ana.typ', out);
      expect(note.outgoingLinks, contains('c-sharp'));
      expect(note.properties['team'], 'see [[c-sharp|C#]] now');
    });

    test('a web link between words of a line stays a link', () {
      const link = r'#link("https://example.org/a_b")[the \[old\] site]';
      const source = '${header}contact:: see $link or #1\n\nText\n';
      for (final (item, line) in [
        ('see $link, #2', 'see $link, \\#2'),
        (
          '$link, #link("https://example.org") too',
          '$link, #link("https://example.org") too',
        ),
        // One link alone, and one with markup in its text, which is only text.
        (link, link),
        ('a #link("x")[*b* [c]] d', r'a \#link("x")\[\*b\* \[c\]\] d'),
      ]) {
        expect(
          replaceDetail(source, 'contact', item),
          '${header}contact:: $line\n\nText\n',
        );
      }
    });

    test('a link with the same text and another address is written', () {
      const old = '#link("https://example.org/old")[our site]';
      const source = '${header}contact:: $old\n\nText\n';
      const next = '#link("https://example.org/new")[our site]';
      expect(
        replaceDetail(source, 'contact', next),
        '${header}contact:: $next\n\nText\n',
      );
      // Details shows only the text of it.
      for (final same in ['our site', old]) {
        expect(replaceDetail(source, 'contact', same), source);
      }
    });

    test('a page saved from the web: only the lines that are read change', () {
      const page =
          '${header}phone:: 1\n\nFirst words.\n\ncity:: Porto\npart of:: Lab\n'
          'alias:: Annie\n';
      const path = 'articles/ana.typ';
      final out = replaceDetail(page, 'city', 'Faro', path: path);
      expect(out, endsWith(page.substring(header.length)));
      expect(scanNote(path, out).properties['city'], 'Faro');
      expect(bodyDetailKeys(page, path: path), {'phone'});
      expect(removeBodyPartOf(page, (_) => true, path: path), page);
      expect(removeBodyAliases(page, {'Annie'}, path: path), page);
    });

    test('a value that a line cannot hold goes to the header', () {
      final out = replaceDetail('$header$body', 'tax_number', 'one\ntwo');
      expect(out, endsWith(body));
      expect(scanNote('a.typ', out).properties['tax_number'], 'one\ntwo');
    });
  });

  test('a row of Details leaves a line alone that says something else', () {
    const header =
        '#show: anthorum.note.with(id: "ana", title: "Ana", '
        'properties: ("phone": "1"))\n\n';
    const source = '${header}phone:: 2\n\nText\n';
    final out = replaceDetail(source, 'phone', '3');
    expect(out, endsWith('\n\nphone:: 2\n\nText\n'));
    expect(scanNote('notes/ana.typ', out).properties['phone'], '3');
  });

  group('Edit details and lines of the text', () {
    const header =
        '#import "/_system/anthorum.typ" as anthorum\n'
        '#show: anthorum.note.with(id: "ana", title: "Ana", '
        'tags: ("friend",), properties: ("city": "Porto"))\n\n';

    test('words after the last tag of a line stay, as words', () {
      const source =
          '$header'
          'tags:: [[Sea]], ask Mira about the lease\n\nText\n';
      final note = scanNote('notes/ana.typ', source);
      final out = editMetadataLines(
        source,
        note,
        metadataLines(
          note,
          [],
        ).replaceFirst(RegExp('tags::.*'), 'tags:: friend'),
        [],
      );
      expect(out, contains('\nask Mira about the lease\n\nText\n'));
      expect(scanNote('notes/ana.typ', out).tags, isNot(contains('sea')));
      expect(
        scanNote('notes/ana.typ', out).tags,
        isNot(contains('ask-mira-about-the-lease')),
      );
    });

    test('a tag written in the text can be taken away', () {
      for (final (line, left) in [
        ('tags:: Sea, Two words', 'tags:: Two words'),
        ('tags:: [[Sea]] [[Two words]]', 'tags:: [[Two words]]'),
        (r'tags:: \[\[Sea\]\] \[\[Two words\]\]', r'tags:: \[\[Two words\]\]'),
        ('tags:: #Two words #Sea', 'tags:: #Two words'),
      ]) {
        final source = '$header$line\n\nText\n';
        final note = scanNote('notes/ana.typ', source);
        expect(note.tags, containsAll(['friend', 'sea', 'two-words']));
        String edited(String tags) => editMetadataLines(
          source,
          note,
          metadataLines(note, []).replaceFirst(RegExp('tags::.*'), tags),
          [],
        );
        final one = edited('tags:: friend, two-words');
        expect(one, contains('\n$left\n'), reason: line);
        expect(scanNote('notes/ana.typ', one).tags, isNot(contains('sea')));
        final none = edited('tags:: friend');
        expect(none, isNot(contains('tags::')));
        expect(scanNote('notes/ana.typ', none).tags, contains('friend'));
        expect(
          scanNote('notes/ana.typ', none).tags,
          isNot(contains('two-words')),
        );
      }
    });

    test('a tag that is another spelling of the removed one goes too', () {
      const synonyms = {'mar': 'sea'};
      const source = '${header}tags:: Mar, Two words\n\nText\n';
      final note = scanNote('notes/ana.typ', source, synonyms: synonyms);
      expect(note.tags, contains('sea'));
      final out = editMetadataLines(
        source,
        note,
        metadataLines(
          note,
          [],
        ).replaceFirst(RegExp('tags::.*'), 'tags:: friend, two-words'),
        [],
        synonyms: synonyms,
      );
      expect(out, contains('\ntags:: Two words\n'));
    });

    test('a line that says something else than the header stays', () {
      const source = '${header}city:: Lagos\n\nText\n';
      final note = scanNote('notes/ana.typ', source);
      final lines = metadataLines(note, []);
      expect(lines, contains('city:: Porto'));
      final out = editMetadataLines(
        source,
        note,
        lines.replaceFirst('Porto', 'Faro'),
        [],
      );
      expect(out, source.replaceFirst('Porto', 'Faro'));
    });
  });
}
