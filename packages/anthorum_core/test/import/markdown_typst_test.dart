import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/cli.dart';

void main() {
  const cases = <(String, String, String, int)>[
    ('heading', '# A', '= A', 0),
    ('heading offset', '# A', '=== A', 2),
    ('bold', '**b**', '*b*', 0),
    ('asterisk italic', '*i*', '_i_', 0),
    ('underscore italic', '_i_', '_i_', 0),
    ('inline code', '`x_y`', '`x_y`', 0),
    (
      'fenced code',
      '```bash\necho "\$x_y # [a] *"\n```',
      '```bash\necho "\$x_y # [a] *"\n```',
      0,
    ),
    ('nested unordered list', '- a\n  - b', '- a\n  - b', 0),
    ('star and plus lists', '* a\n  * b\n+ c', '- a\n  - b\n- c', 0),
    ('tilde fence', '~~~py x\n#a \$b\n~~~', '```py\n#a \$b\n```', 0),
    (
      'tilde fence around backticks',
      '~~~\n```js\nx\n```\n~~~\nafter #1',
      '````\n```js\nx\n```\n````\nafter \\#1',
      0,
    ),
    ('unclosed tilde fence', '~~~\n#a\n', '```\n#a\n```', 0),
    ('ordered list', '1. x\n2. y', '+ x\n+ y', 0),
    (
      'link',
      '[site](https://x.org/a_b)',
      '#link("https://x.org/a_b")[site]',
      0,
    ),
    ('bare URL', 'https://x.org/a_b?q=1', '#link("https://x.org/a_b?q=1")', 0),
    (
      'underscores inside a word',
      'use file_name_here',
      r'use file\_name\_here',
      0,
    ),
    ('spaced asterisks', '2 * 3 * 4', r'2 \* 3 \* 4', 0),
    (
      'URL in parentheses',
      '(see https://x.org/a)',
      '(see #link("https://x.org/a"))',
      0,
    ),
    (
      'URL followed by a period',
      'see https://x.org/a.',
      'see #link("https://x.org/a").',
      0,
    ),
    (
      'URL followed by a comma',
      'see https://x.org/a,',
      'see #link("https://x.org/a"),',
      0,
    ),
    ('literal tilde', '~/.ssh/id_rsa', r'\~/.ssh/id\_rsa', 0),
    ('equals at line start', '= 5 apples', r'\= 5 apples', 0),
    ('equals arrow at line start', '==> ok', r'\==\> ok', 0),
    ('unclosed fence', '```bash\necho hello', '```bash\necho hello\n```', 0),
    (
      'literal Typst markup',
      r'C# costs $5 @home <x> [y] \ *',
      r'C\# costs \$5 \@home \<x\> \[y\] \\ \*',
      0,
    ),
  ];

  for (final (name, markdown, expected, offset) in cases) {
    test(name, () {
      expect(markdownToTypst(markdown, headingOffset: offset), expected);
    });
  }

  test('all converted outputs compile in an initialized vault', () async {
    final vault = await Directory.systemTemp.createTemp('markdown_typst_');
    addTearDown(() => vault.delete(recursive: true));
    final init = await Process.run(Platform.resolvedExecutable, [
      cliFile,
      'init',
      vault.path,
    ]);
    expect(init.exitCode, 0, reason: '${init.stdout}\n${init.stderr}');

    final outputs = cases.map(
      (c) => markdownToTypst(c.$2, headingOffset: c.$4),
    );
    final source = File('${vault.path}/markdown.typ');
    await source.writeAsString(
      '#import "/_system/tylog.typ" as tylog\n\n${outputs.join('\n\n')}\n',
    );
    final compile = await Process.run('typst', [
      'compile',
      '--root',
      vault.path,
      source.path,
      '${vault.path}/markdown.pdf',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stdout}\n${compile.stderr}');
  });
}
