import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_core/book_import.dart';
import 'package:anthorum_core/anthorum_core.dart' show HighlightedBook;
import 'package:archive/archive.dart';
import 'package:test/test.dart';

Uint8List _zip(Map<String, String> files) {
  final archive = Archive();
  for (final MapEntry(:key, :value) in files.entries) {
    final bytes = utf8.encode(value);
    archive.addFile(ArchiveFile(key, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

const _container =
    '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
    '<rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>';

String _opf(int chapters) =>
    '''
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:title>Tides</dc:title><dc:creator>Ona Velmar</dc:creator>
<dc:language>en</dc:language></metadata>
<manifest>
<item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/>
${[for (var i = 1; i <= chapters; i++) '<item id="c$i" href="c$i.xhtml" media-type="application/xhtml+xml"/>'].join('\n')}
</manifest>
<spine>${[for (var i = 1; i <= chapters; i++) '<itemref idref="c$i"/>'].join()}</spine>
</package>''';

String _page(String body) =>
    '<html xmlns="http://www.w3.org/1999/xhtml" '
    'xmlns:epub="http://www.idpf.org/2007/ops"><body>$body</body></html>';

// Long enough to be a page of its own.
final _filler =
    '<p>${'The lamp on the harbour wall was lit again. ' * 120}</p>';

Uint8List _epub({Map<String, String> more = const {}}) => _zip({
  'mimetype': 'application/epub+zip',
  'META-INF/container.xml': _container,
  'OPS/book.opf': _opf(2),
  'OPS/nav.xhtml': _page(
    '<nav epub:type="toc"><ol><li><a href="c1.xhtml">Fog</a></li>'
    '<li><a href="c2.xhtml">Harbour</a></li></ol></nav>',
  ),
  'OPS/c1.xhtml': _page(
    '<h1>Fog</h1><p>It <em>began</em> with #fog and \$5'
    '<a epub:type="noteref" href="#n1">1</a>.</p>$_filler'
    '<p>See <a href="c2.xhtml">the harbour</a>.</p>'
    '<aside epub:type="footnote" id="n1"><p>A cold one.</p></aside>',
  ),
  'OPS/c2.xhtml': _page(
    '<h1>Harbour</h1><table><tr><th>Boat</th><th>Crew</th></tr>'
    '<tr><td>Ona</td><td>2</td></tr></table>$_filler',
  ),
  ...more,
});

PdfPageLetters _pdfPage(
  List<({String text, double x, double y, double size})> lines,
) {
  final text = StringBuffer();
  final boxes = <PdfBox>[];
  for (final line in lines) {
    for (var i = 0; i < line.text.length; i++) {
      final left = line.x + i * line.size * .5;
      boxes.add((
        left: left,
        top: line.y + line.size * .7,
        right: left + line.size * .5,
        bottom: line.y,
      ));
    }
    text.write(line.text);
    // A line end is a letter without a box.
    text.write('\n');
    boxes.add((left: 0, top: 0, right: 0, bottom: 0));
  }
  return (width: 400, height: 600, text: '$text', boxes: boxes);
}

void main() {
  test('an EPUB becomes a book page and a page per chapter', () {
    final pages = bookPages(readBook(_epub(), 'tides.epub'));
    // The id highlights from the same book use.
    expect(pages.id, HighlightedBook('Tides', 'Ona Velmar').id);
    expect([for (final it in pages.chapters) it.title], ['Fog', 'Harbour']);

    final first = pages.chapterSource(0, pages.id, 'Tides');
    expect(first, contains('kind: "chapter"'));
    expect(first, contains('"part_of": ("[[${pages.id}|Tides]]",)'));
    expect(first, contains(r'It _began_ with \#fog and \$5'));
    expect(first, contains('#footnote[A cold one.]'));
    expect(first, contains('ref-note("${pages.id}-002")[the harbour]'));
    expect(first, contains('Next: '));
    // The app takes a page's first heading for its title.
    expect(first, contains(')\n\n= Fog\n\n'));

    final second = pages.chapterSource(1, pages.id, 'Tides');
    expect(second, contains('table.header([Boat], [Crew])'));
    expect(second, isNot(contains('Next: ')));

    final book = pages.bookSource(null, original: pages.originalPath('epub'));
    expect(book, contains('kind: "book"'));
    expect(book, contains('"author": "Ona Velmar"'));
    expect(book, contains('[Original EPUB]'));
    expect(book, contains('ref-note("${pages.id}-001")[Fog]'));
  });

  test('a list as long as a book part goes over several pages', () {
    for (final tag in ['ul', 'ol']) {
      final items = [
        for (var i = 1; i <= 2000; i++)
          '<li>Entry $i, ${'with many words about the sea ' * 3}</li>',
      ].join();
      final pages = bookPages(
        readBook(
          _epub(
            more: {
              'OPS/c2.xhtml': _page('<h1>Harbour</h1><$tag>$items</$tag>'),
            },
          ),
          'tides.epub',
        ),
      );
      final text = [
        for (var i = 0; i < pages.chapters.length; i++)
          pages.chapterSource(i, pages.id, 'Tides'),
      ];
      expect(text.every((page) => page.length < 65000), isTrue);
      final all = text.join();
      for (final i in [1, 777, 2000]) {
        expect('Entry $i,'.allMatches(all), hasLength(1));
      }
      // Each run after the first names its number.
      for (final run in RegExp(
        r'^(\d+)\. Entry (\d+),',
        multiLine: true,
      ).allMatches(all)) {
        expect(run[1], run[2]);
      }
      expect(
        all.contains(RegExp(r'^\d+\. Entry', multiLine: true)),
        tag == 'ol',
      );
    }
  });

  test('chapters go above the highlights a page has already', () {
    final pages = bookPages(readBook(_epub(), 'tides.epub'));
    for (final heading in ['== Highlights', '= Marked passages']) {
      final book = pages.bookSource('= Tides\n\nMine.\n\n$heading\n\nOne.\n');
      expect(book.indexOf('Mine.'), lessThan(book.indexOf('== Chapters')));
      expect(book.indexOf('== Chapters'), lessThan(book.indexOf(heading)));
      expect(book, endsWith('One.\n'));
    }
  });

  test('only what is added gets the new place of a file', () {
    final pages = bookPages(readBook(_epub(), 'tides.epub'));
    const mine = '= Tides\n\n#image("/assets/mine.png")\n';
    final book = pages.bookSource(
      mine,
      original: 'assets/mine.png.epub',
      place: (added) => added.replaceAll('assets/mine', 'assets/other'),
    );
    expect(book, startsWith(mine.trim()));
    expect(book, contains('assets/other.png.epub'));
  });

  test('a locked book, a broken one and another file say why', () {
    Matcher problem(String part) => throwsA(
      isA<BookProblem>().having((it) => it.message, 'message', contains(part)),
    );
    final locked = _epub(
      more: {
        'META-INF/encryption.xml':
            '<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
            '<EncryptedData xmlns="http://www.w3.org/2001/04/xmlenc#">'
            '<EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes128-cbc"/>'
            '<CipherData><CipherReference URI="OPS/c1.xhtml"/></CipherData>'
            '</EncryptedData></encryption>',
      },
    );
    expect(() => readBook(locked, 'tides.epub'), problem('copy-protected'));
    expect(
      () => readBook(Uint8List.fromList([1, 2, 3]), 'tides.epub'),
      throwsA(isA<BookProblem>()),
    );
    expect(
      () => readBook(Uint8List.fromList(utf8.encode('Hello')), 'a.mobi'),
      throwsA(isA<BookProblem>()),
    );
  });

  test('an FB2 book, also in a zip', () {
    final fb2 =
        '''
<?xml version="1.0" encoding="utf-8"?>
<FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0" xmlns:l="http://www.w3.org/1999/xlink">
<description><title-info><author><first-name>Ona</first-name><last-name>Velmar</last-name></author>
<book-title>Tides</book-title><lang>en</lang></title-info></description>
<body><section><title><p>Fog</p></title><p>It <emphasis>began</emphasis><a l:href="#n1" type="note">1</a>.</p>$_filler</section>
<section><title><p>Harbour</p></title><poem><stanza><v>Boats out</v><v>Boats in</v></stanza></poem>$_filler</section></body>
<body name="notes"><section id="n1"><title><p>1</p></title><p>A cold one.</p></section></body>
</FictionBook>'''
            .trim();
    for (final (bytes, name) in [
      (Uint8List.fromList(utf8.encode(fb2)), 'tides.fb2'),
      (_zip({'tides.fb2': fb2}), 'tides.fb2.zip'),
    ]) {
      final pages = bookPages(readBook(bytes, name));
      expect(pages.id, HighlightedBook('Tides', 'Ona Velmar').id);
      expect([for (final it in pages.chapters) it.title], ['Fog', 'Harbour']);
      expect(
        pages.chapters.first.body,
        contains('_began_#footnote[A cold one.]'),
      );
      expect(pages.chapters.last.body, contains('Boats out \\\nBoats in'));
    }
  });

  // Made-up text, written with pandoc and Calibre.
  for (final name in ['made-up.mobi', 'made-up.azw3']) {
    test('a Kindle book: $name', () {
      final pages = bookPages(
        readBook(File('test/fixtures/books/$name').readAsBytesSync(), name),
      );
      expect(pages.source.title, 'The Made-up Book: a test');
      expect(pages.source.author, 'Ana Example, Rui Sample');
      expect(pages.source.language, 'pt');
      expect(pages.pictures, hasLength(1));
      final body = [for (final it in pages.chapters) it.body].join('\n');
      expect(body, contains('_a dark_ and *stormy* night'));
      expect(body, contains('#footnote[A note with _style_'));
      expect(body, contains('[b\\*], [2]'));
      expect(body, contains('- two with _em_\n\n  second paragraph'));
      // One quote for each paragraph.
      expect('#quote('.allMatches(body), hasLength(2));
      expect(body, contains('"/${pages.pictures.keys.single}"'));
    });
  }

  test('a PDF reflows: headings, joined lines, no page numbers', () {
    PdfPageLetters page(int number, String heading) => _pdfPage([
      (text: heading, x: 50, y: 540, size: 20),
      for (var i = 0; i < 12; i++)
        (
          text: i == 11
              ? 'and the boats came in.'
              : i == 3
              ? 'the lamp was lit on the har-'
              : i == 4
              ? 'bour wall, as every evening, and'
              : 'the fog stayed over the water and',
          x: 50,
          y: 500 - i * 14,
          size: 10,
        ),
      (text: 'Tides', x: 50, y: 580, size: 8),
      (text: '$number', x: 200, y: 20, size: 8),
    ]);
    final read = reflowPdf([
      page(1, 'Fog'),
      page(2, 'Harbour'),
      page(3, 'Lamps'),
      page(4, 'Boats'),
    ]);
    final pages = bookPages(
      BookSource(title: 'Tides', docs: read.docs, toc: read.toc),
      id: 'paper-1',
    );
    final body = [for (final it in pages.chapters) it.body].join('\n');
    expect(pages.chapters.first.id, 'paper-1-001');
    expect(
      body,
      contains('lit on the harbour wall, as every evening, and the'),
    );
    expect(body, contains('Harbour'));
    expect(body, isNot(contains('Tides')));
    expect(body, isNot(matches(RegExp(r'^\d$', multiLine: true))));
  });

  test('a printed list of contents is no empty page', () {
    PdfPageLetters text(String heading) => _pdfPage([
      (text: heading, x: 50, y: 540, size: 20),
      for (var i = 0; i < 30; i++)
        (
          text: 'the fog stayed over the water and the boats came in late.',
          x: 50,
          y: 500 - i * 14,
          size: 10,
        ),
    ]);
    final contents = _pdfPage([
      (text: 'Contents', x: 50, y: 540, size: 20),
      for (final (i, name) in ['Morning', 'Harbour', 'Lamps'].indexed)
        (
          text: '$name ........................ ${i + 2}',
          x: 50,
          y: 500 - i * 14,
          size: 10,
        ),
    ]);
    for (final outline in [
      const <PdfOutlineEntry>[],
      const [
        (title: 'Contents', page: 0, depth: 0),
        (title: 'Morning', page: 1, depth: 0),
        (title: 'Harbour', page: 2, depth: 0),
        (title: 'Lamps', page: 3, depth: 0),
      ],
      const [
        (title: 'Morning', page: 1, depth: 0),
        (title: 'Harbour', page: 2, depth: 0),
        (title: 'Lamps', page: 3, depth: 0),
      ],
    ]) {
      final read = reflowPdf(
        [
          contents,
          for (final name in ['Morning', 'Harbour', 'Lamps']) ...[
            text(name),
            for (var i = 0; i < 4; i++) text('More of $name'),
          ],
        ],
        outline: outline.isEmpty
            ? outline
            : [
                for (final it in outline)
                  (
                    title: it.title,
                    page: it.page == 0 ? 0 : (it.page - 1) * 5 + 1,
                    depth: 0,
                  ),
              ],
      );
      final pages = bookPages(
        BookSource(title: 'Tides', docs: read.docs, toc: read.toc),
        id: 'paper-1',
      );
      final titles = [for (final it in pages.chapters) it.title];
      expect(titles, isNot(contains('Contents')), reason: '${outline.length}');
      expect(titles.join(' '), contains('Harbour'));
      expect([for (final it in pages.contents) it.title], titles);
    }
  });

  test('a PDF of pictures only says so', () {
    expect(
      () => reflowPdf([
        (width: 400.0, height: 600.0, text: '', boxes: const <PdfBox>[]),
      ]),
      throwsA(isA<BookProblem>()),
    );
  });

  BookPages one(String body, {Map<String, String> more = const {}}) =>
      bookPages(
        readBook(
          _zip({
            'META-INF/container.xml': _container,
            'OPS/book.opf': _opf(1),
            'OPS/c1.xhtml': _page(body),
            ...more,
          }),
          'tides.epub',
        ),
      );

  String text(String body) => one(body).chapters.single.body;

  test('slashes never open a comment or a term', () {
    for (final (body, typst) in [
      ('<p><em>/</em>/</p>', r'#emph[\/]\/'),
      ('<ul><h2>//</h2></ul>', r'#strong[\//]'),
      ('<p><strong><a href="#x">//</a></strong></p>', r'#strong[\//]'),
      ('<p><a href="http://a.org"> / </a></p>', r'[ \/ ]'),
      ('<p><a href="#gone">/</a></p>', r'\/'),
    ]) {
      final written = text(body);
      expect(written, contains(typst), reason: body);
      expect(
        written,
        isNot(contains(RegExp(r'(?<![:\\])/[/*]'))),
        reason: body,
      );
    }
    // A link to nothing leaves no text, and no mark that hides a `/`.
    expect(text('<p>/<a href="#gone"/></p>'), r'\/');
  });

  test('a call is closed off from what follows it', () {
    expect(text('<p><a href="#gone"><em>/</em></a>(x)</p>'), r'#emph[\/]\(x)');
    expect(text('<p><sup>x</sup>.Далее</p>'), r'#super[x]\.Далее');
  });

  test('links in links and notes that point at each other end', () {
    final links = text(
      '<p><a href="http://a.org">a <a href="http://b.org">b</a></a></p>',
    );
    expect('#link('.allMatches(links), hasLength(1));
    final notes = text(
      '<aside id="a">A <a epub:type="noteref" href="#b">2</a></aside>'
      '<aside id="b">B <a epub:type="noteref" href="#a">1</a></aside>'
      '<p>t<a epub:type="noteref" href="#a">1</a></p>',
    );
    expect(notes, 't#footnote[A #footnote[B 1]]');
  });

  test('a note without a printed number keeps its first word', () {
    for (final (marker, note) in [
      ('1', '1990 census.'),
      ('1', '1st edition.'),
      ('1', '1.5 metres.'),
      ('a', 'apparently.'),
    ]) {
      expect(
        text(
          '<p>w<a epub:type="noteref" href="#n">$marker</a></p>'
          '<aside epub:type="footnote" id="n">$note</aside>',
        ),
        'w#footnote[$note]',
        reason: note,
      );
    }
  });

  test('a contents list does not make chapter headings into notes', () {
    final out = text(
      '<p><a href="#c1">I</a></p><h2 id="c1">I</h2><p>The first.</p>',
    );
    expect(out, isNot(contains('#footnote')));
    expect(out, contains('= I'));
  });

  test('nor a short chapter that starts with its heading', () {
    final out = text(
      '<p><a href="#c1">I</a></p>'
      '<section id="c1"><a id="p1"></a><h2>I</h2><p>A poem.</p></section>',
    );
    expect(out, isNot(contains('#footnote')));
    expect(out, contains('A poem.'));
    final picture = text(
      '<p><a href="#c1">I</a></p>'
      '<section id="c1"><h2><img alt=""/></h2><p>I was born.</p></section>',
    );
    expect(picture, isNot(contains('#footnote')));
  });

  test('a section heading with a number of the title stays', () {
    final pages = bookPages(
      readBook(
        _epub(
          more: {
            'OPS/c1.xhtml': _page(
              '<h1>Chapter 1</h1><h2>1</h2><p>Fog.</p>$_filler'
              '<h2>2</h2><p>Rain.</p>',
            ),
            'OPS/nav.xhtml': _page(
              '<nav epub:type="toc"><ol>'
              '<li><a href="c1.xhtml">Chapter 1</a></li>'
              '<li><a href="c2.xhtml">Harbour</a></li></ol></nav>',
            ),
          },
        ),
        'tides.epub',
      ),
    );
    final first = pages.chapterSource(0, pages.id, 'Tides');
    expect(RegExp(r'^=+ 1$', multiLine: true).hasMatch(first), isTrue);
    expect(
      RegExp(r'^=+ Chapter 1$', multiLine: true).allMatches(first).length,
      1,
    );
  });

  test('a footnote keeps its brackets whole', () {
    for (final (note, typst) in [
      ('1 [Latin: x]', r'\[Latin: x\]'),
      ('1[', r'\['),
      ('<sup>1.</sup> Text', 'Text'),
      (r'\', r'\\'),
    ]) {
      expect(
        text(
          '<p>w<a epub:type="noteref" href="#n">1</a></p>'
          '<aside epub:type="footnote" id="n">$note</aside>',
        ),
        'w#footnote[$typst]',
        reason: note,
      );
    }
    // A break before a no-break space would escape the cell's bracket.
    expect(
      text('<table><tr><td>a<br/>&#160;</td><td>b</td></tr></table>'),
      contains('[a], [b]'),
    );
    expect(text(r'<p>a \</p>'), r'a \\');
    // Bold after a backslash, in a heading that loses its bold in a list.
    expect(text(r'<ul><li><h3>\<b>m</b></h3></li></ul>'), r'- *\\m*');
  });

  test('rare line breaks are spaces', () {
    expect(text('<p>a&#x2028;= b&#x85;/ c</p>'), 'a = b / c');
  });

  test('very deep nesting keeps the text', () {
    for (final tag in ['div', 'span', 'blockquote', 'ul']) {
      final body = '${'<$tag>' * 6000}<p>deep</p>${'</$tag>' * 6000}';
      final written = text(body);
      expect(written, contains('deep'), reason: tag);
      expect('#quote('.allMatches(written).length, lessThan(9));
    }
    // Not well formed, so read as a browser would.
    expect(text('${'<span>' * 6000}deep<br>'), contains('deep'));
  });

  test('a tall cell ends the wide cell beside it', () {
    final table = text(
      '<table><tr><td>a</td><td rowspan="2">b</td></tr>'
      '<tr><td colspan="2">c</td></tr></table>',
    );
    expect(table, isNot(contains('colspan')));
    expect(table, contains('[c]'));
  });

  test('a link with a byte that is not UTF-8 does not stop the book', () {
    expect(text('<p><a href="caf%E9.xhtml">menu</a></p>'), 'menu');
  });

  test('a broken picture is left out', () {
    final png = base64.decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAE'
      'hQGAhWpXKwAAAABJRU5ErkJggg==',
    );
    final pages = one(
      '<p>x</p><img src="cut.png"/><img src="bad.png"/><img src="bad.svg"/>'
      '<img src="linked.svg"/><img src="cut.jpg"/><img src="cut.gif"/>'
      '<img src="cut.webp"/>',
      more: {
        // ASCII only, so the zip helper keeps the bytes.
        'OPS/cut.png': 'PNG',
        'OPS/bad.png': String.fromCharCodes(png.take(8)),
        'OPS/bad.svg': '<svg><unclosed',
        'OPS/linked.svg':
            '<svg xmlns="http://www.w3.org/2000/svg"><image href="a.png"/></svg>',
        'OPS/cut.jpg': 'x',
        'OPS/cut.gif': 'GIF89a',
        'OPS/cut.webp': 'RIFF0000WEBP',
      },
    );
    expect(pages.pictures, isEmpty);
    expect(pages.chapters.single.body, 'x');
  });

  test('a short first chapter that names the book is kept', () {
    final pages = bookPages(
      readBook(
        _epub(
          more: {
            'OPS/c1.xhtml': _page('<p>For the one who read Tides first.</p>'),
          },
        ),
        'tides.epub',
      ),
    );
    expect(pages.chapters.first.body, contains('who read Tides first'));
  });

  test('a chapter page is known again after the reader changed it', () {
    final pages = bookPages(readBook(_epub(), 'tides.epub'));
    final page = pages.chapterSource(0, pages.id, 'Tides');
    expect(pages.isChapter('$page\nMy own words.\n', 0), isTrue);
    expect(pages.isChapter(page, 1), isFalse);
  });

  test('a JPEG that is cut in its data is left out', () {
    // Start, frame header, start of the data.
    final head = [
      0xFF, 0xD8, 0xFF, 0xC0, 0, 11, 8, 0, 1, 0, 1, 1, 1, 0x11, 0, //
      0xFF, 0xDA, 0, 8, 1, 1, 0, 0, 0x3F, 0,
    ];
    BookPages book(List<int> bytes) => bookPages(
      BookSource(
        title: 'Tides',
        docs: [
          (
            name: 'a',
            body: BookNode(
              'body',
              children: [
                BookNode('p', children: [BookNode.text('x')]),
                BookNode('img', attrs: {'src': 'a.jpg'}),
              ],
            ),
          ),
        ],
        pictures: {'a.jpg': Uint8List.fromList(bytes)},
      ),
    );
    expect(book(head).pictures, isEmpty);
    expect(book([...head, 1, 2, 3]).pictures, isEmpty);
    expect(book([...head, 1, 2, 0xFF, 0xD9, 0]).pictures, hasLength(1));
  });

  test('one endless paragraph or code block is cut in parts', () {
    final words = 'lamp ' * 30000;
    for (final body in [
      '<p>$words</p>',
      '<p><i>$words</i> end</p>',
      '<pre>${'lamp\n' * 30000}</pre>',
      '<pre>${'l' * 150000}</pre>',
    ]) {
      final pages = one(body);
      expect(pages.chapters.length, greaterThan(2));
      for (final chapter in pages.chapters) {
        expect(chapter.body.length, lessThan(70000));
      }
      expect(
        RegExp('l').allMatches(pages.chapters.map((c) => c.body).join()).length,
        body.contains('lamp') ? 30000 : 150000,
      );
    }
  });
}
