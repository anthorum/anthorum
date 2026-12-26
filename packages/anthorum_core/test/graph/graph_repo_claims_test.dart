import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/sync_paths.dart';
import 'package:test/test.dart';

RepoMap makeMap({String toolSha = '3333333333333333', bool withTool = true}) =>
    RepoMap(
      repo: 'acme/tool',
      commit: 'abc1234def',
      inputSha: 'x',
      areas: [
        RepoArea(id: 'lib', files: 2, lines: 30, langs: {'dart': 2}),
        if (withTool)
          RepoArea(id: 'tool', files: 1, lines: 4, langs: {'dart': 1}),
        RepoArea(id: '(root)', files: 1, lines: 1, langs: {'markdown': 1}),
      ],
      areaEdges: const [],
      external: const {'http': 1},
      files: [
        RepoFile(
          path: 'lib/a.dart',
          lang: 'dart',
          lines: 20,
          area: 'lib',
          sha: '1111111111111111',
          defs: const [
            RepoDef('class', 'A', 3),
            RepoDef('function', 'helper', 10),
            RepoDef('function', 'helper', 20),
          ],
          imports: const ['lib/b.dart'],
          external: const ['http'],
        ),
        RepoFile(
          path: 'lib/b.dart',
          lang: 'dart',
          lines: 10,
          area: 'lib',
          sha: '2222222222222222',
          defs: const [RepoDef('function', 'b', 1)],
        ),
        if (withTool)
          RepoFile(
            path: 'tool/run.dart',
            lang: 'dart',
            lines: 4,
            area: 'tool',
            sha: toolSha,
            imports: const ['lib/a.dart', 'vendor/'],
          ),
        RepoFile(
          path: 'README.md',
          lang: 'markdown',
          lines: 1,
          area: '(root)',
          sha: '4444444444444444',
          defs: const [RepoDef('heading', 'Intro', 1)],
        ),
      ],
    );

void main() {
  late Directory temp;
  late LocalVaultStorage storage;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('graph_repo_claims_');
    storage = LocalVaultStorage(temp);
  });
  tearDown(() => temp.delete(recursive: true));

  test('derives declarations, imports, external and part_of claims', () {
    final claims = repoMapClaims(makeMap(), at: '2026-12-21');
    expect(
      claims
          .where((c) => c.r == 'declares' && c.o.endsWith('#helper'))
          .map((c) => c.src.line),
      [10],
    );
    expect(
      claims.where((c) => c.r == 'declares').map((c) => c.o),
      isNot(contains(endsWith('#Intro'))),
    );
    expect(
      claims.any(
        (c) =>
            c.s == 'acme/tool:lib/a.dart' &&
            c.r == 'imports' &&
            c.o == 'acme/tool:lib/b.dart',
      ),
      isTrue,
    );
    final ext = claims.singleWhere((c) => c.o == '?http');
    expect([ext.sure, ext.why], ['inferred', 'outside the repository']);
    expect(claims.where((c) => c.r == 'part_of').length, 4);
    expect(claims.any((c) => c.o.contains('vendor/')), isFalse);
  });

  test('groups claims by area and writes updates and deletions', () async {
    final map = makeMap();
    final files = repoMapClaimFiles(map, at: '2026-12-21');
    expect(files.keys.toSet(), {
      for (final a in ['lib', 'tool', '(root)'])
        repoAreaClaimPath('acme/tool', a),
    });
    final areaOf = {for (final f in map.files) 'acme/tool:${f.path}': f.area};
    for (final e in files.entries) {
      for (final line in const LineSplitter().convert(e.value)) {
        final id = (jsonDecode(line) as Map)['src']['id'] as String;
        // A file's area, or the area a `mapped_at` line names.
        final area = areaOf[id] ?? id.substring('acme/tool:'.length);
        expect(e.key, repoAreaClaimPath('acme/tool', area));
      }
    }
    expect(
      (await writeRepoMapClaims(storage, map, at: '2026-12-21')).written,
      3,
    );
    expect(
      (await writeRepoMapClaims(storage, map, at: '2026-12-21')).unchanged,
      3,
    );
    expect(
      (await writeRepoMapClaims(
        storage,
        makeMap(toolSha: '9999999999999999'),
        at: '2026-12-22',
      )).written,
      1,
    );
    // Unchanged sources keep the date their claims were first recorded.
    expect(
      await storage.readText(repoAreaClaimPath('acme/tool', 'lib')),
      isNot(contains('2026-12-22')),
    );
    expect(
      await storage.readText(repoAreaClaimPath('acme/tool', 'tool')),
      contains('"at":"2026-12-22"'),
    );
    await writeRepoClaimFiles(storage, 'acme/other', {
      repoAreaClaimPath('acme/other', 'lib'): 'x\n',
    });
    final removed = await writeRepoMapClaims(
      storage,
      makeMap(withTool: false),
      at: '2026-12-21',
    );
    expect(removed.deleted, 1);
    expect(
      await storage.exists(repoAreaClaimPath('acme/tool', 'tool')),
      isFalse,
    );
    expect(
      await storage.exists(repoAreaClaimPath('acme/other', 'lib')),
      isTrue,
    );
  });

  test('validates area placement and sync paths', () async {
    final map = makeMap();
    final path = repoMapPath(const GitHubRepoRef('acme', 'tool'));
    await storage.writeText(path, map.encode());
    await writeRepoMapClaims(storage, map, at: '2026-12-21');
    expect((await checkClaims(storage)).where((p) => !p.warning), isEmpty);
    // A claim of lib/a.dart in the tool area file is in the wrong file.
    final stray = repoMapClaims(
      map,
      at: '2026-12-21',
    ).firstWhere((c) => c.src.id == 'acme/tool:lib/a.dart');
    final toolFile = repoAreaClaimPath('acme/tool', 'tool');
    await storage.writeText(
      toolFile,
      '${await storage.readText(toolFile)}${stray.toLine()}\n',
    );
    expect(
      (await checkClaims(storage)).map((p) => p.code),
      contains('wrong-file'),
    );
    // Without a saved map any file of the repository is accepted.
    await storage.delete(path);
    expect(
      (await checkClaims(storage)).map((p) => p.code),
      isNot(contains('wrong-file')),
    );
    expect(
      isSyncableVaultPath('_system/derived/graph@1/acme~tool%3Alib.jsonl'),
      isFalse,
    );
    expect(isSyncableVaultPath('_system/derived/graph@1'), isFalse);
    expect(isSyncableVaultPath('_system/graph/model/x.jsonl'), isTrue);
    expect(
      isSyncableVaultPath('_system/derived/repo-map@1/acme__tool.json'),
      isTrue,
    );
  });

  test('area files name their map; file paths come from current claims '
      '(GF.3c)', () async {
    final map = makeMap();
    final files = repoMapClaimFiles(map, at: '2026-12-21');
    for (final text in files.values) {
      expect(
        text,
        contains(
          '"r":"mapped_at","o":"commit:abc1234def","src":{"id":"acme/tool:',
        ),
      );
    }
    expect(repoPathsFromClaims(map, files)!.toSet(), {
      for (final f in map.files) f.path,
    });
    // Another commit, other rules or a missing area file: read the map.
    final moved = RepoMap.decode(
      map.encode().replaceFirst('abc1234def', 'fff0000aaa'),
    );
    expect(repoPathsFromClaims(moved, files), isNull);
    final newer = RepoMap.decode(
      map.encode().replaceFirst(
        '"rules":${map.rules}',
        '"rules":${map.rules + 1}',
      ),
    );
    expect(repoPathsFromClaims(newer, files), isNull);
    expect(
      repoPathsFromClaims(map, {
        ...files,
        repoAreaClaimPath('acme/tool', 'tool'): null,
      }),
      isNull,
    );
    // graph check warns when the files are from another map.
    await storage.writeText(
      repoMapPath(const GitHubRepoRef('acme', 'tool')),
      moved.encode(),
    );
    await writeRepoClaimFiles(storage, 'acme/tool', files);
    final problems = await checkClaims(storage);
    expect(problems.where((p) => !p.warning), isEmpty);
    expect(problems.where((p) => p.code == 'stale-map').length, 3);
  });

  group('members and uses that are not plain calls (FAST.50, FAST.51)', () {
    final map = buildRepoMap({
      for (final e in {
        'lib/app.dart': '''
import 'store.dart' as s;
import 'more.dart';

part 'app_flow.dart';

void run(List<int> list) {
  list.forEach(show);
  s.open(1);
  print(limit);
  Store.open();
  Store().flush();
  list.add(1);
}
''',
        'lib/app_flow.dart': '''
part of 'app.dart';

void flow() {
  s.open(2);
  final limit = 1;
  print(limit);
}
''',
        'lib/store.dart': 'void open(int x) {}\n',
        'lib/more.dart': '''
const limit = 3;
void show(int x) {}

class Store {
  static void open() {}
  void flush() => _write();
  void _write() {}
  void add(int x) {}
}

extension Extra on Store {
  void later() => flush();
}
''',
      }.entries)
        e.key: utf8.encode(e.value),
    }, repo: 'me/x');
    List<String> lines(List<Claim> claims) => [
      for (final c in claims)
        if (const {'calls', 'reads'}.contains(c.r))
          '${c.r} ${c.s} > ${c.o}:${c.src.line} ${c.sure}'.replaceAll(
            'me/x:lib/',
            '',
          ),
    ];

    test('each use once, at its line; a local name is no use', () {
      expect(
        lines(repoMapUseClaims(map, at: '2026-01-01')),
        unorderedEquals([
          'reads app.dart#run > more.dart#show:7 inferred',
          'reads app.dart#run > more.dart#limit:9 inferred',
          'calls app.dart#run > more.dart#Store.open:10 inferred',
          'calls app.dart#run > more.dart#Store.flush:11 inferred',
          'calls more.dart#Store > more.dart#Store._write:6 extracted',
        ]),
      );
    });

    test('a prefixed call is a call, also in a part file', () {
      expect(
        lines(repoMapClaims(map, at: '2026-01-01')),
        containsAll([
          'calls app.dart#run > store.dart#open:8 inferred',
          'calls app_flow.dart#flow > store.dart#open:4 inferred',
        ]),
      );
    });

    test('the map keeps them through JSON', () {
      expect(RepoMap.decode(map.encode()).encode(), map.encode());
      expect(
        map.files
            .firstWhere((f) => f.path == 'lib/more.dart')
            .members
            .map((m) => '${m.kind} ${m.name} ${m.line}'),
        [
          'method Store.open 5',
          'method Store.flush 6',
          'method Store._write 7',
          'method Store.add 8',
          'method Extra.later 12',
        ],
      );
    });
  });
}
