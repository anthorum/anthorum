import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/bibliography.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/thesis/paper_pages.dart';

void main() {
  final entry = HayagrivaEntry(
    key: 'baddeley2000',
    type: 'article',
    title: 'The episodic buffer: a new component of working memory?',
    author: 'Baddeley',
    year: '2000',
  );

  test('matches only a unique PDF by author, year, and title words', () {
    expect(
      matchPdf(entry, [
        'baddeley-2000-episodic-buffer.pdf',
        'tulving-1972-episodic.pdf',
      ]),
      'baddeley-2000-episodic-buffer.pdf',
    );
    expect(
      matchPdf(entry, [
        'baddeley-2000-episodic-buffer.pdf',
        'baddeley-2000-episodic-buffer-copy.pdf',
      ]),
      isNull,
    );
  });

  test('the bib file field wins over guessing, even with another year', () {
    final named = HayagrivaEntry(
      key: 'maistriaux2022iotcarbon',
      type: 'inproceedings',
      title: 'Carbon footprint of battery-powered IoT sensor nodes',
      author: 'Maistriaux',
      year: '2022',
      file: '../articles/maistriaux-2023-carbon-footprint.pdf',
    );
    expect(
      matchPdf(named, ['maistriaux-2023-carbon-footprint.pdf']),
      'maistriaux-2023-carbon-footprint.pdf',
    );
    expect(matchPdf(named, ['other.pdf']), isNull);
  });

  test('cleans BibTeX braces and common LaTeX accents', () {
    expect(cleanBibText(r"{GPS} in {\'e}vora"), 'GPS in évora');
    expect(cleanBibText(r"Louveaux, J\'er\^ome"), 'Louveaux, Jérôme');
    expect(cleanBibText(r'Santos, Jo\~ao A.'), 'Santos, João A.');
    expect(cleanBibText(r'K{\"a}sting'), 'Kästing');
    expect(cleanBibText(r'Rela\c{c}\~ao'), 'Relação');
    expect(cleanBibText(r'Fran\cca'), 'França'); // braces already stripped
    expect(cleanBibText(r"Mart{\'{\i}}nez"), 'Martínez');
    expect(cleanBibText(r'Taylor \& Francis'), 'Taylor & Francis');
  });

  test('paper page compiles and scans as a paper with its citekey', () async {
    final source = paperPageSource(entry, id: '20261128-120000-baddeley2000');
    final note = scanNote('projects/thesis/papers/baddeley2000.typ', source);
    expect(note.kind, 'paper');
    expect(note.properties['citekey'], 'baddeley2000');

    final version = await Process.run('typst', ['--version']);
    if (version.exitCode != 0) return;
    final root = await Directory.systemTemp.createTemp('paper_page_');
    addTearDown(() => root.delete(recursive: true));
    await Directory('${root.path}/_system').create();
    await File('typst/tylog/lib.typ').copy('${root.path}/_system/tylog.typ');
    await File('${root.path}/paper.typ').writeAsString(source);
    final result = await Process.run('typst', [
      'compile',
      '--root',
      root.path,
      '${root.path}/paper.typ',
      '${root.path}/paper.pdf',
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
  });

  test('matchPdf falls back to the citation key for compound names', () {
    HayagrivaEntry entry(String key, String author, String year) =>
        HayagrivaEntry(
          key: key,
          type: 'article',
          title: 'Some title words here',
          author: author,
          year: year,
          source: '',
        );
    final files = [
      'de-clercq-2024-llms-food-production-risks.pdf',
      'de-camargo-2023-low-cost-water-quality-sensors.pdf',
      'ceur-2024-sensorthings-api-smart-farming.pdf',
      'maistriaux-2023-carbon-footprint.pdf',
    ];
    expect(
      matchPdf(entry('declercq2024llms', 'Clercq', '2024'), files),
      files[0],
    );
    expect(
      matchPdf(entry('camargo2023low', 'Camargo', '2023'), files),
      files[1],
    );
    expect(
      matchPdf(entry('ceur2024sensorthings', 'Workshop', '2024'), files),
      files[2],
    );
    expect(
      matchPdf(entry('maistriaux2022iotcarbon', 'Maistriaux', '2022'), files),
      isNull,
    );
  });
}
