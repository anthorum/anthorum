import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

const _note = '''#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "demo",
  title: "Lab day",
  kind: "daily",
  date: "2026-12-15",
  tags: ("lab",),
)

= Morning
Asked about the *DevKit* (see #tylog.ref-note("TL-0102")[ESP32 DevKit])
and `code` with #link("https://typst.app")[Typst].

#tylog.task(id: "t1", text: "Order wick", status: "todo", deadline: "2026-12-20")
#tylog.task(id: "t2", text: "Flash it", status: "done")

- first #tylog.tag("hardware")
  - nested
+ one
+ two

```python
print("hi")
```

#table(
  columns: 2,
  [*Name*], [*Qty*],
  [LED], [5],
)
''';

void main() {
  test('plain output shows the note like glow does for Markdown', () {
    final out = renderNoteForTerminal(_note, color: false, width: 60);
    expect(out, startsWith('Lab day\ndaily · 2026-12-15 · '));
    expect(out, contains('# Morning'));
    expect(
      out,
      contains('Asked about the DevKit (see ESP32 DevKit) and code with'),
    );
    expect(out, contains('Typst (https://typst.app)'));
    expect(out, contains('[ ] Order wick due 2026-12-20'));
    expect(out, contains('[x] Flash it'));
    expect(out, contains('  • first #hardware'));
    expect(out, contains('    • nested'));
    expect(out, contains('  1. one\n  2. two'));
    expect(out, contains('  │ print("hi")'));
    expect(out, contains('Name │ Qty\n'));
    expect(out, contains('LED  │ 5'));
    expect(out, isNot(contains('#import')));
    expect(out, isNot(contains('\x1B[')));
  });

  test('colour output styles headings and links', () {
    final out = renderNoteForTerminal(_note, color: true, width: 60);
    expect(out, contains('\x1B[1;35m# Morning\x1B[0m'));
    expect(out, contains('\x1B[4;36mESP32 DevKit\x1B[0m'));
  });

  test('paragraphs wrap to the width, ignoring colour codes', () {
    final long = List.filled(30, '*word*').join(' ');
    for (final color in [true, false]) {
      final out = renderNoteForTerminal(long, color: color, width: 40);
      for (final line in out.trimRight().split('\n')) {
        final visible = line.replaceAll(RegExp('\x1B\\[[0-9;]*m'), '');
        expect(visible.length, lessThanOrEqualTo(40));
      }
    }
  });

  test('a note without a header and odd markup still renders', () {
    final out = renderNoteForTerminal(
      'Text with an unclosed (paren and #unknown(x: 1) call \\- escaped.\n',
      color: false,
    );
    expect(
      out,
      'Text with an unclosed (paren and #unknown(…) call - escaped.\n',
    );
  });

  test('plain Typst files: titles, own functions, symbols, headings', () {
    const source = '''#set document(title: "Plain Typst")
#let entry(year, body) = {
  [#year: #body]
}

#heading(level: 2)[From a call]
Lisbon #sym.dot +351

#entry("2024", [Did *X*])

#section("Work")[
  First part.

  - item
]
''';
    final out = renderNoteForTerminal(source, color: false, width: 60);
    expect(
      out,
      'Plain Typst\n\n## From a call\nLisbon · +351\n\n2024 · Did X\n\n'
      'Work\nFirst part.\n\n  • item\n',
    );
  });

  test('the CLI names the current anthorum Universe package version', () {
    final toml = File('../../typst/anthorum/typst.toml').readAsStringSync();
    final version = RegExp(
      r'^version = "([^"]+)"',
      multiLine: true,
    ).firstMatch(toml)!.group(1);
    final cli = File('bin/anthorum.dart').readAsStringSync();
    final named = RegExp(r'@preview/anthorum:([\d.]+)').allMatches(cli);
    expect(named, isNotEmpty);
    for (final m in named) {
      expect(m.group(1), version);
    }
  });

  test('tylog show finds a note by id or title in a vault', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_show_');
    addTearDown(() => root.delete(recursive: true));
    await Directory('${root.path}/notes').create();
    await File('${root.path}/notes/demo.typ').writeAsString(_note);
    for (final target in ['demo', 'lab day']) {
      final result = await Process.run(Platform.resolvedExecutable, [
        'run',
        'bin/anthorum.dart',
        'show',
        target,
        '--vault',
        root.path,
      ]);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      expect(result.stdout, startsWith('Lab day\n'));
    }
    final missing = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'show',
      'nope',
      '--vault',
      root.path,
    ]);
    expect(missing.exitCode, 1);
  });
}
