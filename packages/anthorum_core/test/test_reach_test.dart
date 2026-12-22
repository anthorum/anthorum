import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

const _files = {
  'pubspec.yaml': 'name: app\n',
  'packages/core/pubspec.yaml': 'name: core\n',
  'packages/core/lib/core.dart': "export 'src/model.dart';\n",
  'packages/core/lib/src/model.dart': "part 'model_part.dart';\n",
  'packages/core/lib/src/model_part.dart': "part of 'model.dart';\n",
  'packages/core/bin/cli.dart': "import 'package:core/core.dart';\n",
  'packages/core/test/cli_test.dart': "const run = ['run', 'bin/cli.dart'];\n",
  'lib/view.dart': "import 'package:core/core.dart';\n",
  'lib/orphan.dart': '',
  'lib/tokens.g.dart': '',
  'test/helper.dart': "import 'package:app/view.dart';\n",
  'test/view_test.dart': "import 'helper.dart';\n",
  'test/scan_test.dart': "final lib = Directory('lib');\n",
  'test/alone_test.dart': "const id = 'lib';\n",
};

TestReach _reach(List<String> changed) => testsReaching(
  buildRepoMap({
    for (final e in _files.entries) e.key: utf8.encode(e.value),
  }, repo: 'o/r'),
  changed,
  testSources: {
    for (final e in _files.entries)
      if (e.key.contains('test/')) e.key: e.value,
  },
  textOnly: ['text/'],
);

void main() {
  test('follows parts, exports, packages, bin runs and folder scans', () {
    expect(_reach(['packages/core/lib/src/model_part.dart']).tests, [
      'packages/core/test/cli_test.dart',
      'test/view_test.dart',
    ]);
    expect(_reach(['lib/view.dart']).tests, [
      'test/scan_test.dart',
      'test/view_test.dart',
    ]);
  });

  test('a changed test is itself; text files need none', () {
    expect(_reach(['test/alone_test.dart']).tests, ['test/alone_test.dart']);
    final text = _reach(['text/a.md']);
    expect(text.all, isNull);
    expect(text.tests, isEmpty);
  });

  test('unsure is all', () {
    for (final path in [
      'pubspec.yaml',
      'packages/core/bin/cli.dart',
      'lib/gone.dart',
      'lib/orphan.dart',
      'lib/tokens.g.dart',
      'docs/mcp.md',
    ]) {
      expect(_reach([path]).all, contains(path), reason: path);
    }
  });

  test('reads the text paths from ci_scope.py', () {
    expect(ciTextPaths('TEXT = (\n    "text/",\n    "web/",\n)\n'), [
      'text/',
      'web/',
    ]);
    expect(ciTextPaths('nothing'), isEmpty);
  });
}
