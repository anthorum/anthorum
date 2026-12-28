// What is on the made-up phone of the newcomer role: a trip that two friends
// planned, a book that was added to it, two files, and the pages of the jobs
// about what the app does and knows by itself.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/vault.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/book_import.dart';
import 'package:archive/archive.dart';

/// Long, as a person names it: deleting it asks for the whole of it on 0.50.1.
const tripName = 'Bergen with Oskar, spring 2027';

/// Words that are only on the trip's own pages.
const tripSays = [
  'Four days in Bergen',
  'breakfast at eight',
  'Wooden houses',
  'every half hour',
  'Open until three',
  'Oskar pays',
  'two chargers',
  'a sandwich',
];

/// The first words of the e-book.
const bookBegins = 'The cat had lived in the lighthouse';

String _page(String id, String title, String body, {String kind = 'note'}) =>
    '#import "/_system/anthorum.typ" as anthorum\n'
    '#show: anthorum.note.with(id: "$id", title: "$title", kind: "$kind")\n\n'
    '= $title\n\n$body\n';

/// The shared trip: eight pages, and with [book] a manual of 40 chapters that
/// was added to it later, written as the app's own import writes it.
Future<void> writeTrip(Directory folder, {required bool book}) async {
  final vault = Vault(folder);
  await vault.ensureCreated();
  // Named as people name pages: nothing on the list says "trip".
  final pages = {
    'start': ('Start', 'Four days in Bergen with Oskar, in April.'),
    'days': (
      'Days',
      'Monday: land at 14:10, bus to the hotel by the harbour.\n\n'
          'Tuesday: breakfast at eight, the ferry leaves at 09:40 from '
          'pier 3.\n\n'
          'Wednesday: walk up the hill, soup in the old town.\n\n'
          'Thursday: fly home at 17:25.',
    ),
    'old-town': ('Old town', 'Wooden houses, a bakery on the corner.'),
    'hill': ('The hill', 'The train up runs every half hour.'),
    'fish-market': ('Fish market', 'Open until three.'),
    'budget': ('Budget', 'Oskar pays the ferry.'),
    'packing-list': ('Packing list', 'Rain coats, two chargers.'),
    'fjord': ('Fjord, half a day by boat', 'Warm clothes, a sandwich.'),
  };
  for (final MapEntry(key: id, value: (title, body)) in pages.entries) {
    await vault.saveNote('notes/$title.typ', _page(id, title, body));
  }
  await createGroupSpace(
    vault.storage,
    const GroupSpace(
      id: 'bergen',
      name: tripName,
      members: [GroupMember(id: 'me', name: 'Me')],
    ),
  );
  await vault.storage.writeText(groupMePath, jsonEncode({'id': 'me'}));
  if (!book) return;
  const title = 'Heat pump manual', id = 'heat-pump-manual';
  final pagesOfBook = bookPages(
    BookSource(
      title: title,
      docs: [
        for (var i = 1; i <= 40; i++)
          (
            name: 'd$i',
            body: BookNode(
              'body',
              children: [
                BookNode('h1', children: [BookNode.text('$i Section')]),
                for (var k = 0; k < 80; k++)
                  BookNode(
                    'p',
                    children: [
                      BookNode.text(
                        'Made-up text number $k of section $i, long enough to '
                        'count as a paragraph of a chapter of its own. ',
                      ),
                    ],
                  ),
              ],
            ),
          ),
      ],
      toc: [
        for (var i = 1; i <= 40; i++)
          (title: '$i Section', target: 'd$i', depth: 0),
      ],
    ),
    id: id,
  );
  const path = 'notes/$title.typ';
  await vault.saveNote(
    path,
    _page(id, title, '').replaceFirst('kind: "note"', 'kind: "paper"'),
  );
  for (var i = 0; i < pagesOfBook.chapters.length; i++) {
    await vault.saveNote(
      'notes/books/${pagesOfBook.folderName}/${pagesOfBook.chapterFile(i)}',
      pagesOfBook.chapterSource(i, id, title),
    );
  }
  await vault.saveNote(
    path,
    pagesOfBook.bookSource(await vault.readText(path)),
  );
}

/// "The Lighthouse Cat", an EPUB of six chapters.
Uint8List lighthouseCat() {
  String page(String body) =>
      '<html xmlns="http://www.w3.org/1999/xhtml" '
      'xmlns:epub="http://www.idpf.org/2007/ops"><body>$body</body></html>';
  const names = ['Fog', 'The boat', 'A visitor', 'Storm', 'The lamp', 'Spring'];
  final files = {
    'mimetype': 'application/epub+zip',
    'META-INF/container.xml':
        '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
        '<rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>',
    'OPS/book.opf':
        '<package xmlns="http://www.idpf.org/2007/opf" version="3.0">'
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
        '<dc:title>The Lighthouse Cat</dc:title><dc:creator>Nora Field</dc:creator>'
        '<dc:language>en</dc:language></metadata><manifest>'
        '<item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/>'
        '${[for (var i = 1; i <= names.length; i++) '<item id="c$i" href="c$i.xhtml" media-type="application/xhtml+xml"/>'].join()}'
        '</manifest><spine>'
        '${[for (var i = 1; i <= names.length; i++) '<itemref idref="c$i"/>'].join()}'
        '</spine></package>',
    'OPS/nav.xhtml': page(
      '<nav epub:type="toc"><ol>'
      '${[for (final (i, name) in names.indexed) '<li><a href="c${i + 1}.xhtml">$name</a></li>'].join()}'
      '</ol></nav>',
    ),
    for (final (i, name) in names.indexed)
      'OPS/c${i + 1}.xhtml': page(
        '<h1>$name</h1><p>${i == 0 ? '$bookBegins for nine winters.' : 'It was a quiet morning.'}</p>'
        '<p>${'The lamp on the harbour wall was lit again. ' * 120}</p>',
      ),
  };
  final archive = Archive();
  for (final MapEntry(:key, :value) in files.entries) {
    final bytes = utf8.encode(value);
    archive.addFile(ArchiveFile(key, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

/// "Boiler manual", a PDF of three pages with a line of text on each.
Uint8List boilerManual() {
  const pages = 3;
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Count $pages /Kids '
        '[${[for (var i = 0; i < pages; i++) '${4 + i * 2} 0 R'].join(' ')}] >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    for (var i = 0; i < pages; i++) ...[
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 420 595] '
          '/Resources << /Font << /F 3 0 R >> >> /Contents ${5 + i * 2} 0 R >>',
      () {
        final text =
            'BT /F 22 Tf 40 520 Td (Boiler manual, page ${i + 1}) Tj '
            '/F 12 Tf 0 -40 Td (Turn the knob to the left to switch it on.) Tj ET';
        return '<< /Length ${text.length} >>\nstream\n$text\nendstream';
      }(),
    ],
  ];
  final pdf = StringBuffer('%PDF-1.4\n');
  final places = <int>[];
  for (final (i, object) in objects.indexed) {
    places.add(pdf.length);
    pdf.write('${i + 1} 0 obj\n$object\nendobj\n');
  }
  final table = pdf.length;
  pdf.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final place in places) {
    pdf.write('${'$place'.padLeft(10, '0')} 00000 n \n');
  }
  pdf.write(
    'trailer << /Size ${objects.length + 1} /Root 1 0 R >>\n'
    'startxref\n$table\n%%EOF\n',
  );
  return ascii.encode('$pdf');
}

/// The messy vault of the newcomer jobs: the shared trip with its page in the
/// Library, the manual of 40 chapters and 300 pages of a life besides.
Future<void> writeMessyVault(Directory folder) async {
  await writeTrip(folder, book: true);
  final vault = Vault(folder);
  await vault.saveNote(
    'notes/$tripPage.typ',
    _page('bergen-trip', tripPage, 'Our trip in April.', kind: 'trip'),
  );
  for (final name in ['Days', 'Old town', 'Packing list']) {
    final path = 'notes/$name.typ';
    await vault.saveNote(
      path,
      (await vault.readText(path)).replaceFirst(
        'kind: "note"',
        'kind: "note", properties: ("part_of": ("bergen-trip",))',
      ),
    );
  }
  const subjects = ['Idea', 'Recipe', 'Meeting', 'Garden', 'Letter', 'List'];
  for (var i = 0; i < 300; i++) {
    final title = '${subjects[i % subjects.length]} ${i + 1}';
    await vault.saveNote(
      'notes/$title.typ',
      _page('p$i', title, 'A few made-up lines about $title.'),
    );
  }
}

/// The page that stands for the whole trip.
const tripPage = 'Trip to Bergen';

/// The vault of a new user: nothing is switched on, and pages written later
/// switch nothing on either (CX.2).
Future<Vault> _ownVault(Directory folder) async {
  final vault = Vault(folder);
  await vault.ensureCreated();
  await applyInferredExtensions(vault.storage, const {});
  return vault;
}

DateTime get _yesterday => DateTime.now().subtract(const Duration(days: 1));

String _day(DateTime when) => when.toIso8601String().substring(0, 10);

/// Yesterday's daily page.
String get yesterdayPath {
  final day = _day(_yesterday);
  return 'daily/${day.substring(0, 4)}/${day.substring(5, 7)}/$day.typ';
}

String _yesterdayPage(String body) =>
    '${emptyDailyTemplate(yesterdayPath)}$body';

/// A table as typed in another app: the repair engine asks before it changes it.
Future<void> writeQuestion(Directory folder) async {
  final vault = await _ownVault(folder);
  await vault.saveNote(
    yesterdayPath,
    _yesterdayPage(
      'Prices at the market.\n\n'
      '| apples | 2 euros |\n'
      '| pears | 3 euros |\n',
    ),
  );
}

/// Yesterday's page as its writer typed it.
String get shoppingAsWritten =>
    _yesterdayPage('# Shopping\n\n- bread\n- milk\n- coffee\n');

/// Yesterday's page, with its heading already corrected by the repair engine
/// this morning, written down as the app does it.
Future<void> writeTakeback(Directory folder) async {
  final vault = await _ownVault(folder);
  final path = yesterdayPath, source = shoppingAsWritten;
  await vault.saveNote(path, source);
  final at = DateTime.now().subtract(const Duration(hours: 3));
  final record = formatRecords(
    detector: 'markdown-heading',
    tier: 1,
    path: path,
    source: source,
    findings: [
      for (final f in pageFormatFindings(source, stem: _day(_yesterday)))
        if (f.code == 'markdown-heading') f,
    ],
    at: at.toIso8601String(),
    device: 'morning',
  ).single;
  var page = source;
  final outcome = await applyHealRecord(
    record,
    read: (_) async => page,
    write: (_, change) async {
      page = change(page);
      await vault.saveNote(path, page);
      return true;
    },
    append: (rows) => appendHealRecords(vault.storage, 'morning', rows),
    status: 'applied',
    device: 'morning',
    now: at,
  );
  if (outcome != HealOutcome.done) throw StateError('Not repaired: $outcome');
}

/// The word that was taken for the page of [wrongPerson].
const wrongName = 'Mum';
const wrongPerson = 'ana-example';

/// A page about Ana Example, and the answer that "Mum" means her.
Future<void> writeWrongName(Directory folder) async {
  final vault = await _ownVault(folder);
  await vault.saveNote(
    'notes/Ana Example.typ',
    _page(wrongPerson, 'Ana Example', 'Works at the library.', kind: 'person'),
  );
  final when = DateTime.now().subtract(const Duration(days: 9));
  await vault.saveNote(
    yesterdayPath,
    _yesterdayPage(
      'Called #anthorum.ref-note("$wrongPerson")[$wrongName] in the evening.\n',
    ),
  );
  await vault.storage.createDirectory(enrichFeedbackDir);
  await vault.storage.appendBytes(
    '$enrichFeedbackDir/before.jsonl',
    utf8.encode(
      '${jsonEncode(EnrichFeedback(surface: wrongName, entity: wrongPerson, accepted: true, note: yesterdayPath, at: when.toUtc().toIso8601String(), proposedBy: 'user'))}\n',
    ),
  );
}

/// Ten Norwegian words as cards, written the way the app reads them.
Future<void> writeQuiz(Directory folder) async {
  final vault = await _ownVault(folder);
  const words = [
    ('takk', 'thank you'),
    ('hus', 'house'),
    ('vann', 'water'),
    ('brød', 'bread'),
    ('bok', 'book'),
    ('katt', 'cat'),
    ('båt', 'boat'),
    ('fjell', 'mountain'),
    ('regn', 'rain'),
    ('venn', 'friend'),
  ];
  await vault.saveNote(
    'notes/Norwegian words.typ',
    _page(
      'norwegian-words',
      'Norwegian words',
      [for (final (front, back) in words) '$front :: $back'].join('\n\n'),
    ).replaceFirst('kind: "note"', 'kind: "note", tags: ("flashcards",)'),
  );
}

/// A person, two parents and four grandparents, a page each.
Future<void> writeFamily(Directory folder) async {
  final vault = await _ownVault(folder);
  const people = {
    'Kim Example': ['Ana Example', 'Peter Example'],
    'Ana Example': ['Lena Sample', 'Otto Sample'],
    'Peter Example': ['Greta Example', 'Henrik Example'],
    'Lena Sample': <String>[],
    'Otto Sample': <String>[],
    'Greta Example': <String>[],
    'Henrik Example': <String>[],
  };
  String id(String name) => name.toLowerCase().replaceAll(' ', '-');
  for (final MapEntry(key: name, value: parents) in people.entries) {
    var page = _page(id(name), name, 'About $name.', kind: 'person');
    if (parents.isNotEmpty) {
      final links = parents.map((p) => '"[[${id(p)}|$p]]"').join(', ');
      page = page.replaceFirst(
        'kind: "person"',
        'kind: "person", properties: ("parents": ($links))',
      );
    }
    await vault.saveNote('notes/$name.typ', page);
  }
}
