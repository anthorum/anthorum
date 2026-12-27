import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/page_format.dart';

import '../support/expect_typst.dart';

const _header = '''#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "2023-10-30",
  title: "2023-10-30",
  kind: "daily",
  tags: (),
)
''';

String _page(String body) => '$_header\n$body\n';

PageFormatFinding _only(List<PageFormatFinding> findings, String code) =>
    findings.singleWhere((f) => f.code == code);

String _fixAll(String source, List<PageFormatFinding> findings) =>
    applyPageFixes(source, findings).$1;

Future<ProcessResult> _compile(String source) async {
  final vault = await Directory.systemTemp.createTemp('anthorum_page_format_');
  addTearDown(() => vault.delete(recursive: true));
  await Directory('${vault.path}/_system').create();
  await File(
    '../../typst/tylog/lib.typ',
  ).copy('${vault.path}/_system/tylog.typ');
  final page = File('${vault.path}/daily/day.typ');
  await page.create(recursive: true);
  await page.writeAsString(source);
  return Process.run('typst', [
    'compile',
    '--root',
    vault.path,
    page.path,
    '${vault.path}/out.pdf',
  ]);
}

void main() {
  group('modelFixFinding', () {
    const source =
        '= Day\n#show: tylog.note.with(id: "d", title: "D")\n- Met #tylog.ref-note("x")[Ana\n- ok\n';
    const proposalOriginal = '- Met #tylog.ref-note("x")[Ana';
    const proposalFix = '- Met #tylog.ref-note("x")[Ana]';

    Map<String, Object?> proposal({
      Object? line = 3,
      Object? original = proposalOriginal,
      Object? fix = proposalFix,
      Object? error = 'unclosed delimiter',
      Object? model = 'm',
    }) => {
      'line': line,
      'original': original,
      'fix': fix,
      'error': error,
      ...?(model == null ? null : {'model': model}),
    };

    test('builds a finding that applies the exact proposed line', () {
      final finding = modelFixFinding(source, proposal())!;
      expect(finding.code, 'model-fix');
      expect(finding.line, 3);
      expect(finding.original, proposalOriginal);
      expect(finding.fix, proposalFix);
      expect(finding.message, 'Typst error: unclosed delimiter');
      expect(
        applyPageFix(source, finding),
        '= Day\n#show: tylog.note.with(id: "d", title: "D")\n'
        '$proposalFix\n- ok\n',
      );
    });

    test('rejects stale source lines', () {
      expect(modelFixFinding(source, proposal(original: '- changed')), isNull);
    });

    test('rejects unchanged or blank fixes', () {
      expect(modelFixFinding(source, proposal(fix: proposalOriginal)), isNull);
      expect(modelFixFinding(source, proposal(fix: '  \n')), isNull);
    });

    test('enforces proposal size limits', () {
      // Sources whose lines really match, so only the size rule can say no.
      const six = 'a\nb\nc\nd\ne\nf\n';
      expect(
        modelFixFinding(
          six,
          proposal(line: 1, original: 'a\nb\nc\nd\ne\nf', fix: 'z'),
        ),
        isNull,
      );
      expect(
        modelFixFinding(
          six,
          proposal(line: 1, original: 'a\nb\nc\nd\ne', fix: 'z'),
        ),
        isNotNull,
      );
      expect(
        modelFixFinding(source, proposal(fix: List.filled(9, 'x').join('\n'))),
        isNull,
      );
      expect(modelFixFinding(source, proposal(fix: 'x' * 2001)), isNull);
    });

    test('protects the note header', () {
      const header = '#show: tylog.note.with(id: "d")';
      const headerLine = '#show: tylog.note.with(id: "d", title: "D")';
      // original matches line 2 exactly, so only the header rule can say no.
      expect(
        modelFixFinding(
          source,
          proposal(line: 2, original: headerLine, fix: '$headerLine // x'),
        ),
        isNull,
      );
      expect(
        modelFixFinding(source, proposal(fix: '$proposalFix\n$header')),
        isNull,
      );
    });

    test('rejects newly introduced dangerous calls', () {
      for (final token in [
        '#import',
        '#include',
        '#read(',
        '#eval(',
        '#plugin(',
        '#sys',
      ]) {
        expect(
          modelFixFinding(source, proposal(fix: '$proposalFix $token')),
          isNull,
        );
      }
      const existing = '#import "x"\n- item';
      expect(
        modelFixFinding(
          existing,
          proposal(line: 1, original: '#import "x"', fix: '#import "y"'),
        ),
        isNotNull,
      );
    });

    test(
      'rejects malformed, out-of-range and NUL proposals without throwing',
      () {
        for (final invalid in [
          proposal(line: '3'),
          proposal(fix: null),
          proposal(error: null),
          proposal(line: 0),
          proposal(line: 99),
          proposal(fix: 'bad\u0000fix'),
        ]) {
          expect(modelFixFinding(source, invalid), isNull);
        }
      },
    );

    test('model is optional', () {
      final finding = modelFixFinding(source, proposal(model: null));
      expect(finding, isNotNull);
    });
  });

  group('firstTypstError', () {
    test('reads the first error line and message', () {
      expect(firstTypstError('notes/a.typ:12:5: error: unclosed delimiter\n'), (
        line: 12,
        message: 'unclosed delimiter',
      ));
    });

    test('handles a Windows path', () {
      expect(
        firstTypstError(r'C:\vault\notes\a.typ:3:1: error: expected comma'),
        (line: 3, message: 'expected comma'),
      );
    });

    test('skips warnings and returns null for warnings only', () {
      expect(
        firstTypstError(
          'notes/a.typ:2:1: warning: caution\nnotes/a.typ:4:2: error: broken',
        ),
        (line: 4, message: 'broken'),
      );
      expect(firstTypstError('notes/a.typ:2:1: warning: caution'), isNull);
    });

    test('returns the first of multiple errors', () {
      expect(
        firstTypstError('a.typ:1:1: error: first\na.typ:2:1: error: second'),
        (line: 1, message: 'first'),
      );
    });

    test('skips hints and blank lines', () {
      expect(
        firstTypstError(
          '\n  hint: try this\n\nnotes/a.typ:6:2: error: failed\n',
        ),
        (line: 6, message: 'failed'),
      );
      expect(firstTypstError(''), isNull);
    });

    test('uses the last two numeric path segments before error', () {
      expect(firstTypstError('notes/a:2:3.typ:7:9: error: x'), (
        line: 7,
        message: 'x',
      ));
    });

    test('trims trailing message spaces and keeps embedded colon text', () {
      expect(firstTypstError('a.typ:1:1: error: expected: value   '), (
        line: 1,
        message: 'expected: value',
      ));
    });
  });

  test('a pipe table without a rule row becomes one Typst table', () {
    final source = _page(
      '''- waterproof jacket
  - |brand|model|shop|price|
|Under Armour|UA Storm|#tylog.ref-note("20261113-105723-el-corte-ingl-s")[El Corte Inglés]|000|
|Lafuma|Aeon Hiking Jacket| #tylog.ref-note("20261113-105723-decathlon")[Decathlon] ||''',
    );
    final finding = _only(pageFormatFindings(source), 'markdown-table');
    expect(finding.original.split('\n'), hasLength(3));
    expect(finding.fix, startsWith('  - #table(\n'));
    expect(finding.fix, contains('columns: 4'));
    expect(
      finding.fix,
      contains('[#tylog.ref-note("20261113-105723-decathlon")[Decathlon]]'),
    );
    expect(finding.fix, contains('[Lafuma], [Aeon Hiking Jacket]'));
  });

  test('a pipe table with a rule row gets a bold header', () {
    final source = _page('''| a | b |
|---|---|

| 1 | 2 |''');
    final fix = _only(pageFormatFindings(source), 'markdown-table').fix!;
    expect(fix, contains('[*a*], [*b*]'));
    expect(fix, contains('[1], [2]'));
    expect(fix, isNot(contains('---')));
  });

  test('Logseq and Markdown tasks become TyLog tasks', () {
    final source = _page('''- DONE Салат "разлапистый"
- LATER buy milk
- [ ] встретиться с Дашей
- [x] поехать в аэропорт''');
    final findings = pageFormatFindings(source, stem: '2023-02-09');
    final tasks = findings.where((f) => f.code == 'markdown-task').toList();
    expect(tasks, hasLength(4));
    expect(
      tasks[0].fix,
      r'- #tylog.task(id: "2023-02-09-l10", text: "Салат \"разлапистый\"", status: "done")',
    );
    expect(tasks[1].fix, contains('status: "todo"'));
    expect(tasks[2].fix, contains('text: "встретиться с Дашей"'));
    expect(tasks[3].fix, contains('status: "done"'));
  });

  test('Markdown headings, links, bold, breaks and star bullets', () {
    final source = _page('''## Plan
see [docs](https://example.org/a) and **this**<br>next
* loose bullet
*bold* stays''');
    final findings = pageFormatFindings(source);
    expect(_only(findings, 'markdown-heading').fix, '== Plan');
    expect(
      _only(findings, 'markdown-inline').fix,
      r'see #link("https://example.org/a")[docs] and *this*\ next',
    );
    expect(_only(findings, 'star-bullet').fix, '- loose bullet');
    expect(findings.where((f) => f.line == 13), isEmpty);
  });

  test('text inside code and strings is never touched', () {
    final source = _page(
      r'''- #tylog.task(id: "t1", text: "**14:06** [Intro](https://x.org)", status: "todo")
#link("https://www.youtube.com/@JayAnAm")[https:\/\/www.youtube.com\/\@JayAnAm]
```
## not a heading | a | b |
```''',
    );
    expect(pageFormatFindings(source), isEmpty);
  });

  // Made-up copies of what a dry run on a real vault got wrong. The compile
  // check can't see most of these: the changed page still compiles.
  for (final (name, body) in [
    (
      'a longer fence around a shorter one',
      '````\n```sh\n# Install the tool\n* star line\necho "**x**"\n```\n````',
    ),
    ('raw text over lines', '`first line\n# comment line\nlast line`'),
    ('math', r'$ a **b** c $'),
    ('math over lines', '\$ a\n# b\n"\$" c \$'),
    ('a block comment', '/*\n# old heading\n/* **a** */\n* b\n*/'),
    ('a line comment', '// **old** text'),
    ('an address', 'https://example.org/**x**/y'),
    ('bold around an address', '**https://example.org/x**'),
    ('bold and italic', '***both***'),
    ('bold inside a word', 'pre**fix**ed'),
    ('bold next to a word', 'a **fix**ed'),
    ('stars with spaces', '2 ** 3 ** 4'),
    ('bold inside bold', '*one **two** three*'),
    ('bold inside bold over lines', '*one\n**two** three*'),
    ('bold over two lines', '* spaced\nbold*'),
    ('a line inside bold', '*open\n* close'),
    ('a label', '= A <br>\nSee @br.'),
    ('brackets of a call', '#text(red)[a](https://example.org/a)'),
    ('a code block', '#{\n  // * note\n  let a = 2\n  * 3\n}'),
    ('a function body', '#let f(x) = {\n  # x\n  * y\n}'),
  ]) {
    test('$name is left alone', () {
      expect(
        pageFormatFindings(_page(body)).map((f) => (f.code, f.fix)),
        isEmpty,
      );
    });
  }

  test('text after code, math, comments and addresses is still repaired', () {
    final findings = pageFormatFindings(
      _page('''````
```
````
## One
`a` \$x\$ /* c */ **two** https://example.org/a//b **three** // **no**
* four *bold*
* five
  goes on *here*
x<br/>y @br'''),
    );
    expect(findings.map((f) => f.fix), [
      '== One',
      r'`a` $x$ /* c */ *two* https://example.org/a//b *three* // **no**',
      '- four *bold*',
      '- five',
      r'x\ y @br',
    ]);
  });

  test('plus bullets are flagged only on imported pages', () {
    const body = '''+ ☐ Создание заявки
+ ☐ Редактирование заявки''';
    expect(pageFormatFindings(_page(body)), isEmpty);
    final imported = _page(body).replaceFirst(
      'tags: (),',
      'tags: (),\n  properties: ("import_format": "logseq"),',
    );
    final finding = _only(pageFormatFindings(imported), 'plus-bullet');
    expect(finding.fix, '- ☐ Создание заявки\n- ☐ Редактирование заявки');
  });

  test('escaped bullets are unescaped only at line start', () {
    final source = _page(r'''\- x
  \- y
a \- b''');
    final findings = pageFormatFindings(source);
    expect(findings.where((f) => f.code == 'escaped-bullet'), hasLength(2));
    expect(findings.firstWhere((f) => f.code == 'escaped-bullet').fix, '- x');
    expect(
      findings
          .singleWhere((f) => f.code == 'escaped-bullet' && f.fix == '  - y')
          .fix,
      '  - y',
    );
  });

  test('wiki links and dangling links resolve only to one page', () {
    final source = _page('''see [[Malinki]] and [[Nowhere]]
- #tylog.ref-note("md-dune")[Dune]''');
    String? suggest(String target) => switch (target) {
      'Malinki' => 'id-malinki',
      'md-dune' => 'md-dune-2',
      _ => null,
    };
    final findings = pageFormatFindings(
      source,
      linkResolves: (target) => target != 'md-dune',
      suggestTarget: suggest,
    );
    expect(
      _only(findings, 'markdown-inline').fix,
      'see #tylog.ref-note("id-malinki")[Malinki] and [[Nowhere]]',
    );
    expect(
      _only(findings, 'dangling-link').fix,
      '- #tylog.ref-note("md-dune-2")[Dune]',
    );
  });

  test('a URL glued to a call is split so the page compiles', () async {
    final source = _page(
      r' https://share.google/KpTDZ#tylog.attachment("/a.m4a", kind: "audio")[a.m4a]',
    );
    expect((await _compile(source)).exitCode, isNot(0));
    final finding = _only(pageFormatFindings(source), 'glued-link');
    final fixed = applyPageFix(source, finding)!;
    expect(fixed, contains('KpTDZ #tylog.attachment('));
    final result = await _compile(fixed);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  });

  test('a fix whose lines changed since the check is not applied', () {
    final source = _page('## Plan');
    final finding = _only(pageFormatFindings(source), 'markdown-heading');
    expect(applyPageFix(source.replaceFirst('Plan', 'Plans'), finding), isNull);
  });

  test('a page with every known mistake compiles after all fixes', () async {
    final source = _page('''## Plan
- DONE Салат
- [ ] встретиться
see [docs](https://example.org/a) and **this**<br>next
* loose bullet
|brand|shop|
|a|#tylog.ref-note("x")[X]|
 https://share.google/K#tylog.attachment("/a.m4a", kind: "audio")[a]''');
    final findings = pageFormatFindings(source, stem: 'day');
    expect(findings.map((f) => f.code).toSet(), {
      'markdown-heading',
      'markdown-task',
      'markdown-inline',
      'star-bullet',
      'markdown-table',
      'glued-link',
    });
    final fixed = _fixAll(source, findings);
    expect(pageFormatFindings(fixed, stem: 'day'), isEmpty);
    final result = await _compile(fixed);
    expect(result.exitCode, 0, reason: '${result.stderr}\n$fixed');
  });

  test('bold around code, math, an escape or a call is repaired', () async {
    const source =
        '**`git`** and **\$x\$** and **the `git` way** and **\\#1**\n'
        '\n**#emph[a]**\n';
    final fixed = applyPageFixes(source, pageFormatFindings(source)).$1;
    expect(
      fixed,
      '*`git`* and *\$x\$* and *the `git` way* and *\\#1*\n\n*#emph[a]*\n',
    );
    await expectTypst(fixed);
    for (final kept in ['`**a**`', r'$a**b**c$', '// **`a`**', r'\**`a`*\*']) {
      expect(pageFormatFindings(kept), isEmpty, reason: kept);
    }
  });
}
