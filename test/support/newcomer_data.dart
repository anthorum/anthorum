// What is on the made-up phone of the newcomer role: a trip that two friends
// planned, a book that was added to it, and two files.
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
