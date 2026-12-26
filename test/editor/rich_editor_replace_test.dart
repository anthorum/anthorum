import 'dart:math';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';

const _header = '#show: tylog.note.with(id: "r", title: "R")\n';

void main() {
  for (final replacement in ['X', 'X\n\nY']) {
    test(
      'cross paragraph replacement preserves untouched styles $replacement',
      () {
        final doc = AnthorumDocument.parse('= *keep* remove\n\nremove _tail_');
        final before = doc.visibleText;
        final start = before.indexOf('remove');
        final end = before.lastIndexOf('remove') + 6;
        doc.replace(start, end, replacement);
        expect(doc.visibleText, before.replaceRange(start, end, replacement));
        expect(doc.blocks.first.style, AnthorumBlockStyle.heading);
        expect(doc.blocks.first.parts.first.style.bold, isTrue);
        expect(doc.blocks.last.parts.last.style.italic, isTrue);
        final out = doc.toSource();
        final dir = Directory('.dart_tool/cross_paragraph_test')
          ..createSync(recursive: true);
        addTearDown(() => dir.deleteSync(recursive: true));
        final file = File('${dir.path}/out.typ')..writeAsStringSync(out);
        final result = Process.runSync('typst', [
          'compile',
          '--root',
          Directory.current.path,
          file.path,
          '${file.path}.pdf',
        ]);
        expect(result.exitCode, 0, reason: '${result.stderr}\n$out');
      },
    );
  }

  test('cross paragraph splice uses visible gaps for styled fragments', () {
    final doc = AnthorumDocument.parse('- *keep* remove\n\n\nremove _tail_');
    final before = doc.visibleText;
    final start = before.indexOf('remove');
    final end = before.lastIndexOf('remove') + 6;
    doc.replace(start, end, 'X\n\nY');
    expect(doc.visibleText, before.replaceRange(start, end, 'X\n\nY'));
    expect(doc.blocks.first.style, AnthorumBlockStyle.bulletList);
    expect(doc.blocks.first.parts.last.style.bold, isFalse);
    expect(doc.blocks.last.parts.last.style.italic, isTrue);
    final dir = Directory('.dart_tool/cross_gap_test')
      ..createSync(recursive: true);
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/out.typ')..writeAsStringSync(doc.toSource());
    final result = Process.runSync('typst', [
      'compile',
      '--root',
      Directory.current.path,
      file.path,
      '${file.path}.pdf',
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  });

  test('an edit beside a code fence keeps the fence and its language '
      '(W45.30)', () {
    // Pairing single backticks read ```sh…``` as three mono parts; the edit
    // dropped the empty ones and wrote `sh…`, losing the language.
    for (final body in [
      '- item\n- ```sh\n  echo hi\n  ```\n- next',
      'a ```py\nx = 1\n``` b',
    ]) {
      final document = AnthorumDocument.parse('$_header$body');
      final at = document.visibleText.indexOf(
        body.startsWith('-') ? 'item' : 'a',
      );
      document.replace(at, at, 'Z');
      expect(
        document.toSource(),
        contains(
          body.contains('sh') ? '```sh\n  echo hi\n  ```' : '```py\nx = 1\n```',
        ),
      );
    }
  });

  test('deleting the line break after ``` keeps the first word as code, '
      'not a language tag', () {
    // W67.C-14: a fence alone in its paragraph is a protected code block, so
    // trailing text keeps this one editable.
    // Backspace at a code block's start removed the hidden newline; Typst then
    // read `Ты` of ```Ты работаешь… as the language and the PDF dropped it.
    final document = AnthorumDocument.parse(
      '$_headerруками:\n\n```\nТы работаешь в проекте.\nВторая.\n``` и всё.',
    );
    final at = document.visibleText.indexOf('Ты');
    document.replace(at - 1, at, '');
    final out = document.toSource();
    expect(out, contains('```\nТы работаешь в проекте.\nВторая.\n```'));
    // A real language tag stays one.
    final py = AnthorumDocument.parse('${_header}a\n\n```py\nx = 1\n```');
    py.replace(0, 0, 'Z');
    expect(py.toSource(), contains('```py\nx = 1\n```'));
  });

  test('typing at a style boundary inherits the style before it', () {
    final doc = AnthorumDocument.parse('$_header#strong[bold]plain');
    doc.replace(4, 4, 'X');
    expect(doc.visibleText, 'boldXplain');
    final parts = doc.blocks.single.parts;
    expect(parts.first.text, 'boldX');
    expect(parts.first.style.bold, isTrue);
    expect(parts.last.style.bold, isFalse);
  });

  test('typing into an empty paragraph', () {
    final doc = AnthorumDocument.parse('${_header}a\n\n');
    final at = doc.visibleText.length;
    doc.replace(at, at, 'hi');
    expect(doc.visibleText, endsWith('hi'));
  });

  test('random edits in a formatted block splice exactly and round-trip', () {
    final random = Random(5);
    final doc = AnthorumDocument.parse(
      '${_header}start *bold* mid _it_ `code` end ${'word ' * 40}tail',
    );
    var expected = doc.visibleText;
    for (var i = 0; i < 300; i++) {
      final a = random.nextInt(expected.length + 1);
      final b = min(expected.length, a + random.nextInt(4));
      final insert = ['', 'x', 'yz', ' '][random.nextInt(4)];
      doc.replace(a, b, insert);
      expected = expected.replaceRange(a, b, insert);
      expect(doc.visibleText, expected, reason: 'edit $i');
      expect(
        AnthorumDocument.parse(doc.toSource()).visibleText,
        expected,
        reason: 'round-trip $i',
      );
    }
  });
}
