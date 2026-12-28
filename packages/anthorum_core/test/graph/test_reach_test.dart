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
  'test/helper.dart': "import 'package:app/view.dart';\n",
  'test/view_test.dart': "import 'helper.dart';\n",
  'test/scan_test.dart': "final lib = Directory('lib');\n",
  'test/alone_test.dart': "const id = 'lib';\n",
};

Set<String> _reach(String changed) => TestWalk(
  buildRepoMap({
    for (final e in _files.entries) e.key: utf8.encode(e.value),
  }, repo: 'o/r'),
  testSources: {
    for (final e in _files.entries)
      if (e.key.contains('test/')) e.key: e.value,
  },
).reaching([changed]).where((p) => p.endsWith('_test.dart')).toSet();

void main() {
  test('follows parts, exports, packages, bin runs and folder scans', () {
    expect(_reach('packages/core/lib/src/model_part.dart'), {
      'packages/core/test/cli_test.dart',
      'test/view_test.dart',
    });
    expect(_reach('lib/view.dart'), {
      'test/scan_test.dart',
      'test/view_test.dart',
    });
    expect(_reach('test/alone_test.dart'), {'test/alone_test.dart'});
  });
}
