import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

Map<String, List<int>> _files(Map<String, String> files) => {
  for (final e in files.entries) e.key: utf8.encode(e.value),
};

/// `from:name:line` for each call [source] makes, defs as the map finds them.
List<String> _calls(
  String source, {
  Set<String> names = const {'helper', 'other', 'Foo', 'Box', 'Bar'},
  Set<String> types = const {'Foo', 'Box'},
}) {
  final map = buildRepoMap(_files({'lib/x.dart': source}), repo: 'me/x');
  return [
    for (final c in dartCallSites(
      source,
      map.files.single.defs,
      names: names,
      types: types,
    ))
      '${c.from}:${c.name}:${c.line}',
  ];
}

void main() {
  List<String> links(Map<String, String> sources) => [
    for (final c in repoMapClaims(
      buildRepoMap(_files(sources), repo: 'me/x'),
      at: '2026-01-01',
    ))
      if (c.r == 'calls')
        '${c.s} > ${c.o}:${c.src.line}'.replaceAll('me/x:', ''),
  ];

  test('Python calls: through imports, on self, from the top level', () {
    expect(
      links({
        'a.py': '''
import util
from util import help as h

class Job(Base):
    def run(self):
        self.step()
        other.help()

    def step(self):
        return h(util.trim(f"{size()}"))  # gone()

def size():
    "gone()"

Job().run()
''',
        'util.py': 'def help():\n    pass\n\ndef trim():\n    pass\n',
        'far.py': 'def gone():\n    pass\n\ndef size():\n    pass\n',
        'lib/x.dart': 'void size() {}\nvoid trim() {}\n',
      }),
      unorderedEquals([
        'a.py#Job.run > a.py#Job.step:6',
        'a.py#Job.step > util.py#help:10',
        'a.py#Job.step > util.py#trim:10',
        'a.py#Job.step > a.py#size:10',
        'a.py > a.py#Job:15',
      ]),
    );
  });

  test('Rust calls: paths, constructors, macros, turbofish', () {
    expect(
      links({
        'Cargo.toml': '[package]\nname = "x"\n',
        'src/main.rs': '''
mod shapes;
macro_rules! say { () => {} }
fn main() {
    let s = shapes::Shape::new(shapes::area::<u8>(1));
    s.draw();
    say!();
    // helper()
}
fn helper<'a>(x: &'a str) {}
''',
        'src/shapes.rs': '''
pub struct Shape;
impl Shape { pub fn new() -> Self { super::helper("draw()") } }
pub fn area<T>() {}
pub fn draw() { area::<Vec<u8>>() }
''',
      }),
      unorderedEquals([
        'src/main.rs#main > src/shapes.rs#Shape:4',
        'src/main.rs#main > src/shapes.rs#area:4',
        'src/main.rs#main > src/main.rs#say!:6',
        'src/shapes.rs > src/main.rs#helper:2',
        'src/shapes.rs#draw > src/shapes.rs#area:4',
      ]),
    );
  });

  group('dartCallSites', () {
    test('one call per declaration and name, at its first line', () {
      expect(
        _calls('''
void first() {
  helper();
  helper();
}

void second() {
  other(helper());
}
'''),
        ['first:helper:2', 'second:other:7', 'second:helper:7'],
      );
    });

    test('comments and strings are not calls, interpolation is', () {
      expect(
        _calls(r'''
void a() {
  // helper()
  /* helper() /* helper() */ other() */
  print('helper()');
  print("""
helper()
""");
  print(r'${helper()}');
  print('$other');
}

void b() {
  print('x ${helper()} y');
}
'''),
        ['b:helper:13'],
      );
    });

    test('keywords never count', () {
      expect(
        _calls(
          '''
void a(bool x) {
  if (x) {}
  while (x) {}
  switch (x) {}
  assert(x);
}
''',
          names: {'if', 'while', 'switch', 'assert', 'super', 'this'},
        ),
        isEmpty,
      );
    });

    test('constructors and statics of known types; member calls skipped', () {
      expect(
        _calls('''
void a(Object x) {
  x.helper();
  obj.Foo();
  Bar.baz();
  Foo.make();
}

void b() {
  Foo();
}

void c() {
  Foo.named();
}

void d() {
  helper<int>();
  Box<List<int>>();
}
'''),
        ['a:Foo:5', 'b:Foo:9', 'c:Foo:13', 'd:helper:17', 'd:Box:18'],
      );
    });

    test('declarations, patterns and annotations are not calls', () {
      expect(
        _calls('''
class Foo {
  const Foo();
  Foo.named(this.x);
  factory Foo.make() => Foo.named(1);
  String helper(int x) => '';
  String? other() => null;
  List<int> nums() => [];
  @Box()
  int y = 0;
}

bool matches(Object o) => switch (o) {
  Foo() => true,
  _ => false,
};

void helper() {}
'''),
        ['Foo:Foo:4'],
      );
    });

    test('call contexts after keywords and operators count', () {
      expect(
        _calls('''
Future<int> a(bool c) async {
  await helper();
  final f = () => other();
  return c ? Foo() : Box();
}
'''),
        ['a:helper:2', 'a:other:3', 'a:Foo:4', 'a:Box:4'],
      );
    });

    test('spread counts, cascade does not; record return types declare', () {
      expect(
        _calls('''
List<int> a(List<int> xs) {
  xs..helper();
  return [...other()];
}

(int, int)? b() {
  return helper();
}

Future<({int a, int b})>
c() async {
  return Foo();
}
'''),
        ['a:other:3', 'b:helper:7', 'c:Foo:12'],
      );
    });

    test(
      'a top-level variable calls from its initializer (rules 5); recursion is kept, also on the declaration line',
      () {
        expect(
          _calls(
            '''
final x = helper();

int fact(int n) {
  return n < 2 ? 1 : n * fact(n - 1);
}

int fib(int n) => n < 2 ? n : fib(n - 1) + fib(n - 2);
''',
            names: {'helper', 'fact', 'fib'},
          ),
          ['x:helper:1', 'fact:fact:4', 'fib:fib:7'],
        );
      },
    );
  });

  group('map', () {
    test('records calls, exports and parts; round-trips', () {
      final map = buildRepoMap(
        _files({
          'pubspec.yaml': 'name: demo\n',
          'lib/a.dart': '''
import 'b.dart';
export 'b.dart';
part 'a_part.dart';

void go() {
  helper();
  print(jsonEncode(1));
}
''',
          'lib/b.dart': 'void helper() {}\n',
          'lib/a_part.dart': "part of 'a.dart';\n\nvoid partFn() {}\n",
        }),
        repo: 'me/demo',
      );
      expect(map.rules, repoMapRules);
      final a = map.files.singleWhere((f) => f.path == 'lib/a.dart');
      expect(a.calls.map((c) => c.toJson()), [
        ['go', 'helper', 6],
      ]);
      expect(a.exports, ['lib/b.dart']);
      expect(a.parts, ['lib/a_part.dart']);
      expect(a.imports, ['lib/a_part.dart', 'lib/b.dart']);
      final back = RepoMap.decode(map.encode());
      expect(back.encode(), map.encode());
      final old = RepoFile.fromJson({
        'path': 'x.dart',
        'lang': 'dart',
        'lines': 1,
        'area': 'x',
      });
      expect([old.calls, old.exports, old.parts], [[], [], []]);
    });
  });

  group('call claims', () {
    late RepoMap map;
    late List<Claim> calls;
    setUp(() {
      map = buildRepoMap(
        _files({
          'pubspec.yaml': 'name: demo\n',
          'lib/a.dart': '''
import 'package:demo/barrel.dart';
import 'one.dart';
import 'two.dart';
import 'shared.dart';
export 'shared.dart';
part 'a_part.dart';

void go() {
  local();
  inPart();
  only();
  both();
  viaBarrel();
  tooDeep();
  notImported();
  fromShared();
  go();
}

void local() {}
''',
          'lib/a_part.dart': '''
part of 'a.dart';

void inPart() {
  local();
}
''',
          'lib/one.dart': 'void only() {}\n\nvoid both() {}\n',
          'lib/two.dart': 'void both() {}\n',
          'lib/barrel.dart': "export 'src/b.dart';\nexport 'src/mid.dart';\n",
          'lib/src/b.dart': 'void viaBarrel() {}\n',
          'lib/src/mid.dart': "export 'deep.dart';\n",
          'lib/src/deep.dart': 'void tooDeep() {}\n',
          'lib/far.dart': 'void notImported() {}\n',
          'lib/shared.dart': 'void fromShared() {}\n',
        }),
        repo: 'me/demo',
      );
      calls = repoMapClaims(
        map,
        at: '2026-12-21',
      ).where((c) => c.r == 'calls').toList();
    });

    Claim to(String name) => calls.singleWhere((c) => c.o.endsWith('#$name'));

    test('same file and same library are extracted', () {
      final local = calls.singleWhere(
        (c) => c.s == 'me/demo:lib/a.dart#go' && c.o.endsWith('#local'),
      );
      expect(local.o, 'me/demo:lib/a.dart#local');
      expect(
        [local.sure, local.src.id, local.src.line],
        ['extracted', 'me/demo:lib/a.dart', 9],
      );
      expect(to('inPart').o, 'me/demo:lib/a_part.dart#inPart');
      expect(to('inPart').sure, 'extracted');
      final back = calls.singleWhere(
        (c) => c.s == 'me/demo:lib/a_part.dart#inPart',
      );
      expect([back.o, back.sure], ['me/demo:lib/a.dart#local', 'extracted']);
      expect(to('go').s, 'me/demo:lib/a.dart#go');
    });

    test('one imported file is inferred, two are ambiguous', () {
      expect(
        [to('only').o, to('only').sure, to('only').why],
        ['me/demo:lib/one.dart#only', 'inferred', 'by name through an import'],
      );
      final both = to('both');
      expect(
        [both.o, both.sure, both.why],
        [
          'me/demo:lib/one.dart#both',
          'ambiguous',
          'several imported files declare this name',
        ],
      );
      expect(both.maybe, [
        'me/demo:lib/one.dart#both',
        'me/demo:lib/two.dart#both',
      ]);
    });

    test('one level of re-export only; outside the imports no claim', () {
      expect(to('viaBarrel').o, 'me/demo:lib/src/b.dart#viaBarrel');
      expect(to('viaBarrel').sure, 'inferred');
      expect(calls.where((c) => c.o.endsWith('#tooDeep')), isEmpty);
      expect(calls.where((c) => c.o.endsWith('#notImported')), isEmpty);
      expect(to('fromShared').o, 'me/demo:lib/shared.dart#fromShared');
    });

    test('written call claims pass checkClaims', () async {
      final dir = await Directory.systemTemp.createTemp('repo_map_calls_');
      try {
        final storage = LocalVaultStorage(dir);
        await writeRepoMapClaims(storage, map, at: '2026-12-21');
        final text = utf8.decode(
          await storage.readBytes(repoAreaClaimPath('me/demo', 'lib')),
        );
        expect(text, contains('"sure":"ambiguous"'));
        expect((await checkClaims(storage)).where((p) => !p.warning), isEmpty);
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });

  test(
    'rules 5: top-level constants, variables and record return types are declarations',
    () {
      final map = buildRepoMap(
        _files({
          'lib/x.dart': '''
const coreRelations = ['a'];
final Map<String, String> snippets = {};
late var counter;
final _pattern = RegExp('x');
Future<(int, String?)> update(
  int a,
) async => (a, null);
Future<({String device, DateTime at})?> readWriter(
  String path,
) async => null;
''',
        }),
        repo: 'me/x',
      );
      final defs = map.files.single.defs.map(
        (d) => '${d.kind} ${d.name} ${d.line}',
      );
      expect(defs, [
        'constant coreRelations 1',
        'variable snippets 2',
        'variable counter 3',
        'variable _pattern 4',
        'function update 5',
        'function readWriter 8',
      ]);
    },
  );

  test('rules 5: type uses outside calls, one per declaration and type', () {
    const source = '''
import 'base.dart';
class Ledger {}

class Card extends Base with Mix implements Face {
  final Ledger ledger;
  Card(this.ledger);
}

Ledger make(List<Card> cards) => Ledger();

bool check(Object o) => o is Card && Ledger.empty;

@Card()
void annotated(Map<String, Ledger> m) {}

final Ledger shared = Ledger();
''';
    final map = buildRepoMap(
      _files({
        'lib/x.dart': source,
        'lib/base.dart':
            'class Base {}\nmixin Mix {}\nabstract class Face {}\n',
      }),
      repo: 'me/x',
    );
    final x = map.files.singleWhere((f) => f.path == 'lib/x.dart');
    expect(x.uses.map((u) => '${u.from}:${u.name}:${u.line}'), [
      'Card:Base:4',
      'Card:Mix:4',
      'Card:Face:4',
      'Card:Ledger:5',
      'make:Ledger:9',
      'make:Card:9',
      'check:Card:11',
      'annotated:Ledger:14',
      'shared:Ledger:16',
    ]);
    final claims = repoMapClaims(map, at: '2026-12-21')
        .where((c) => c.r == 'uses_type')
        .map((c) => '${c.s.split('#').last}>${c.o.split(':').last} ${c.sure}');
    expect(
      claims,
      containsAll([
        'make>lib/x.dart#Ledger extracted',
        'Card>lib/base.dart#Base inferred',
      ]),
    );
  });

  test('declarations: not from strings, but getters and prefixed types', () {
    final map = buildRepoMap(
      _files({
        'lib/a.dart': '''
const page = """
void draw() {
}
class Ghost {}
""";
ui.Image scaled(int x) => make(x);
Future<ui.Image> grey(int x) async {
}
bool get isWide => true;
int get _count {
  return 1;
}
''',
        'b.py':
            'TEXT = """\ndef ghost():\n    pass\n"""\n\ndef real():\n    pass\n',
      }),
      repo: 'me/x',
    );
    expect(
      [
        for (final f in map.files)
          for (final d in f.defs) '${d.kind} ${d.name} ${d.line}',
      ],
      [
        'function real 6',
        'constant page 1',
        'function scaled 6',
        'function grey 7',
        'getter isWide 9',
        'getter _count 10',
      ],
    );
  });
}
