import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

Map<String, List<int>> _files(Map<String, String> files) => {
  for (final e in files.entries) e.key: utf8.encode(e.value),
};

void main() {
  test('another checkout inside a folder is not part of its map', () async {
    final root = await Directory.systemTemp.createTemp('repo-map');
    addTearDown(() => root.delete(recursive: true));
    for (final path in [
      '.git/HEAD',
      'lib/a.dart',
      'trees/one/.git',
      'trees/one/lib/a.dart',
      'module/.git/HEAD',
      'module/b.dart',
      'node_modules/x/c.js',
      'trees/readme.md',
    ]) {
      final file = File('${root.path}/$path');
      await file.parent.create(recursive: true);
      await file.writeAsString('x');
    }
    final (files, tooBig) = await readRepoDirectory(root);
    expect(files.keys.toSet(), {'lib/a.dart', 'trees/readme.md'});
    expect(tooBig, 0);
  });

  group('parseGitHubRepo', () {
    test('reads owner/name from repository pages', () {
      expect(
        parseGitHubRepo('https://github.com/ggml-org/llama.cpp')?.slug,
        'ggml-org/llama.cpp',
      );
      expect(
        parseGitHubRepo('https://github.com/godot-rust/gdext/pull/1415')?.slug,
        'godot-rust/gdext',
      );
      expect(parseGitHubRepo('https://www.github.com/a/b.git')?.slug, 'a/b');
      expect(
        parseGitHubRepo('berlogabob/TypstSeq')?.slug,
        'berlogabob/TypstSeq',
      );
    });

    test('ignores pages that are not repositories', () {
      expect(parseGitHubRepo('https://github.com/topics/rust'), isNull);
      expect(parseGitHubRepo('https://github.com/settings/tokens'), isNull);
      expect(parseGitHubRepo('https://github.com/someone'), isNull);
      expect(parseGitHubRepo('https://gitlab.com/a/b'), isNull);
      expect(parseGitHubRepo('not a url'), isNull);
      expect(parseGitHubRepo(null), isNull);
    });

    test('a note names its repo by github, then url', () {
      expect(
        repoOfProperties({
          'github': 'a/b',
          'url': 'https://github.com/c/d',
        })?.slug,
        'a/b',
      );
      expect(
        repoOfProperties({'url': 'https://github.com/c/d/issues/3'})?.slug,
        'c/d',
      );
      expect(repoOfProperties({'url': 'https://example.com'}), isNull);
      expect(
        repoMapPath(const GitHubRepoRef('c', 'd')),
        '_system/derived/repo-map@1/c__d.json',
      );
    });
  });

  group('buildRepoMap', () {
    final repo = _files({
      'README.md': '# Demo\n\n## Install\n',
      'pubspec.yaml': 'name: demo\n',
      'lib/main.dart':
          "import 'package:demo/models/note.dart';\nimport 'package:flutter/material.dart';\nimport 'src/util.dart';\n\nvoid main() {\n}\n",
      'lib/models/note.dart':
          "import 'dart:convert';\n\nclass Note {\n}\n\nenum Kind { a }\n",
      'lib/src/util.dart':
          "import '../models/note.dart';\n\nString slug(String s) {\n  return s;\n}\n",
      'tool/run.py':
          'import os\nfrom helpers import thing\nfrom . import other\n\nclass Runner:\n    def go(self):\n        pass\n\ndef main():\n    pass\n',
      'tool/helpers.py': 'def thing():\n    pass\n',
      'tool/other.py': '',
      'web/app.ts':
          "import { x } from './lib/x';\nimport React from 'react';\nimport { y } from '@scope/pkg/y';\nexport function start() {}\nexport const go = async () => 1;\nexport interface Props {}\n",
      'web/lib/x.ts': 'export class X {}\n',
      'native/Cargo.toml': '[package]\nname = "native"\n',
      'native/src/lib.rs':
          'mod api;\nuse crate::api::Thing;\nuse serde::Serialize;\npub fn run() {}\npub struct Engine;\n',
      'native/src/api.rs': 'pub trait Thing {}\n',
      'node_modules/react/index.js': 'module.exports = 1;\n',
      'assets/logo.png': '\u0000PNG',
    });
    final map = buildRepoMap(repo, repo: 'me/demo', commit: 'abcdef1234');

    test('skips generated folders and marks binaries', () {
      expect(
        map.files.map((f) => f.path),
        isNot(contains('node_modules/react/index.js')),
      );
      expect(map.skipped, 1);
      expect(
        map.files.firstWhere((f) => f.path == 'assets/logo.png').lang,
        'binary',
      );
      expect(map.readme, 'README.md');
    });

    test('finds declarations with line numbers', () {
      RepoFile file(String p) => map.files.firstWhere((f) => f.path == p);
      expect(
        file(
          'lib/models/note.dart',
        ).defs.map((d) => '${d.kind} ${d.name}:${d.line}'),
        ['class Note:3', 'enum Kind:6'],
      );
      expect(file('lib/main.dart').defs.map((d) => d.name), ['main']);
      expect(file('lib/src/util.dart').defs.map((d) => d.name), ['slug']);
      expect(file('tool/run.py').defs.map((d) => '${d.kind} ${d.name}'), [
        'class Runner',
        'method Runner.go',
        'function main',
      ]);
      expect(file('web/app.ts').defs.map((d) => '${d.kind} ${d.name}'), [
        'function start',
        'function go',
        'interface Props',
      ]);
      expect(file('native/src/lib.rs').defs.map((d) => '${d.kind} ${d.name}'), [
        'function run',
        'class Engine',
      ]);
      expect(file('native/src/api.rs').defs.map((d) => '${d.kind} ${d.name}'), [
        'interface Thing',
      ]);
      expect(file('README.md').defs.map((d) => d.name), ['Demo', 'Install']);
    });

    test('resolves imports inside the repository', () {
      RepoFile file(String p) => map.files.firstWhere((f) => f.path == p);
      expect(file('lib/main.dart').imports, [
        'lib/models/note.dart',
        'lib/src/util.dart',
      ]);
      expect(file('lib/main.dart').external, ['flutter']);
      expect(file('lib/models/note.dart').external, ['dart:convert']);
      expect(file('lib/src/util.dart').imports, ['lib/models/note.dart']);
      expect(file('tool/run.py').imports, ['tool/helpers.py', 'tool/other.py']);
      expect(file('tool/run.py').external, ['os']);
      expect(file('web/app.ts').imports, ['web/lib/x.ts']);
      expect(file('web/app.ts').external, ['@scope/pkg', 'react']);
      expect(file('native/src/lib.rs').imports, ['native/src/api.rs']);
      expect(file('native/src/lib.rs').external, ['serde']);
      expect(file('lib/models/note.dart').importedBy, 2);
    });

    test('groups files into areas with dependency edges', () {
      expect(map.areas.map((a) => a.id).toSet(), {
        '(root)',
        'lib',
        'tool',
        'web',
        'native',
        'assets',
      });
      expect(map.areas.firstWhere((a) => a.id == 'lib').mainLang, 'dart');
      expect(map.areaEdges, isEmpty, reason: 'no imports cross areas here');
    });

    test('a big top folder splits into subfolders', () {
      final big = _files({
        for (var i = 0; i < 12; i++)
          'lib/ui/w$i.dart': "import '../core/c0.dart';\n",
        for (var i = 0; i < 12; i++) 'lib/core/c$i.dart': 'class C$i {}\n',
        'lib/main.dart': '',
        'test/a_test.dart': "import '../lib/core/c1.dart';\n",
      });
      final m = buildRepoMap(big, repo: 'me/big');
      expect(m.areas.map((a) => a.id).toSet(), {
        'lib/ui',
        'lib/core',
        'lib',
        'test',
      });
      expect(m.areaEdges.map((e) => '${e.from}>${e.to}:${e.count}'), [
        'lib/ui>lib/core:12',
        'test>lib/core:1',
      ]);
    });

    test('is deterministic and round-trips through JSON', () {
      final again = buildRepoMap(
        Map.fromEntries(repo.entries.toList().reversed),
        repo: 'me/demo',
        commit: 'abcdef1234',
      );
      expect(again.encode(), map.encode());
      expect(RepoMap.decode(map.encode()).encode(), map.encode());
      final changed = buildRepoMap({
        ...repo,
        'tool/other.py': utf8.encode('x = 1\n'),
      }, repo: 'me/demo');
      expect(changed.inputSha, isNot(map.inputSha));
    });

    test('summary fits the budget and lists areas, ranks and packages', () {
      final text = repoMapSummary(map);
      expect(text, startsWith('me/demo @ abcdef1 · 14 files'));
      expect(text, contains('- lib: 3 files, dart'));
      expect(
        text,
        contains(
          'Most imported files:\n- lib/models/note.dart (2): Note, Kind',
        ),
      );
      expect(
        text,
        contains(
          'Outside packages: @scope/pkg (1), flutter (1), react (1), serde (1)',
        ),
      );
      expect(repoMapSummary(map, budget: 120).length, lessThanOrEqualTo(120));
      final area = repoMapSummary(map, area: 'lib');
      expect(
        area,
        contains(
          '- lib/models/note.dart (dart, 6 lines, imported by 2): class Note:3, enum Kind:6',
        ),
      );
      expect(
        repoMapSummary(map, area: 'nope'),
        contains('No area named "nope"'),
      );
    });
  });

  test('Go packages, C includes, Kotlin imports and Godot loads resolve', () {
    final m = buildRepoMap(
      _files({
        'go.mod': 'module example.com/app\n',
        'cmd/main.go':
            'package main\n\nimport (\n  "fmt"\n  "example.com/app/internal/db"\n  "github.com/x/y/z"\n)\n\nfunc main() {}\n',
        'internal/db/db.go':
            'package db\n\ntype Store struct {}\nfunc (s *Store) Get() {}\n',
        'fw/src/main.cpp':
            '#include "motor.h"\n#include <Arduino.h>\nvoid setup() {\n}\n',
        'fw/src/motor.h': 'struct Motor {\n};\n',
        'android/app/src/main/kotlin/org/x/Main.kt':
            'package org.x\nimport org.x.util.Helper\nimport androidx.core.View\nclass Main\nfun start() {}\n',
        'android/app/src/main/kotlin/org/x/util/Helper.kt':
            'package org.x.util\nobject Helper\n',
        'game/project.godot': '[application]\n',
        'game/player.gd':
            'extends "res://base.gd"\nclass_name Player\nvar s = preload("res://scenes/s.gd")\nfunc _ready():\n\tpass\n',
        'game/base.gd': 'func hit():\n\tpass\n',
        'game/scenes/s.gd': '',
      }),
      repo: 'me/mixed',
    );
    RepoFile file(String p) => m.files.firstWhere((f) => f.path == p);
    expect(file('cmd/main.go').imports, ['internal/db/']);
    expect(file('cmd/main.go').external, ['github.com/x/y']);
    expect(file('internal/db/db.go').defs.map((d) => d.name), ['Store', 'Get']);
    expect(
      m.areaEdges.map((e) => '${e.from}>${e.to}'),
      contains('cmd>internal'),
    );
    expect(file('fw/src/main.cpp').imports, ['fw/src/motor.h']);
    expect(file('fw/src/main.cpp').defs.map((d) => d.name), ['setup']);
    expect(file('android/app/src/main/kotlin/org/x/Main.kt').imports, [
      'android/app/src/main/kotlin/org/x/util/Helper.kt',
    ]);
    expect(file('android/app/src/main/kotlin/org/x/Main.kt').external, [
      'androidx.core',
    ]);
    expect(file('game/player.gd').imports, [
      'game/base.gd',
      'game/scenes/s.gd',
    ]);
    expect(file('game/player.gd').defs.map((d) => d.name), [
      'Player',
      '_ready',
    ]);
  });

  test('Rust use groups, sibling crates, constants and macros (rules 2)', () {
    final m = buildRepoMap(
      _files({
        'Cargo.toml': '[workspace]\nmembers = ["core", "ffi"]\n',
        'ffi/Cargo.toml': '[package]\nname = "my-ffi"\nversion = "0.1.0"\n',
        'ffi/src/lib.rs': 'pub mod sys;\n',
        'ffi/src/sys.rs': 'pub fn raw() {}\n',
        'core/Cargo.toml': '[package]\nname = "core-x"\n',
        'core/src/lib.rs':
            'mod obj;\nmod conv;\npub use obj::*;\nuse crate::{conv, obj::gd::{Gd, self}};\n'
            'use my_ffi::sys as s;\nuse serde::Deserialize;\n'
            'pub const MAX: u8 = 3;\nstatic mut COUNT: u32 = 0;\n'
            'pub type Id = u64;\nmacro_rules! bail {\n  () => {};\n}\n',
        'core/src/conv.rs': 'pub fn to() {}\n',
        'core/src/obj/mod.rs': 'pub mod gd;\nuse super::conv;\n',
        'core/src/obj/gd.rs': 'pub struct Gd;\n',
      }),
      repo: 'me/rs',
    );
    RepoFile file(String p) => m.files.firstWhere((f) => f.path == p);
    expect(file('core/src/lib.rs').imports, [
      'core/src/conv.rs',
      'core/src/obj/gd.rs',
      'core/src/obj/mod.rs',
      'ffi/src/sys.rs',
    ]);
    expect(file('core/src/lib.rs').external, ['serde']);
    expect(file('core/src/obj/mod.rs').imports, [
      'core/src/conv.rs',
      'core/src/obj/gd.rs',
    ]);
    expect(file('core/src/lib.rs').defs.map((d) => '${d.kind} ${d.name}'), [
      'constant MAX',
      'constant COUNT',
      'type Id',
      'macro bail!',
    ]);
    expect(m.rules, repoMapRules);
  });

  test('TS path aliases and package.json imports resolve (rules 2)', () {
    final m = buildRepoMap(
      _files({
        'web/package.json': '{"imports": {"#lib/*": "./src/lib/*"}}',
        'web/tsconfig.json':
            '{\n  // comment\n  "compilerOptions": {\n    "baseUrl": ".",\n'
            '    "paths": {"@ui/*": ["../ui/src/*/index.ts"], "@x": ["node_modules/x"],},\n  },\n}\n',
        'web/src/app.ts':
            "import { a } from '#lib/util.ts';\nimport { B } from '@ui/button';\n"
            "import x from '@x';\nimport y from 'lodash';\n"
            "export const LIMIT = 5;\nexport const run = () => 1;\n"
            "exports.getView = functions.https.onCall(() => {});\n",
        'web/src/lib/util.ts': 'export function a() {}\n',
        'ui/src/button/index.ts': 'export class B {}\n',
      }),
      repo: 'me/ts',
    );
    final app = m.files.firstWhere((f) => f.path == 'web/src/app.ts');
    expect(app.imports, ['ui/src/button/index.ts', 'web/src/lib/util.ts']);
    expect(app.external, ['@x', 'lodash']);
    expect(app.defs.map((d) => '${d.kind} ${d.name}'), [
      'constant LIMIT',
      'function run',
      'export getView',
    ]);
  });

  test('C signatures over several lines, prototypes in headers, C++ owners', () {
    final m = buildRepoMap(
      _files({
        'src/ggml.c':
            'struct ggml_tensor * ggml_new_2d(\n        struct ggml_context * ctx,\n'
            '        int64_t ne0) {\n    return 0;\n}\n'
            'static __attribute__((noinline)) int fast(int a,\n    int b)\n{\n}\n'
            '    if (x(\n      y)) {\n',
        'src/ggml.h':
            'GGML_API int ggml_init(int flags);\n'
            'int  ggml_free(\n    int ctx);\n#define MAX(a) (a)\n',
        'src/graph.cpp':
            'void llm_graph_result::add_input(int i) {\n}\n'
            'llama_model::graph::graph(const params & p) : base(p) {\n}\n',
      }),
      repo: 'me/c',
    );
    List<String> defs(String p) => [
      for (final d in m.files.firstWhere((f) => f.path == p).defs) d.name,
    ];
    expect(defs('src/ggml.c'), ['ggml_new_2d', 'fast']);
    expect(defs('src/ggml.h'), ['ggml_init', 'ggml_free']);
    expect(defs('src/graph.cpp'), [
      'llm_graph_result::add_input',
      'llama_model::graph::graph',
    ]);
  });

  test('build output and private names stay out of the way', () {
    final m = buildRepoMap(
      _files({
        'docs/main.dart.js': 'var a=1;',
        'docs/flutter.js': '(()=>{${'var x=1;' * 400}})();',
        'web/app.min.js': 'x',
        'lib/song.g.dart': "part of 'song.dart';",
        'lib/song.dart':
            "part 'song.g.dart';\nclass _Sentinel {}\nclass Song {}\n",
      }),
      repo: 'me/web',
    );
    RepoFile file(String p) => m.files.firstWhere((f) => f.path == p);
    for (final p in [
      'docs/main.dart.js',
      'docs/flutter.js',
      'web/app.min.js',
      'lib/song.g.dart',
    ]) {
      expect(file(p).lang, 'generated', reason: p);
    }
    expect(m.langs, {'dart': 1});
    expect(file('lib/song.dart').mainDefs.map((d) => d.name), [
      'Song',
      '_Sentinel',
    ]);
  });

  test('change between pins: files and areas added, removed, changed', () {
    final before = buildRepoMap(
      _files({
        'lib/a.dart': 'class A {}\n',
        'lib/b.dart': 'class B {}\n',
        'old/x.py': 'def x():\n    pass\n',
      }),
      repo: 'me/r',
      commit: 'aaaaaaa1',
    );
    final after = buildRepoMap(
      _files({
        'lib/a.dart': 'class A {}\nclass A2 {}\n',
        'lib/b.dart': 'class B {}\n',
        'lib/c.dart': 'class C {}\n',
        'audio/rec.dart': 'class Rec {}\n',
      }),
      repo: 'me/r',
      commit: 'bbbbbbb2',
    );
    final change = diffRepoMaps(before, after);
    expect(change.from, 'aaaaaaa1');
    expect(change.added, ['audio/rec.dart', 'lib/c.dart']);
    expect(change.removed, ['old/x.py']);
    expect(change.changed, ['lib/a.dart']);
    expect(change.areasAdded, ['audio']);
    expect(change.areasRemoved, ['old']);
    expect(
      change.summary,
      '+2 files, -1, 1 changed; new area audio; area gone old',
    );
    after.change = change;
    final back = RepoMap.decode(after.encode());
    expect(back.change!.toJson(), change.toJson());
    expect(
      repoMapSummary(back),
      contains(
        'Since aaaaaaa: +2 files, -1, 1 changed; new area audio; area gone old',
      ),
    );
    expect(diffRepoMaps(after, after).isEmpty, isTrue);
  });

  test('a note names files of mapped repos by path', () {
    final index = RepoPathIndex()
      ..add('berlogabob/TypstSeq', [
        'packages/anthorum_core/lib/src/repo_map.dart',
        'packages/anthorum_core/bin/mcp.dart',
        'docs/mcp.md',
        'README.md',
        'lib/main.dart',
        'packages/x/lib/main.dart',
      ])
      ..add('me/other', ['src/app.ts', 'README.md']);
    final found = index.mentionsIn(
      'See `packages/anthorum_core/lib/src/repo_map.dart:120`, docs/mcp.md and '
      'lib/src/repo_map.dart again. README.md alone, main.dart alone, '
      'ambiguous x/lib/main.dart is unique, https://github.com/a/docs/mcp.md '
      'is a URL, ./src/app.ts is relative.',
    );
    expect(
      [
        for (final m in found)
          '${m.repo} ${m.path}${m.line == null ? '' : ':${m.line}'}',
      ],
      [
        'berlogabob/TypstSeq packages/anthorum_core/lib/src/repo_map.dart:120',
        'berlogabob/TypstSeq docs/mcp.md',
        'berlogabob/TypstSeq packages/x/lib/main.dart',
        'me/other src/app.ts',
      ],
    );
    expect(RepoPathIndex().mentionsIn('docs/mcp.md'), isEmpty);
  });

  test('a map saved before rules has rules 1', () {
    final json =
        jsonDecode(buildRepoMap(_files({'a.py': ''}), repo: 'me/a').encode())
              as Map<String, dynamic>
          ..remove('rules');
    expect(RepoMap.fromJson(json).rules, 1);
  });

  test('a GitHub zipball is read in memory without its top folder', () {
    final archive = Archive()
      ..add(ArchiveFile.bytes('me-repo-abc/README.md', utf8.encode('# R\n')))
      ..add(
        ArchiveFile.bytes(
          'me-repo-abc/src/a.py',
          utf8.encode('def f():\n    pass\n'),
        ),
      )
      ..add(ArchiveFile.bytes('me-repo-abc/node_modules/x.js', utf8.encode('')))
      ..add(ArchiveFile.bytes('me-repo-abc/../evil.txt', utf8.encode('')));
    final (files, tooBig) = readRepoZip(ZipEncoder().encodeBytes(archive));
    expect(files.keys.toList()..sort(), ['README.md', 'src/a.py']);
    expect(tooBig, 0);
  });

  test('code kept in a Dart string declares nothing', () {
    final map = buildRepoMap(
      _files({
        'lib/a.dart': """
class Real {}
const script = '''
class Fake {}
''';
""",
      }),
      repo: 'o/r',
    );
    final names = [for (final d in map.files.single.defs) d.name];
    expect(names, contains('Real'));
    expect(names, isNot(contains('Fake')));
  });
}
