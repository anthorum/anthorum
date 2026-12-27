import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/src/values.dart';

void main() {
  // A backtick opened raw text and `<x>` became a label, so a title or label
  // with them broke or emptied the note (W45.27).
  const text = r'a `b` <c> \ # [d] $e$ *f* _g_ @h ```';

  test('escaped text reads back unchanged', () {
    expect(unescapeMarkup(escapeMarkup(text)), text);
    // A chapter's name on the page of its book: `1\. Moss` was shown.
    for (final title in ['1. Moss', '- a', '= b', '/ c', 'http://d ~ e']) {
      expect(unescapeMarkup(escapeProse(title)), title);
    }
  });

  test('escaped text compiles as a heading', () async {
    if ((await Process.run('typst', ['--version'])).exitCode != 0) return;
    final root = await Directory.systemTemp.createTemp('escape_markup_');
    addTearDown(() => root.delete(recursive: true));
    final page = File('${root.path}/page.typ')
      ..writeAsStringSync('= ${escapeMarkup(text)}\n');
    final result = await Process.run('typst', [
      'compile',
      page.path,
      '${root.path}/page.pdf',
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
  });

  // Two slashes start a comment in Typst, also in the middle of a sentence.
  test('slashes stay text, a web address stays a link', () {
    for (final value in ['see // later', 'c//d', 'a /* b', '*//', '/// x']) {
      expect(unescapeMarkup(escapeMarkup(value)), value);
      expect(unescapeMarkup(escapeProse(value)), value);
    }
    expect(escapeMarkup('see // later'), r'see \// later');
    expect(escapeMarkup('a /* b'), r'a /\* b');
    const address = 'https://example.org/a//b and http://example.org';
    expect(escapeMarkup(address), address);
    // A backslash in the address ended the link there.
    for (final address in [
      'https://example.org/my_file',
      'https://example.org/@ada/~b#part',
    ]) {
      expect(escapeMarkup('see $address'), 'see $address');
      expect(escapeMarkup(address, tilde: true), address);
    }
    expect(
      escapeMarkup('(https://example.org/a_b)//c', tilde: true),
      r'(https://example.org/a_b)\//c',
    );
    expect(escapeProse('http://example.org'), r'http:\//example.org');
  });

  test('a cell with slashes compiles', () async {
    if ((await Process.run('typst', ['--version'])).exitCode != 0) return;
    final root = await Directory.systemTemp.createTemp('escape_slashes_');
    addTearDown(() => root.delete(recursive: true));
    final cells = ['see // later', 'c//d', 'a /* b', 'ftp://x', 'a"//b'];
    final page = File('${root.path}/page.typ')
      ..writeAsStringSync(
        '#table(columns: 1, '
        '${cells.map((c) => '[${escapeMarkup(c)}]').join(', ')})\n',
      );
    final result = await Process.run('typst', [
      'compile',
      page.path,
      '${root.path}/page.pdf',
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
  });
}
