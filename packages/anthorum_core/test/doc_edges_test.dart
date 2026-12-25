import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/src/audit_findings.dart';
import 'package:anthorum_core/src/doc_edges.dart';
import 'package:test/test.dart';

const _repo = {
  'docs/guide.md': '''
# Guide

Run `python3 tool/count.py --all` and read `lib/words.dart:12`.
See [the rules](rules.md#two) and [the site](https://example.org/a.md).
`count.py` again, `lib/<name>.dart`, `lib/`, `.anthorum/settings.json`.
Gone: `lib/old_words.dart` and [old rules](old-rules.md).
''',
  'docs/rules.md': 'Rules\n',
  'docs/2026-01-02-notes.md': 'Then `lib/older.dart` was made.\n',
  'lib/words.dart': 'void trim() {}\n',
  'tool/count.py': 'print(1)\n',
  'paper/main.typ': '''
#import "parts/style.typ": page
#import "@preview/cetz:0.3.4"
#include "/paper/one.typ"
#image("missing.png")
#link("https://example.org/x.pdf")
''',
  'paper/parts/style.typ': '#let page = 1\n',
  'paper/one.typ': 'One\n',
};

void main() {
  test('paths a document names, and those that lead nowhere', () {
    final docs = DocPaths(_repo.keys);
    List<String> said(String path) => [
      for (final p in docs.of(path, _repo[path]!))
        '${p.line} ${p.written} > ${p.files.join()}',
    ];
    expect(said('docs/guide.md'), [
      '3 tool/count.py > tool/count.py',
      '3 lib/words.dart > lib/words.dart',
      '4 rules.md > docs/rules.md',
      '5 count.py > tool/count.py',
      '6 lib/old_words.dart > ',
      '6 old-rules.md > ',
    ]);
    expect(said('paper/main.typ').last, '4 missing.png > ');
    expect(historyFile.hasMatch('docs/2026-01-02-notes.md'), isTrue);
    expect(historyFile.hasMatch('docs/guide.md'), isFalse);
  });

  test('links between website pages, examples and vault packages', () {
    final docs = DocPaths([
      'site/hugo.toml',
      'site/content/_index.md',
      'site/content/packs/_index.md',
      'site/content/packs/make.md',
      'docs/commands.md',
      'assets/audio/real.mp3',
      'vault/main.typ',
      'packages/core/lib.dart',
    ]);
    List<String> said(String from, String text) => [
      for (final p in docs.of(from, text)) '${p.written} > ${p.files.join()}',
    ];
    expect(
      said(
        'site/content/packs/_index.md',
        '[a](make/) [b](index.xml) [c](gone/)',
      ),
      ['make > site/content/packs/make.md', 'gone > '],
    );
    expect(
      said('site/content/packs/make.md', '[a](../../commands/) [b](../gone/)'),
      ['../../commands > docs/commands.md', '../gone > '],
    );
    expect(said('docs/pack.md', '`assets/audio/a.mp3.peaks`'), isEmpty);
    expect(said('docs/pack.md', '`assets/audio/gone.mp3`'), [
      'assets/audio/gone.mp3 > ',
    ]);
    const package = '#import "packages/x/0.3.0/lib.typ"';
    expect(said('vault/main.typ', package), isEmpty);
    expect(said('vault/main.typ', '#import "packages/x/lib.typ"'), [
      'packages/x/lib.typ > ',
    ]);
  });

  test('the map links documents, and Typst imports are imports', () {
    final map = RepoMap.decode(
      buildRepoMap({
        for (final e in _repo.entries) e.key: utf8.encode(e.value),
      }, repo: 'me/x').encode(),
    );
    final paper = map.files.firstWhere((f) => f.path == 'paper/main.typ');
    expect(paper.imports, ['paper/one.typ', 'paper/parts/style.typ']);
    expect(paper.external, ['@preview/cetz']);
    expect(
      [
        for (final c in repoMapUseClaims(map, at: '2026-01-01'))
          if (c.r == 'names' && c.s == 'me/x:docs/guide.md')
            '${c.o}:${c.src.line}',
      ],
      ['me/x:tool/count.py:3', 'me/x:lib/words.dart:3', 'me/x:docs/rules.md:4'],
    );
  });

  test('findings against the results of their tasks', () {
    final ledger = decodeFindings(
      'id\tsev\tpath\tlane\twhat\n'
      '1.1\t1\tlib/a.dart\tT.1\tOne\n'
      '1.2\t1\tlib/b.dart\tT.1\tTwo\n'
      '1.3\t1\tlib/c.dart\tT.1\tThree\n'
      '1.4\t1\tlib/d.dart\tT.2\tFour\n'
      '1.5\t1\tlib/e.dart\tT.2\tFive\n',
    );
    final text = findingsText(ledger, {
      'T.1': decodeResults(
        'id\tstate\n1.1\tfixed PR 1\n1.2\tmoved to T.2\n1.3\tfixed PR 1, needs a device\n',
      ),
      'T.2': decodeResults(
        '1.2\tnot a fault: meant so\n1.4\twaits\n9.9\tgone\n',
      ),
    });
    expect(text.split('\n'), [
      '5 findings: fixed or gone 1, not a fault 1, needs a device 1, open 1, no result yet 1',
      '  T.1: 3; fixed or gone 1, not a fault 1, needs a device 1',
      '  T.2: 2; open 1, no result yet 1',
      'Not closed: 3',
      '  1.3 T.1 lib/c.dart: fixed PR 1, needs a device (T.1)',
      '  1.4 T.2 lib/d.dart: waits (T.2)',
      '  1.5 T.2 lib/e.dart: no result yet',
      'Results for no finding: 9.9',
    ]);
  });
}
