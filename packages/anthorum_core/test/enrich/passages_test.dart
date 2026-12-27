import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  const base = '''#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "paper",
  title: "Paper",
  kind: "paper",
)

= Paper

= Marked passages
''';

  test('passages round trip quotes with Typst syntax characters', () {
    const passages = [
      Passage(
        id: 'paper-p3-a1b',
        page: 3,
        quote: r'He said "x" \\ #a $b$ *c* _d_ @e <f>',
        prefix: 'before',
        suffix: 'after',
        comment: 'note',
      ),
      Passage(id: 'paper-p4-c2d', page: 4, quote: 'limited-\ncapacity'),
    ];
    final parsed = parsePassages(passages.fold(base, appendPassage));
    expect(parsed, hasLength(passages.length));
    for (var i = 0; i < passages.length; i++) {
      expect(parsed[i].id, passages[i].id);
      expect(parsed[i].page, passages[i].page);
      expect(parsed[i].quote, passages[i].quote);
      expect(parsed[i].prefix, passages[i].prefix);
      expect(parsed[i].suffix, passages[i].suffix);
      expect(parsed[i].comment, passages[i].comment);
    }
  });

  test('passage source compiles with the bundled Typst helper', () async {
    try {
      if ((await Process.run('typst', ['--version'])).exitCode != 0) return;
    } on ProcessException {
      return;
    }
    final root = await Directory.systemTemp.createTemp('passages_');
    addTearDown(() => root.delete(recursive: true));
    await Directory('${root.path}/_system').create();
    await File(
      '../../typst/tylog/lib.typ',
    ).copy('${root.path}/_system/tylog.typ');
    final source = [
      const Passage(
        id: 'paper-p3-a1b',
        page: 3,
        quote: r'He said "x" \\ #a $b$ *c* _d_ @e <f>',
        prefix: 'before',
        suffix: 'after',
        comment: 'note',
      ),
      const Passage(id: 'paper-p4-c2d', page: 4, quote: 'limited-\ncapacity'),
    ].fold(base, appendPassage);
    final page = File('${root.path}/paper.typ');
    await page.writeAsString(source);
    final result = await Process.run('typst', [
      'compile',
      '--root',
      root.path,
      page.path,
      '${root.path}/paper.pdf',
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
  });

  test('a link to a passage label compiles and records the label', () async {
    try {
      if ((await Process.run('typst', ['--version'])).exitCode != 0) return;
    } on ProcessException {
      return;
    }
    final root = await Directory.systemTemp.createTemp('passage_link_');
    addTearDown(() => root.delete(recursive: true));
    await Directory('${root.path}/_system').create();
    await File(
      '../../typst/tylog/lib.typ',
    ).copy('${root.path}/_system/tylog.typ');
    final page = File('${root.path}/note.typ');
    await page.writeAsString(
      '${base.replaceFirst('id: "paper"', 'id: "note"')}\n'
      'See #tylog.ref-note("paper", label: "paper-p3-a1b")[Paper, p. 3]\n',
    );
    final result = await Process.run('typst', [
      'query',
      '--root',
      root.path,
      page.path,
      '<tylog-link>',
      '--field',
      'value',
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
    expect(result.stdout, contains('"label":"paper-p3-a1b"'));
  });

  test('page parts list headings and passages in page order', () {
    final passage = passageSource(
      const Passage(id: 'paper-p4-a3f', page: 4, quote: 'the buffer'),
    );
    final source =
        '''$base
$passage

== Memory models <mem>

```
= not a heading
```

=== Working memory
''';
    final parts = pageParts(source);
    expect(
      parts.map((p) => p.passage?.id ?? '${p.level}:${p.heading}').toList(),
      [
        '1:Paper',
        '1:Marked passages',
        'paper-p4-a3f',
        '2:Memory models',
        '3:Working memory',
      ],
    );
  });

  test('append is idempotent for page and quote', () {
    const passage = Passage(id: 'p1', page: 1, quote: 'same');
    final once = appendPassage(base, passage);
    expect(appendPassage(once, passage), once);
  });

  test('append adds a missing section without changing preceding text', () {
    const source = '#import "/_system/tylog.typ" as tylog\n\n= Paper\n';
    const passage = Passage(id: 'p1', page: 1, quote: 'quote');
    final result = appendPassage(source, passage);
    expect(result, startsWith(source));
    expect(result, contains('\n= Marked passages\n'));
    expect(result, contains(passageSource(passage)));
  });

  test('setPassageComment changes only the target call', () {
    const first = Passage(id: 'p1', page: 1, quote: 'one');
    const second = Passage(id: 'p2', page: 2, quote: 'two');
    final source = appendPassage(appendPassage(base, first), second);
    final target = passageSource(first);
    final result = setPassageComment(source, first.id, 'why');
    expect(
      parsePassages(result).singleWhere((p) => p.id == first.id).comment,
      'why',
    );
    expect(
      result.replaceFirst(
        passageSource(
          Passage(
            id: first.id,
            page: first.page,
            quote: first.quote,
            comment: 'why',
          ),
        ),
        target,
      ),
      source,
    );
  });

  test('new passage IDs use a short lowercase suffix', () {
    expect(
      newPassageId('baddeley2000', 4, Random(1)),
      matches(RegExp(r'^baddeley2000-p4-[a-z0-9]{3}$')),
    );
  });

  test('selection captures 32 character prefix and suffix', () {
    final passage = passageFromSelection(
      pageText: '${'a' * 40}QUOTE${'b' * 40}',
      start: 40,
      end: 45,
      page: 3,
      id: 'x',
    );
    expect(passage.prefix.length, 32);
    expect(passage.suffix.length, 32);
    expect(passage.quote, 'QUOTE');
    expect(passage.page, 3);
  });

  test(
    'the same words at another place of the page are a mark of their own',
    () {
      Passage mark(String id, String before, String after) => Passage(
        id: id,
        page: 1,
        quote: 'again',
        prefix: before,
        suffix: after,
      );
      var source = appendPassage(base, mark('a', 'first ', ' here'));
      source = appendPassage(source, mark('b', 'second', 'there'));
      expect(parsePassages(source).map((p) => p.id), ['a', 'b']);
      // Marked again, and an old mark that does not say where it was.
      expect(appendPassage(source, mark('c', 'first', 'here')), source);
      expect(appendPassage(source, mark('d', '', '')), source);
    },
  );
}
