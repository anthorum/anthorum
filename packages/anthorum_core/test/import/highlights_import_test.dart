import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

/// Made-up books and passages in the layout a Kindle writes.
const _clippings = '''
\ufeffThe Paper Lighthouse (Harbour Tales, Book 2) (Velmar, Ona)
- Your Highlight on page 12 | location 170-172 | Added on Monday, June 3, 2024 10:11:12 PM

The lamp was lit
==========
\ufeffThe Paper Lighthouse (Harbour Tales, Book 2) (Velmar, Ona)
- Your Highlight on page 12 | location 170-173 | Added on Monday, June 3, 2024 10:11:40 PM

The lamp was lit every evening.
==========
\ufeffThe Paper Lighthouse (Harbour Tales, Book 2) (Velmar, Ona)
- Your Note on page 12 | location 173 | Added on Monday, June 3, 2024 10:12:00 PM

Use this in the talk
==========
\ufeffGarden of #Numbers (Tomas Reel;Ida Quist)
- Your Bookmark on page 4 | location 50 | Added on Tuesday, June 4, 2024 8:00:00 AM


==========
\ufeffGarden of #Numbers (Tomas Reel;Ida Quist)
- Your Highlight on page 9 | location 120-20 | Added on Tuesday, June 4, 2024 8:01:00 AM

- 3 * 4 = 12 // see [2] at a_b@c.d ~ \$5
==========
\ufeffThe Paper Lighthouse (Harbour Tales, Book 2) (Velmar, Ona)
- Your Highlight on page 2 | location 20-21 | Added on Wednesday, June 5, 2024 7:00:00 AM

It began with fog.
==========
\ufeffThe Paper Lighthouse (Harbour Tales, Book 2) (Velmar, Ona)
- Your Highlight on page 90 | location 900-901 | Added on Wednesday, June 5, 2024 7:10:00 AM

 <You have reached the clipping limit for this item>
==========
''';

HighlightedBook _book(String source, [int at = 0]) =>
    parseHighlights(source).books[at];

String _entry(String title, String info, String text) =>
    '$title\n$info\n\n$text\n==========\n';

void main() {
  test('My Clippings.txt becomes one page per book', () {
    final file = parseHighlights(_clippings.replaceAll('\n', '\r\n'));
    expect(file.cut, 1);
    expect(
      [for (final b in file.books) (b.title, b.author)],
      [
        ('The Paper Lighthouse (Harbour Tales, Book 2)', 'Ona Velmar'),
        ('Garden of #Numbers', 'Tomas Reel, Ida Quist'),
      ],
    );
    final pages = [
      for (final b in file.books) addHighlights(null, b, const {}),
    ];
    expect([for (final p in pages) p.added], [2, 1]);
    final page = pages.first.source;
    final note = scanNote('notes/book.typ', page);
    expect(note.id, file.books.first.id);
    expect(note.kind, 'book');
    expect(note.title, 'The Paper Lighthouse (Harbour Tales, Book 2)');
    expect(note.properties['author'], 'Ona Velmar');
    expect(
      page.substring(page.indexOf('== Highlights')),
      '== Highlights\n\n'
      '#quote(block: true, attribution: [p. 2, loc. 20])[It began with fog.]\n\n'
      '#quote(block: true, attribution: [p. 12, loc. 170])'
      '[The lamp was lit every evening.]\n\n'
      '*Note:* Use this in the talk\n',
    );
    // Nothing in a passage turns into markup.
    expect(
      pages.last.source,
      contains(r'[\- 3 \* 4 = 12 \// see \[2\] at a\_b\@c.d \~ \$5]'),
    );
  });

  test('the pages compile', () async {
    final typst = Platform.environment['TYPST'] ?? 'typst';
    try {
      await Process.run(typst, ['--version']);
    } on ProcessException {
      markTestSkipped('no typst command here');
      return;
    }
    final dir = await Directory.systemTemp.createTemp('highlights-');
    addTearDown(() => dir.delete(recursive: true));
    for (final (i, book) in parseHighlights(_clippings).books.indexed) {
      final page = addHighlights(null, book, const {}).source;
      final file = File('${dir.path}/$i.typ')
        ..writeAsStringSync(page.substring(page.indexOf('== Highlights')));
      final run = await Process.run(typst, [
        'compile',
        file.path,
        '${dir.path}/$i.pdf',
      ]);
      expect(run.exitCode, 0, reason: '${run.stderr}');
    }
  });

  test('the same file again changes nothing', () {
    final book = _book(_clippings);
    final first = addHighlights(null, book, const {});
    final again = addHighlights(first.source, book, first.seen);
    expect(again.added, 0);
    expect(again.source, first.source);
    // Also when what was imported was not remembered.
    expect(addHighlights(first.source, book, const {}).added, 0);
    expect(readHighlightsSeen(writeHighlightsSeen(first.seen)), first.seen);
    expect(readHighlightsSeen('broken'), isEmpty);
  });

  test('a passage that was deleted or rewritten stays that way', () {
    final book = _book(_clippings);
    final first = addHighlights(null, book, const {});
    final edited = first.source
        .replaceFirst('It began with fog.', 'My own words.')
        .replaceFirst(RegExp(r'#quote\([^\n]*evening\.\]\n\n'), '');
    final again = addHighlights(edited, book, first.seen);
    expect(again.added, 0);
    expect(again.source, edited);
    // The page is gone: it starts again with everything.
    expect(addHighlights(null, book, first.seen).source, first.source);
  });

  test('later highlights join the section, not the text after it', () {
    const title = 'Tides (Ona Velmar)';
    const meta = '- Your Highlight on page';
    final before = _entry(
      title,
      '$meta 5 | location 50-51 | Added on x',
      'One',
    );
    final first = addHighlights(null, _book(before), const {});
    final mine = '${first.source}\n== My review\n\nGood.\n';
    // The first passage grew, got a note, and there is a second one.
    final after = [
      before,
      _entry(title, '$meta 5 | location 50-52 | Added on x', 'One and more'),
      _entry(title, '- Your Note on page 5 | location 52 | Added on x', 'Why?'),
      _entry(title, '$meta 7 | location 70 | Added on x', 'Two'),
    ].join();
    final second = addHighlights(mine, _book(after), first.seen);
    expect(second.added, 2);
    expect(
      second.source.substring(second.source.indexOf('== Highlights')),
      '== Highlights\n\n'
      '#quote(block: true, attribution: [p. 5, loc. 50])[One and more]\n\n'
      '*Note:* Why?\n\n'
      '#quote(block: true, attribution: [p. 7, loc. 70])[Two]\n\n'
      '== My review\n\nGood.\n',
    );
    expect(addHighlights(second.source, _book(after), second.seen).added, 0);
  });

  test('two passages can have the same note', () {
    final csv = 'Highlight,Title,Note\nA one,Tides,ok\nB two,Tides,ok\n';
    final page = addHighlights(null, _book(csv), const {}).source;
    expect('*Note:* ok'.allMatches(page), hasLength(2));
  });

  for (final (language, mark, note, bookmark) in [
    (
      'Portuguese',
      '- Seu destaque na página 10 | posição 120-122 | Adicionado: domingo, 5 de maio de 2024 10:11:12',
      '- Sua nota na página 10 | posição 122 | Adicionado: domingo, 5 de maio de 2024 10:11:12',
      '- Seu marcador na página 10 | posição 122 | Adicionado: domingo, 5 de maio de 2024 10:11:12',
    ),
    (
      'German',
      '- Ihre Markierung auf Seite 10 | bei Position 120-122 | Hinzugefügt am Sonntag, 5. Mai 2024 10:11:12',
      '- Ihre Notiz auf Seite 10 | bei Position 122 | Hinzugefügt am Sonntag, 5. Mai 2024 10:11:12',
      '- Ihr Lesezeichen auf Seite 10 | bei Position 122 | Hinzugefügt am Sonntag, 5. Mai 2024 10:11:12',
    ),
    (
      'Russian',
      '- Ваш выделенный отрывок на странице 10 | Место 120–122 | Добавлено: воскресенье, 5 мая 2024 г.',
      '- Ваша заметка на странице 10 | Место 122 | Добавлено: воскресенье, 5 мая 2024 г.',
      '- Ваша закладка на странице 10 | Место 122 | Добавлено: воскресенье, 5 мая 2024 г.',
    ),
    (
      'Chinese',
      '- 您在第 10 页（位置 #120-122）的标注 | 添加于 2024年5月5日星期日 上午10:11:12',
      '- 您在第 10 页（位置 #122）的笔记 | 添加于 2024年5月5日星期日 上午10:11:12',
      '- 您在第 10 页（位置 #122）的书签 | 添加于 2024年5月5日星期日 上午10:11:12',
    ),
  ]) {
    test('a Kindle set to $language', () {
      final book = _book(
        _entry('T (A)', mark, 'Words') +
            _entry('T (A)', note, 'Remark') +
            _entry('T (A)', bookmark, 'x'),
      );
      final h = book.highlights.single;
      expect((h.text, h.note), ('Words', 'Remark'));
      expect(h.place, 'p. 10, loc. 120');
    });
  }

  test('KOReader: one book or several', () {
    final one = {
      'title': 'Tides',
      'author': 'Ona Velmar\nIda Quist',
      'entries': [
        {'page': 9, 'text': 'Second', 'chapter': 'Ebb', 'sort': 'highlight'},
        {'page': '3', 'text': 'First\nline', 'note': 'Mine', 'time': 1},
      ],
    };
    final book = _book(jsonEncode(one));
    expect(book.author, 'Ona Velmar, Ida Quist');
    expect(
      [for (final h in book.highlights) (h.text, h.note, h.place)],
      [('First\n\nline', 'Mine', 'p. 3'), ('Second', '', 'Ebb, p. 9')],
    );
    expect(
      parseHighlights(
        jsonEncode({
          'documents': [
            one,
            {...one, 'title': 'Fog'},
          ],
        }),
      ).books,
      hasLength(2),
    );
  });

  test('Readwise CSV', () {
    final book = _book(
      'Highlight,Book Title,Book Author,Amazon Book ID,Note,Color,Tags,'
      'Location Type,Location,Highlighted at\n'
      '"Said ""no"", twice",Tides,Ona Velmar,,,yellow,,location,300,\n'
      'Early,Tides,Ona Velmar,,Mine,yellow,,page,4,\n'
      'Loose,Tides,Ona Velmar,,,,,order,5,\n',
    );
    expect(
      [for (final h in book.highlights) (h.text, h.note, h.place)],
      [
        ('Early', 'Mine', 'p. 4'),
        ('Loose', '', ''),
        ('Said "no", twice', '', 'loc. 300'),
      ],
    );
  });

  test('any other file is refused', () {
    for (final other in ['', 'Some notes', 'a,b\n1,2\n', '{"a": 1}', '{oops']) {
      expect(() => parseHighlights(other), throwsFormatException);
    }
  });

  group('the reader\'s own words stay', () {
    String clip(String kind, String place, String text) => _entry(
      'Tides (Velmar, Ona)',
      '- Your $kind on Location $place | x',
      text,
    );
    final sea = clip('Highlight', '5-6', 'the sea');

    /// The page of [sea] with [own] written above the passages.
    ({String source, Set<String> seen, int added}) page(String own) {
      final first = addHighlights(null, _book(sea), const {});
      return (
        source: first.source.replaceFirst(
          '== Highlights',
          '$own\n\n== Highlights',
        ),
        seen: first.seen,
        added: 1,
      );
    }

    test('a longer version of a passage changes only the passage', () {
      final had = page('I love #strong[the sea] here.');
      final longer = clip('Highlight', '5-7', 'the sea at night');
      final now = addHighlights(had.source, _book('$sea$longer'), had.seen);
      expect(now.source, contains('I love #strong[the sea] here.'));
      expect(now.source, contains('attribution: [loc. 5])[the sea at night]'));
    });

    test('a note goes behind the passage and what was written after it', () {
      final had = page('I love #strong[the sea] here.');
      final mine = had.source.replaceFirst(
        '5])[the sea]',
        '5])[the sea] So true',
      );
      final now = addHighlights(
        mine,
        _book('$sea${clip('Note', '6', 'nice')}'),
        had.seen,
      );
      expect(now.source, contains('I love #strong[the sea] here.'));
      expect(now.source, contains('5])[the sea] So true\n\n*Note:* nice\n'));
    });

    test('a passage they quoted themselves is still imported', () {
      final had = page('#strong[the moon]');
      final moon = clip('Highlight', '9', 'the moon');
      expect(addHighlights(had.source, _book('$sea$moon'), had.seen).added, 1);
    });

    test('new passages stay out of the generated Related block', () {
      final had = page('Mine.');
      const related = '// tylog:auto-related\n== Related\n- #x[Other]\n';
      final now = addHighlights(
        '${had.source}\n$related',
        _book('$sea${clip('Highlight', '9', 'the moon')}'),
        had.seen,
      );
      expect(now.source, endsWith('[the moon]\n\n$related'));
    });

    test('a page with Windows line ends keeps one section', () {
      final had = page('Mine.');
      final now = addHighlights(
        had.source.replaceAll('\n', '\r\n'),
        _book('$sea${clip('Highlight', '9', 'the moon')}'),
        had.seen,
      );
      expect('== Highlights'.allMatches(now.source), hasLength(1));
    });
  });

  test('a word marked inside a marked sentence is its own passage', () {
    const info = '- Your Highlight on page 12 | x';
    final book = _book(
      _entry('Tides', info, 'ebb') +
          _entry('Tides', info, 'The ebb came late.'),
    );
    expect(book.highlights, hasLength(2));
  });

  test('a damaged number does not lose the file', () {
    final book = _book(
      _entry('Tides', '- Your Highlight on Location ${'9' * 30}-5 | x', 'one') +
          _entry('Tides', '- Your Highlight on Location 5 | x', 'two'),
    );
    expect(book.highlights, hasLength(2));
  });

  test('a whole library on one page is read in seconds', () {
    final watch = Stopwatch()..start();
    final book = _book(
      [
        for (var i = 0; i < 3000; i++)
          _entry(
            'Tides',
            '- Your Highlight on page 1 | x',
            '$i ${'word ' * 60}',
          ),
      ].join(),
    );
    final first = addHighlights(null, book, const {});
    expect(addHighlights(first.source, book, const {}).added, 0);
    expect(watch.elapsed, lessThan(const Duration(seconds: 20)));
  });

  test('books that only look alike stay apart', () {
    const info = '- Your Highlight on page 1 | x';
    final file = parseHighlights(
      _entry('!!! (Velmar, Ona)', info, 'a') +
          _entry('??? (Velmar, Ona)', info, 'b') +
          _entry('Poems (Reel, Tomas)', info, 'c'),
    );
    expect(file.books, hasLength(3));
    NoteRef poems(String path, String? author) => NoteRef(
      id: 'mine',
      path: path,
      title: 'Poems',
      kind: 'book',
      outgoingLinks: const [],
      properties: {'author': ?author},
    );
    NoteRef? found(NoteRef note) => bookPage([note], file.books.last);
    expect(found(poems('notes/p.typ', 'Ona Velmar')), isNull);
    expect(found(poems('ext/shared/p.typ', 'Tomas Reel')), isNull);
    expect(found(poems('notes/p.typ', 'T. Reel')), isNotNull);
    expect(found(poems('notes/p.typ', 'Reel, Tomas; Quist, Ida')), isNotNull);
    expect(found(poems('notes/p.typ', 'Tomas Quist')), isNull);
    expect(found(poems('notes/p.typ', 'O. Reel')), isNull);
    expect(found(poems('notes/p.typ', null)), isNotNull);
  });

  test('a book page the reader already has is used', () {
    final book = _book('Highlight,Title\nA,Tides\n');
    final own = scanNote(
      'notes/tides.typ',
      replaceNoteHeader(
        '',
        const NoteMetadataDraft(id: 'mine', title: 'tides', kind: 'book'),
      ),
    );
    final other = scanNote(
      'notes/x.typ',
      replaceNoteHeader(
        '',
        const NoteMetadataDraft(id: 'x', title: 'Tides', kind: 'place'),
      ),
    );
    expect(bookPage([other, own], book)?.path, 'notes/tides.typ');
    expect(bookPage([other], book), isNull);
  });
}
