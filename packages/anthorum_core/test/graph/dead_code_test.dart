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
    expect(report.under(['lib/src/']).files, hasLength(1));
    expect(report.under(['bin']).files, isEmpty);
    expect(report.toJson()['fileCount'], 1);
    expect(report.toText(lines: 2).split('\n'), hasLength(2));
  });

  test('Rust: impl, uses, tests and what is called from outside', () {
    final report = _report({
      'Cargo.toml': '[package]\nname = "x"\n',
      'src/main.rs': '''
mod shapes;
use shapes::{Used, Imported};
fn main() { Used::new().draw(); }
''',
      'src/shapes.rs': '''
pub struct Used;
impl Used {
    pub fn new() -> Self { helper(); Used }
}
pub struct Imported { a: u8 }
impl Default for Imported {
    fn default() -> Self { only_dead() }
}
fn helper() {}
fn only_dead() -> Imported { todo!() }
#[unsafe(no_mangle)]
pub extern "C" fn from_swift() { called_by_swift() }
fn called_by_swift() {}
/// Text.
#[frb(sync)]
pub fn from_dart() {}
fn for_tests() {}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn it_works() { for_tests(); }
}
''',
    });
    expect(
      {for (final d in report.declarations) d.name: (d.status, d.sure)},
      {
        'Imported': ('unused', true),
        'only_dead': ('unused', true),
        'for_tests': ('testOnly', true),
      },
    );
    expect(report.files, isEmpty);
  });

  test('a Python script runs its top level, not all it defines', () {
    final report = _report({
      'tool/job.py': '''
from http.server import BaseHTTPRequestHandler

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        pass

def run():
    print(Handler)

def left_over():
    pass

if __name__ == "__main__":
    run()
''',
    });
    // The server calls `do_GET`.
    expect(
      {for (final d in report.declarations) d.name: d.sure},
      {'left_over': true},
    );
  });

  test('a generated file uses code but is never reported', () {
    final report = _report({
      'lib/main.dart': 'void main() {}\n',
      'lib/gen.dart':
          '// AUTOGENERATED by a tool, do not edit.\n'
          "import 'api.dart';\nvoid wire() => api();\n",
      'lib/api.dart': 'void api() {}\n',
    });
    expect(report.declarations, isEmpty);
    expect(report.files, isEmpty);
  });

  Map<String, DeadFile> scripts(Map<String, String> sources) => {
    for (final f in _report(sources).files)
      if (f.group == 'script') f.path: f,
  };

  test('a script needs a caller that runs', () {
    final dead = scripts({
      'Makefile': 'all:\n\tpython3 tool/built.py\n# tool/noted.sh\n',
      '.github/workflows/ci.yml': 'run: bash tool/ci.sh\n',
      'tool/built.py': 'import shared\nshared.go()\n',
      'tool/shared.py': 'def go():\n    pass\n',
      'tool/ci.sh': 'here=\$(dirname "\$0")\n"\$here/w\${1}_step.sh"\n',
      'tool/w1_step.sh': 'dart run tool/last.dart\n',
      'tool/last.dart': 'void main() {}\n',
      'tool/noted.sh': 'echo\n',
      'tool/old_loop.sh': 'bash tool/old_step.sh\n',
      'tool/old_step.sh': 'bash tool/old_loop.sh\n',
      'tool/checked.py': 'print(1)\n',
      'tool/test_checked.py': 'import checked\n',
      'tool/by_hand.py': '"""Run tool/noted.sh first."""\nprint(1)\n',
      'README.md': 'Run `python3 tool/by_hand.py` in May.\n',
      'docs/2026-01-02-done.md': 'We ran tool/noted.sh.\n',
      'bin/app.dart': 'void main() {}\n',
    });
    expect(
      {for (final f in dead.values) f.path: (f.status, f.why.join())},
      {
        'tool/noted.sh': ('unused', ''),
        'tool/old_loop.sh': ('unused', ''),
        'tool/old_step.sh': ('unused', ''),
        'tool/checked.py': ('testOnly', ''),
        'tool/by_hand.py': ('unused', 'named in README.md'),
      },
    );
  });

  test('a script is found by its folder when names repeat', () {
    final dead = scripts({
      'Makefile': 'all:\n\tbash a/run.sh\n\tpython3 -m pkg.job\n',
      'a/run.sh': './step.sh\n',
      'a/step.sh': 'echo\n',
      'b/run.sh': 'echo\n',
      'b/step.sh': 'echo\n',
      'pkg/job.py': 'if __name__ == "__main__":\n    print(1)\n',
    });
    expect(dead.keys, unorderedEquals(['b/run.sh', 'b/step.sh']));
  });

  test('a manifest names entry points', () {
    final report = _report({
      'browser/manifest.json':
          '{"background": {"service_worker": "background.js"}}\n',
      'browser/background.js': 'import "./used.js";\n',
      'browser/used.js': 'let a = 1;\n',
      'browser/left.js': 'let b = 1;\n',
      'data/list.json': '["left.js"]\n',
    });
    expect([for (final f in report.files) f.path], ['browser/left.js']);
  });

  test('a Python name is looked up in what the file imports', () {
    final dead = _decls({
      'app/main.py': '''
import jobs
from app import hub

def load():
    pass

def cmd_list():
    pass

if __name__ == "__main__":
    load()
    jobs.start()
    hub.deep()
    getattr(jobs, "cmd_" + "x")
''',
      'app/hub.py': 'from app.inner import *\n',
      'app/inner.py': 'def deep():\n    pass\n',
      'jobs.py': '''
def start():
    """stop"""
    print("please stop it")

def stop():
    pass
''',
      // Same names, but nobody imports this file's `load`.
      'other.py': 'def load():\n    pass\n\ndef hook():\n    pass\n',
      'pyproject.toml': 'run = "other:hook"\n',
      'README.md': 'You can load and stop.\n',
    });
    expect(
      {for (final d in dead.values) '${d.path} ${d.name}': d.why.join()},
      {
        'jobs.py stop': '',
        'other.py load': '',
        'app/main.py cmd_list': 'named in a string',
      },
    );
  });

  test('a private Rust item is looked up in its module, others in reach', () {
    final dead = _decls({
      'a/Cargo.toml': '[package]\nname = "a"\n',
      'a/src/main.rs': '''
mod one;
mod two;
const NAME: &str = "x";
fn main() { one::go(); step(); println!("{NAME}"); }
fn step() {}
''',
      'a/src/one.rs': 'pub fn go() {}\nfn step() {}\n',
      'a/src/two.rs': '''
fn quoted() -> &'static str { r#"a "quoted" step"# }
pub fn shared() {}
''',
      'b/Cargo.toml': '[package]\nname = "b"\n',
      'b/src/main.rs': 'fn main() { shared(); quoted(); }\nfn shared() {}\n',
    });
    expect(
      {for (final d in dead.values) '${d.path} ${d.name}': d.sure},
      {
        'a/src/one.rs step': true,
        'a/src/two.rs quoted': true,
        'a/src/two.rs shared': true,
      },
    );
  });

  test('data tables and fixtures are apart from unused code', () {
    final report = _report({
      'pubspec.yaml': 'name: app\n',
      'lib/main.dart': 'void main() {}\n',
      'lib/src/table.dart': '''
const prices = <String, int>{
  'a': 1,
  'b': 2,
  'c': 3,
};
final handlers = {
  'a': () => 1,
  'b': () => 2,
  'c': () => 3,
};
class Sizes {
  const Sizes._();
  static const small = 1;
  static const all = {'x': 1};
}
class Work {
  static const a = 1;
  static const b = 1;
  int twice() => 2;
}
''',
      'trial/pages.dart': 'final pages = [];\nint build() => 1;\n',
      'test/pages_test.dart':
          "import '../trial/pages.dart';\nvoid main() => build(pages);\n",
      'names.py': '''
class Colours:
    red = 1
    blue = 2
    green = 3
''',
    });
    expect([
      for (final d in report.declarations) d.name,
    ], unorderedEquals(['handlers', 'Work']));
    expect(
      {for (final d in report.dataDeclarations) d.name: d.group},
      {
        'prices': 'data',
        'Sizes': 'data',
        'Colours': 'data',
        'pages': 'fixture',
        'build': 'fixture',
      },
    );
    expect(
      {for (final f in report.dataFiles) f.path: f.group},
      {'trial/pages.dart': 'fixture', 'names.py': 'data'},
    );
    expect(report.certain.dataDeclarations, isEmpty);
    expect(report.toText().split('\n').first, contains('apart from those, 7'));
    final again = DeadCodeReport.fromJson(
      jsonDecode(jsonEncode(report.toJson())) as Map<String, dynamic>,
    );
    expect(again.toText(), report.toText());
  });

  test('the map keeps the sure ones and draws them as a tree', () {
    final files = {
      for (final e in {
        'lib/main.dart': "import 'src/a.dart';\nvoid main() => used();\n",
        'lib/src/a.dart': 'void used() {}\n\nvoid left() {\n  print(1);\n}\n',
        'README.md': 'Words.\n',
      }.entries)
        e.key: utf8.encode(e.value),
    };
    final map = buildRepoMap(files, repo: 'o/r');
    map.dead = findDeadCode(files, map).certain;
    final again = RepoMap.decode(map.encode());
    expect(again.encode(), map.encode());
    expect(repoMapSummary(again), contains('lib/src/a.dart#left'));

    final tree = codeSizeTree(again);
    expect((tree.unit, tree.root.size), ('lines', 7));
    final flagged = tree.flagged.single;
    expect(flagged.path, 'lib/src/a.dart/left');
    expect((flagged.node.flag, flagged.node.size), ('unused', 3));
    expect(flagged.node.why, 'function, line 3');
  });

  group('members, fields and parameters (FAST.51, FAST.58)', () {
    Map<String, DeadDecl> members(Map<String, String> sources) => {
      for (final d in _report({
        'lib/main.dart': "import 'store.dart';\nvoid main() => open();\n",
        ...sources,
      }).members)
        d.name: d,
    };

    test('a method only a test calls, a getter nobody reads', () {
      final found = members({
        'lib/store.dart': '''
void open() => Store(1, 2, wide: 3).save();

class Store {
  Store(this.read, this.unread, {required this.wide});
  final int read;
  final int unread;
  final int wide;
  int latest = 0;

  void save() {
    latest = read;
  }

  int count() {
    return 1;
  }

  int get spare => 2;

  @override
  String toString() => 'Store';

  static const limit = 3;
  static int twice() => limit * 2;
}
''',
        'test/store_test.dart':
            "import '../lib/store.dart';\nvoid main() => Store(1, 2, wide: 3).count();\n",
      });
      expect(
        {for (final d in found.values) d.name: d.status},
        {
          'Store.count': 'testOnly',
          'Store.unread': 'unused',
          'Store.wide': 'unused',
          'Store.latest': 'unused',
          'Store.spare': 'unused',
          'Store.twice': 'unused',
        },
      );
      expect(
        (found['Store.count']!.line, found['Store.count']!.lines),
        (14, 3),
      );
    });

    test('a pattern, a cascade and dot shorthand read a member', () {
      expect(
        members({
          'lib/store.dart': '''
void open() {
  final s = Store.empty()..name = 'a';
  Kind k = .first();
  if (s case Store(wide: 3)) print(k);
  print(s.name);
}

class Store {
  Store.empty();
  String name = '';
  int wide = 0;
}

class Kind {
  Kind.first();
}
''',
        }),
        isEmpty,
      );
    });

    test('parameters the body never reads; not of callbacks or overrides', () {
      final found = members({
        'lib/store.dart': r'''
void open() {
  plain(1, 2, named: 3);
  [1].forEach(handed);
  Base().hook(1);
  Child().hook(1);
  text('a');
}

int plain(int a, int b, {int named = 0, int Function(int)? done}) => a;
void handed(int x) {
  print('');
}
void text(String shown) => print('$shown');

class Base {
  void hook(int x) {
    print('');
  }
}

class Child extends Base {
  @override
  void hook(int x) => print('');
}
''',
      });
      expect(found.keys, ['plain(b)', 'plain(named)', 'plain(done)']);
    });
  });

  test('callbacks of a Python base class are called by it', () {
    final found = _decls({
      'tool/read.py': '''
from html.parser import HTMLParser

class Text(HTMLParser):
    def handle_data(self, data):
        print(data)

    def spare(self):
        return 1

if __name__ == "__main__":
    Text().feed("")
''',
    });
    expect(found.keys, ['Text.spare']);
  });

  test('several paths, and a check that its test runs in CI', () {
    final report = _report({
      'lib/a.dart': 'void a() {}\n',
      'lib/b.dart': 'void b() {}\n',
      'tool/lint.py': 'import sys\nsys.exit(1)\n',
      'test/test_lint.py':
          'import subprocess\nsubprocess.run(["tool/lint.py"])\n',
      'docs/guide.md': 'Run `tool/lint.py`.\n',
    });
    expect(
      [
        for (final d in report.under(['lib/a.dart', 'tool']).declarations)
          d.name,
      ],
      ['a'],
    );
    final lint = report.under(['tool']).files.single;
    expect(lint.why, [
      'named in docs/guide.md',
      'run in CI by test/test_lint.py',
    ]);
  });
}
