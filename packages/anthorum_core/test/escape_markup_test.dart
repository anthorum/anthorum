import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';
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
}
