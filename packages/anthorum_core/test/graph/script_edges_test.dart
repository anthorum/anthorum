import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

RepoMap _map(Map<String, String> files) => buildRepoMap({
  for (final e in files.entries) e.key: utf8.encode(e.value),
}, repo: 'me/x');

/// `subject > object` of the claims of [relation].
List<String> _links(RepoMap map, String relation) => [
  for (final c in repoMapClaims(map, at: '2026-01-01'))
    if (c.r == relation) '${c.s} > ${c.o}'.replaceAll('me/x:', ''),
];

void main() {
  test('runs: a workflow, a Makefile, a subprocess; not a document', () {
    final map = _map({
      '.github/workflows/ci.yml':
          'steps:\n  - run: python3 tool/a.py\n# tool/d.py\n',
      'Makefile': 'b:\n\tpython3 tool/b.py\n',
      'run.py': 'import subprocess\nsubprocess.run(["python3", "tool/c.py"])\n',
      'go.dart':
          "import 'lib.dart';\nvoid main() => Process.run('sh', ['tool/e.sh']);\n",
      'say.py': 'print("see tool/d.py")\n',
      'lib.dart': '',
      'README.md': 'Run `python3 tool/d.py`.\n',
      'tool/a.py': '',
      'tool/b.py': '',
      'tool/c.py': '',
      'tool/d.py': '',
      'tool/e.sh': '',
    });
    expect(
      _links(map, 'runs'),
      unorderedEquals([
        '.github/workflows/ci.yml > tool/a.py',
        'Makefile > tool/b.py',
        'run.py > tool/c.py',
        'go.dart > tool/e.sh',
      ]),
    );
    final claim = repoMapClaims(
      map,
      at: '2026-01-01',
    ).firstWhere((c) => c.r == 'runs');
    expect((claim.sure, claim.why), ('inferred', 'named in the text'));
    expect(coreGraphRelations, contains('runs'));
    final back = RepoMap.decode(map.encode());
    expect(back.encode(), map.encode());
    final byPath = {for (final f in back.files) f.path: f};
    expect(byPath['Makefile']!.runs, ['tool/b.py']);
    expect(byPath['tool/a.py']!.toJson(), isNot(contains('runs')));
  });

  test('Python: modules by name', () {
    final map = _map({
      'test/t.py':
          'import sys\nsys.path.insert(0, "../tool")\nimport desktop\n'
          'from phone import ring\n',
      'test/plain.py': 'import desktop\n',
      'tool/desktop.py': '',
      'tool/phone.py': 'def ring():\n    pass\n',
      'x/a/b/deep.py': 'import shared\nimport json\n',
      'x/a/shared.py': '',
      'x/a/json.py': '',
    });
    expect(
      _links(map, 'imports'),
      unorderedEquals([
        'test/t.py > tool/desktop.py',
        'test/t.py > tool/phone.py',
        'test/t.py > ?sys',
        'test/plain.py > ?desktop',
        'x/a/b/deep.py > x/a/shared.py',
        'x/a/b/deep.py > ?json',
      ]),
    );
  });

  test('Rust: #[path], super:: and crate:: calls, another crate', () {
    final map = _map({
      'app/Cargo.toml': '[package]\nname = "app"\n',
      'app/src/lib.rs': '''
mod a;
mod c;
#[path = "../shared/x.rs"]
mod x;
''',
      'app/src/a.rs': '''
mod b;
pub fn near() {}
''',
      'app/src/a/b.rs': '''
fn run() {
    super::near();
    crate::c::far();
    other_crate::hello();
    other_crate::moved();
}
fn near() {}
#[cfg(test)]
mod tests {
    fn t() { super::near(); }
}
''',
      'app/src/c.rs': 'pub fn far() {}\n',
      'app/shared/x.rs': '',
      'other/Cargo.toml': '[package]\nname = "other-crate"\n',
      'other/src/lib.rs': 'mod m;\npub use m::moved;\npub fn hello() {}\n',
      'other/src/m.rs': 'pub fn moved() {}\n',
    });
    expect(
      _links(map, 'imports'),
      contains('app/src/lib.rs > app/shared/x.rs'),
    );
    expect(
      _links(map, 'calls'),
      unorderedEquals([
        'app/src/a/b.rs#run > app/src/a.rs#near',
        'app/src/a/b.rs#run > app/src/c.rs#far',
        'app/src/a/b.rs#run > other/src/lib.rs#hello',
        'app/src/a/b.rs#run > other/src/m.rs#moved',
        'app/src/a/b.rs#tests > app/src/a/b.rs#near',
      ]),
    );
  });
}
