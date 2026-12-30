import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/preview_tree.dart';

import '../support/temp_dir.dart';

const _tree = '''my-skill/
├── SKILL.md   # entry point
└── scripts/
    └── run.sh''';
const _src = 'Intro\n\n```\n$_tree\n```\n\nOutro\n';

void main() {
  test('a tree fence becomes a tylog-tree call (W67.C-19)', () {
    final out = withTreeBlocks(_src);
    expect(
      out,
      startsWith(
        '#import "@preview/anthorum-diagram:0.1.0": tree as tylog-tree\n',
      ),
    );
    expect(out, contains('#tylog-tree((('));
    expect(out, contains('(1, "SKILL.md", "entry point", false)'));
    expect(out, isNot(contains('├──')));
    expect(out, contains('Intro'));
    expect(out, contains('Outro'));
  });

  test('plain code fences and tree-free notes are unchanged', () {
    const code = 'Text\n\n```\nvoid main() {}\n```\n';
    expect(withTreeBlocks(code), code);
    expect(withTreeBlocks('no fences at all\n'), 'no fences at all\n');
  });

  test('the transformed note compiles with the diagram package', () async {
    final dir = await Directory.systemTemp.createTemp('w67_tree_');
    addTearDown(() => deleteTempDir(dir));
    final pkg = Directory('${dir.path}/pkgs/preview/anthorum-diagram/0.1.0');
    const from = 'typst/packages/anthorum-diagram/0.1.0';
    for (final f in Directory(from).listSync(recursive: true)) {
      if (f is File && !f.path.contains('/tests/')) {
        final target = File('${pkg.path}/${f.path.substring(from.length + 1)}');
        await target.create(recursive: true);
        await target.writeAsBytes(await f.readAsBytes());
      }
    }
    await File('${dir.path}/a.typ').writeAsString(withTreeBlocks(_src));
    final result = await Process.run('typst', [
      'compile',
      '--root',
      dir.path,
      '--package-path',
      '${dir.path}/pkgs',
      '${dir.path}/a.typ',
      '${dir.path}/a.pdf',
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
  });
}
