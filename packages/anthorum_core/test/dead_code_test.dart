import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

DeadCodeReport _report(Map<String, String> sources) {
  final files = {for (final e in sources.entries) e.key: utf8.encode(e.value)};
  return findDeadCode(files, buildRepoMap(files, repo: 'made/up'));
}

Map<String, DeadDecl> _decls(Map<String, String> sources) => {
  for (final d in _report(sources).declarations) d.name: d,
};

void main() {
  test('two functions that only call each other are unused', () {
    final dead = _decls({
      'lib/main.dart': 'void main() {}\n',
      'lib/loop.dart':
          'void ping() {\n  pong();\n}\nvoid pong() {\n  ping();\n}\n',
    });
    expect(dead.keys, unorderedEquals(['ping', 'pong']));
    expect(dead['ping']!.status, 'unused');
    expect(dead['ping']!.sure, isTrue);
    expect((dead['ping']!.line, dead['ping']!.lines), (1, 3));
  });

  test('tear-offs, constants and interpolation are uses', () {
    final dead = _decls({
      'lib/main.dart': r'''
import 'parts.dart';

void main() {
  [1].forEach(shout);
  print('${greet()} $name ${limit + 1}');
}
''',
      'lib/parts.dart': '''
void shout(int x) {}
String greet() => 'hi';
const limit = 3;
const name = 'a';
void spare() {}
''',
    });
    expect(dead.keys, ['spare']);
  });

  test('what only tests reach is testOnly, the file too', () {
    final sources = {
      'lib/main.dart': 'void main() {}\n',
      'lib/src/helper.dart': 'int twice(int x) => x * 2;\n',
      'test/helper_test.dart':
          "import '../lib/src/helper.dart';\nvoid main() {\n  twice(1);\n}\n",
    };
    expect(_decls(sources)['twice']!.status, 'testOnly');
    expect(_report(sources).files.single.status, 'testOnly');
  });

  test('a private name is used only inside its own library', () {
    final dead = _report({
      'lib/main.dart': "import 'a.dart';\nvoid main() {\n  a();\n}\n",
      'lib/a.dart':
          "part 'b.dart';\nvoid a() {\n  _here();\n}\nvoid _same() {}\n",
      'lib/b.dart': 'void _here() {}\n',
      'lib/c.dart': 'void _here() {}\nvoid _same() {}\n',
    }).declarations;
    expect(
      [for (final d in dead) '${d.path} ${d.name}'],
      unorderedEquals([
        'lib/a.dart _same',
        'lib/c.dart _here',
        'lib/c.dart _same',
      ]),
    );
  });

  test('a name only in a string or a non-code file is not sure', () {
    final dead = _decls({
      'lib/main.dart': "void main() {\n  print('run later');\n}\n",
      'lib/jobs.dart':
          'void later() {}\nvoid listed() {}\n// gone\nvoid gone() {}\n',
      'config.yaml': 'job: listed\n',
    });
    expect(dead['later']!.why, ['named in a string']);
    expect(dead['listed']!.why, ['named in a non-code file']);
    expect(dead['gone']!.sure, isTrue);
  });

  test('an export, an entry-point pragma and an extension', () {
    final dead = _decls({
      'lib/made.dart': "export 'src/api.dart';\n",
      'lib/src/api.dart': '''
void offered() {}
@pragma('vm:entry-point')
void fromNative() {}
extension Shout on String {
  String shout() => loud(this);
}
String loud(String s) => s;
''',
    });
    expect(dead.keys, ['offered']);
    expect(dead['offered']!.why, ['exported by a public library']);
  });

  test('a Python method is used by its name; decorators are roots', () {
    final dead = _decls({
      'app.py': '''
from shapes import Box, unused

# unused()
print(f"{Box(1).area()}")
''',
      'shapes.py': '''
class Box:
    def __init__(self, side):
        self.side = check(side)

    def area(self):
        return self.side ** 2

    def volume(self):
        return 0

@route("/x")
def handler():
    pass

def check(x):
    return x

def unused():
    pass
''',
    });
    expect(dead.keys, unorderedEquals(['Box.volume', 'unused']));
  });

  test('a file nothing imports', () {
    final report = _report({
      'lib/main.dart': "import 'src/used.dart';\nvoid main() {\n  used();\n}\n",
      'lib/src/used.dart': 'void used() {}\n',
      'lib/src/alone.dart': 'const a = 1;\n',
      'bin/run.dart': 'void main() {}\n',
    });
    expect(
      [for (final f in report.files) '${f.status} ${f.path}'],
      ['unused lib/src/alone.dart'],
    );
    expect(report.under('lib/src/').files, hasLength(1));
    expect(report.under('bin').files, isEmpty);
    expect(report.toJson()['fileCount'], 1);
    expect(report.toText(lines: 2).split('\n'), hasLength(2));
  });
}
