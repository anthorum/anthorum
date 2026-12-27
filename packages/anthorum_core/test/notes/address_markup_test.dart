import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:anthorum_core/src/scan_archive.dart';
import 'package:anthorum_core/src/table/typst_table.dart';
import 'package:anthorum_core/src/values.dart';
import 'package:test/test.dart';

/// What Typst shows for a piece of content, from `typst query`.
String _shows(Object? content) => switch (content) {
  {'func': 'space'} => ' ',
  {'func': 'linebreak' || 'parbreak'} => ' ',
  {'func': 'smartquote'} => '"',
  // Three points are one sign.
  {'text': final String text} => text.replaceAll('…', '...'),
  {'children': final List<Object?> children} => children.map(_shows).join(),
  {'body': final body} => _shows(body),
  {'child': final child} => _shows(child),
  _ => '',
};

void main() {
  // Every writer of text from outside, with addresses that hold the signs of
  // Typst: the page compiles and shows the same characters (R2.7).
  test('an address stays text or a link in whatever writes it', () async {
    if ((await Process.run('typst', ['--version'])).exitCode != 0) return;
    const parts = [
      'https://example.org/',
      'http://e.org',
      '_', '@ada', '*', '#', '#include "x"', '#foo(', '~', '//', '/*', '*/',
      '(', ')', '[', ']', r'$', '`', '<b>', r'\', ' ', 'x', ',', '.', //
    ];
    final random = Random(7);
    final texts = [
      for (final sign in parts.skip(2)) ...[
        'https://example.org/a${sign}b',
        'https://example.org/a$sign',
        'see (https://example.org/a$sign) b',
      ],
      for (var i = 0; i < 400; i++)
        [
          for (var n = 0; n < 6; n++) parts[random.nextInt(parts.length)],
        ].join().trim(),
    ].where((text) => text.isNotEmpty).toList();
    String scan(String text) => renderScanCollectionNote(
      ScanCollection(id: 'c', name: text, type: 'form'),
    ).split('\n= ').last.trim();
    String boldCell(String text) {
      const source = '#table(columns: 1, [*old*])';
      final model = loadTypstTable(source).model!;
      final patch = patchTypstCellText(model, 0, 0, text);
      expect(patch.reason, isNull, reason: text);
      return patch.source!.substring(19, patch.source!.length - 1);
    }

    final writers = <String, String Function(String)>{
      'title': (t) => '[${escapeMarkup(t)}]',
      'title, tilde': (t) => '[${escapeMarkup(t, tilde: true)}]',
      'bold': (t) => '[*${escapeMarkup(t, marked: true)}*]',
      'prose': (t) => '[${escapeProse(t)}]',
      'prose, one line': (t) => '[${escapeProse(t, lineStarts: false)}]',
      'scan': (t) => '[${scan(t)}]',
      'bold cell': boldCell,
    };
    final cases = [
      for (final MapEntry(key: name, value: write) in writers.entries)
        for (final text in texts) (name, text, write(text)),
    ];
    final dir = await Directory.systemTemp.createTemp('address_markup_');
    addTearDown(() => dir.delete(recursive: true));
    final page = File('${dir.path}/page.typ')
      ..writeAsStringSync(
        [for (final (_, _, body) in cases) '#metadata($body) <c>\n'].join(),
      );
    final result = await Process.run(
      'typst',
      ['query', page.path, '<c>', '--field', 'value'],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final shown = jsonDecode(result.stdout as String) as List<Object?>;
    String plain(String text) =>
        text.replaceAll('\u00a0', '~').replaceAll(RegExp(r'\s+'), ' ').trim();
    for (final (i, (name, text, body)) in cases.indexed) {
      expect(plain(_shows(shown[i])), plain(text), reason: '$name: $body');
    }
  });
}
