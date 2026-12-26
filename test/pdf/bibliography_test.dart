import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/bibliography.dart';

void main() {
  test('Hayagriva YAML entries are validated and sorted', () {
    final entries = parseHayagrivaBibliography('''
smith-2026:
  type: article
  title: Research Infrastructure
alpha:
  type: book
  title: Foundations
''');
    expect(entries.map((entry) => entry.key), ['alpha', 'smith-2026']);
    expect(entries.last.title, 'Research Infrastructure');
  });

  test('Hayagriva entries require type and title', () {
    expect(
      () => parseHayagrivaBibliography('broken:\n  title: Missing type\n'),
      throwsFormatException,
    );
  });

  group('parseBibtexBibliography', () {
    test('parses BBT-style entries with braces, quotes, and bare values', () {
      final entries = parseBibtexBibliography('''
@comment{jabref-meta: databaseType:biblatex;}
@string{acm = {ACM Press}}
@article{smith:2026word,
  title = {The {BIG} Solar Desalination Result},
  author = {Smith, Jane and Doe, John},
  year = 2026,
  journaltitle = {Nature},
}
@book(ivanov_2025,
  title = "Исследование памяти",
  author = {Пётр Иванов},
  date = {2025-03-01},
)
''');
      expect(entries.map((e) => e.key), ['ivanov_2025', 'smith:2026word']);
      final smith = entries.last;
      expect(smith.title, 'The BIG Solar Desalination Result');
      expect(smith.author, 'Smith');
      expect(smith.year, '2026');
      expect(smith.type, 'article');
      expect(smith.source, 'zotero');
      final ivanov = entries.first;
      expect(ivanov.title, 'Исследование памяти');
      expect(ivanov.author, 'Иванов');
      expect(ivanov.year, '2025');
    });

    test('skips malformed entries instead of throwing', () {
      final entries = parseBibtexBibliography('''
@article{broken-no-title,
  author = {Nobody},
}
@garbage
@article{ok,
  title = {Fine},
}
''');
      expect(entries.map((e) => e.key), ['ok']);
      expect(entries.single.type, 'article');
    });

    test('empty input yields no entries', () {
      expect(parseBibtexBibliography(''), isEmpty);
    });
  });

  test('a key already in another bib file is dropped so both compile', () async {
    const zotero =
        '@article{hitch2005,\n  title = {Zotero copy {A}},\n  year = {2005}\n}\n\n'
        '@book{only,\n  title = {Only here},\n  year = {2020}\n}\n';
    const project =
        '@article{hitch2005,\n  title = {Project copy},\n  year = {2005}\n}\n';
    expect(bibtexKeys(project), {'hitch2005'});
    final deduped = withoutBibtexKeys(zotero, bibtexKeys(project));
    expect(bibtexKeys(deduped), {'only'});
    expect(withoutBibtexKeys(zotero, {}), zotero);

    if ((await Process.run('typst', ['--version'])).exitCode != 0) return;
    final dir = await Directory.systemTemp.createTemp('bib-dedupe');
    addTearDown(() => dir.delete(recursive: true));
    await File('${dir.path}/z.bib').writeAsString(deduped);
    await File('${dir.path}/p.bib').writeAsString(project);
    await File(
      '${dir.path}/main.typ',
    ).writeAsString('@hitch2005 @only\n#bibliography(("z.bib", "p.bib"))\n');
    final result = await Process.run('typst', [
      'compile',
      '${dir.path}/main.typ',
      '${dir.path}/out.pdf',
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  });
}
