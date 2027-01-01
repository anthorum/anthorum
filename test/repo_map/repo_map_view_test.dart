import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/github_client.dart';
import 'package:anthorum_repo_map/src/repo_map_service.dart';
import 'package:anthorum_repo_map/src/repo_map_view.dart';
import 'package:anthorum_core/anthorum_core.dart';

const _repo = GitHubRepoRef('me', 'demo');

RepoMap _map({int extraAreas = 0}) => buildRepoMap(
  {
    'README.md': utf8.encode('# Demo\n'),
    'lib/app.dart': utf8.encode("import '../core/model.dart';\nclass App {}\n"),
    'core/model.dart': utf8.encode('class Model {}\n'),
    'tool/run.py': utf8.encode('def main():\n    pass\n'),
    for (var i = 0; i < extraAreas; i++) 'area$i/f.py': utf8.encode('x = 1\n'),
  },
  repo: _repo.slug,
  commit: 'abcdef0123456789',
);

class _GitHub extends GitHubClient {
  _GitHub(this.sha, this.zip);
  String sha;
  final Uint8List zip;
  int downloads = 0;
  @override
  Future<String> commitSha(String repo, String ref) async => sha;
  @override
  Future<Uint8List> downloadZipball(String repo, String ref) async {
    downloads++;
    return zip;
  }
}

class _EmptyGitHub extends _GitHub {
  _EmptyGitHub() : super('', Uint8List(0));
  @override
  Future<String> commitSha(String repo, String ref) async =>
      throw GitHubHttpError(409, 'Git Repository is empty.');
}

Uint8List _zip(Map<String, String> files) {
  final archive = Archive();
  for (final e in files.entries) {
    archive.add(
      ArchiveFile.bytes('me-demo-abc/${e.key}', utf8.encode(e.value)),
    );
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
}

Future<List<String>> _pump(
  WidgetTester tester, {
  RepoMap? map,
  Future<RepoMap> Function(void Function(String))? onUpdate,
  Map<String, List<String>> cards = const {},
}) async {
  final opened = <String>[];
  await tester.binding.setSurfaceSize(const Size(500, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: RepoMapView(
          repo: _repo,
          map: map,
          onUpdate: onUpdate ?? (_) async => _map(),
          onOpenUrl: opened.add,
          cards: cards,
        ),
      ),
    ),
  );
  return opened;
}

void main() {
  testWidgets('says how old the map is', (tester) async {
    final now = DateTime.now();
    final made = now.subtract(const Duration(days: 9));
    await _pump(
      tester,
      map: _map()..at = made.toIso8601String().substring(0, 10),
    );
    expect(find.textContaining('Updated 9 days ago · Commit'), findsOneWidget);
  });

  testWidgets('the code view opens unused code at its line on GitHub', (
    tester,
  ) async {
    final files = {
      'lib/main.dart': utf8.encode('void main() {}\n\nvoid left() {}\n'),
      'core/a.dart': utf8.encode('// Nothing.\n'),
    };
    final map = buildRepoMap(files, repo: _repo.slug, commit: 'abcdef0');
    map.dead = findDeadCode(files, map).certain;
    final opened = await _pump(tester, map: map);
    await tester.tap(find.byTooltip('Code and unused code'));
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('size-flagged-lib/main.dart/left'));
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    expect(opened, [
      'https://github.com/me/demo/blob/abcdef0/lib/main.dart#L3',
    ]);
  });

  testWidgets('an older map asks for an update; one area still shows code', (
    tester,
  ) async {
    final map = buildRepoMap({
      'a.dart': utf8.encode('void a() {}\n'),
    }, repo: _repo.slug);
    await _pump(tester, map: map);
    expect(find.byTooltip('Layers'), findsNothing);
    await tester.tap(find.byTooltip('Code and unused code'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Update the map to find'), findsOneWidget);
    expect(find.byKey(const Key('repo-map-code')), findsOneWidget);
    await tester.tap(find.byTooltip('Code and unused code'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('repo-map-code')), findsNothing);
  });

  testWidgets('a file row names the cards that touch it', (tester) async {
    final map = _map();
    final area = map.areas.first;
    final file = map.files.firstWhere((f) => f.area == area.id).path;
    await _pump(
      tester,
      map: map,
      cards: {
        file: ['Fix the header', 'Shorter start'],
      },
    );
    await tester.tap(find.byTooltip('Layers'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('repo-layer-area:${area.id}')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Cards: Fix the header; Shorter start'),
      findsOneWidget,
    );
  });

  testWidgets('shows the summary, draws areas, opens files at the commit', (
    tester,
  ) async {
    final opened = await _pump(tester, map: _map());
    expect(find.byKey(const Key('repo-map-summary')), findsOneWidget);
    expect(find.textContaining('Commit abcdef0 · 4 files'), findsOneWidget);
    expect(find.byKey(const Key('repo-area-graph')), findsOneWidget);
    expect(find.text('Update to latest commit'), findsOneWidget);
    // In the layers diagram, tapping an area opens its file list.
    await tester.tap(find.byTooltip('Layers'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('repo-area-layers')), findsOneWidget);
    final first = _map().areas.first;
    await tester.tap(find.byKey(ValueKey('repo-layer-area:${first.id}')));
    await tester.pumpAndSettle();
    final file = _map().files.firstWhere((f) => f.area == first.id).path;
    expect(find.text(file), findsOneWidget);
    await tester.tap(find.text(file));
    expect(
      opened.last,
      'https://github.com/me/demo/blob/abcdef0123456789/$file',
    );
    await tester.tap(find.byKey(const Key('repo-map-github')));
    expect(opened.last, 'https://github.com/me/demo/tree/abcdef0123456789');
  });

  testWidgets('many areas are still drawn, small ones grouped', (tester) async {
    await _pump(tester, map: _map(extraAreas: 40));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('repo-area-graph')), findsOneWidget);
    expect(find.textContaining('too many to draw'), findsNothing);
    await tester.tap(find.byTooltip('Layers'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('repo-area-layers')), findsOneWidget);
  });

  testWidgets('an unmapped repo maps on request and shows errors', (
    tester,
  ) async {
    var fail = true;
    await _pump(
      tester,
      onUpdate: (step) async {
        step('Downloading');
        if (fail) throw const SocketException('offline');
        return _map();
      },
    );
    expect(find.textContaining('Not mapped yet'), findsOneWidget);
    await tester.tap(find.text('Map this repository'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not map me/demo'), findsOneWidget);
    fail = false;
    await tester.tap(find.text('Map this repository'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Commit abcdef0'), findsOneWidget);
  });

  test('updateRepoMap explains an empty repository', () async {
    final dir = await Directory.systemTemp.createTemp('repo_map_empty_');
    addTearDown(() => dir.delete(recursive: true));
    final client = _EmptyGitHub();
    await expectLater(
      updateRepoMap(LocalVaultStorage(dir), client, _repo),
      throwsA(
        isA<EmptyRepoError>().having(
          (e) => '$e',
          'message',
          contains('the repository is empty'),
        ),
      ),
    );
    expect(client.downloads, 0);
  });

  test('updateRepoMap saves the map and skips an unchanged commit', () async {
    final dir = await Directory.systemTemp.createTemp('repo_map_service_');
    addTearDown(() => dir.delete(recursive: true));
    final storage = LocalVaultStorage(dir);
    final client = _GitHub(
      'c1',
      _zip({'a.py': 'import b\n', 'b.py': 'def f():\n    pass\n'}),
    );
    expect(await readSavedRepoMap(storage, _repo), isNull);
    final (map, written) = await updateRepoMap(storage, client, _repo);
    expect(written, '_system/derived/repo-map@1/me__demo.json');
    expect(map.commit, 'c1');
    expect(map.files.map((f) => f.path), ['a.py', 'b.py']);
    expect((await readSavedRepoMap(storage, _repo))!.encode(), map.encode());
    // The map's graph claims are written beside it (one file per area).
    final claims = repoAreaClaimPath('me/demo', '(root)');
    expect(
      await storage.readText(claims),
      contains('"r":"part_of","o":"me/demo"'),
    );
    // A map that arrived without its claims (they never sync) gets them back.
    await storage.delete(claims);
    final (again, none) = await updateRepoMap(storage, client, _repo);
    expect(await storage.exists(claims), isTrue);
    expect(none, isNull);
    expect(again.commit, 'c1');
    expect(client.downloads, 1);
    client.sha = 'c2';
    final (second, _) = await updateRepoMap(storage, client, _repo);
    expect(second.commit, 'c2');
    expect(client.downloads, 2);
    // A new commit records what changed since the saved one.
    expect(second.change!.from, 'c1');
    expect(second.change!.isEmpty, isTrue);
    // A map built with older extraction rules is rebuilt on the same commit.
    final path = repoMapPath(_repo);
    final old = jsonDecode(await storage.readText(path)) as Map<String, dynamic>
      ..remove('rules');
    await storage.writeText(path, jsonEncode(old));
    final (rebuilt, rewritten) = await updateRepoMap(storage, client, _repo);
    expect(rewritten, path);
    expect(rebuilt.rules, repoMapRules);
    expect(rebuilt.change!.from, 'c1', reason: 'a rebuild keeps the change');
    expect(client.downloads, 3);
  });

  test('loadRepoPathIndex reads every saved map', () async {
    final dir = await Directory.systemTemp.createTemp('repo_paths_');
    addTearDown(() => dir.delete(recursive: true));
    final storage = LocalVaultStorage(dir);
    expect((await loadRepoPathIndex(storage)).isEmpty, isTrue);
    await updateRepoMap(
      storage,
      _GitHub('c1', _zip({'src/a.py': '', 'docs/b.md': ''})),
      _repo,
    );
    await storage.writeText('$repoMapDir/broken.json', '{');
    final index = await loadRepoPathIndex(storage);
    expect(index.repos, ['me/demo']);
    expect(index.mentionsIn('see src/a.py').single.path, 'src/a.py');
  });

  test('notes about a repo come from github and url properties', () {
    NoteRef note(String path, String title, Map<String, Object?> props) =>
        NoteRef(
          id: path,
          path: path,
          title: title,
          outgoingLinks: const [],
          properties: props,
        );
    final notes = [
      note('a.typ', 'Zed clip', {'url': 'https://github.com/me/demo/pull/3'}),
      note('b.typ', 'Demo project', {'github': 'me/demo'}),
      note('c.typ', 'Other', {'url': 'https://github.com/me/other'}),
    ];
    expect(notesAboutRepo(notes, _repo).map((n) => n.title), [
      'Demo project',
      'Zed clip',
    ]);
  });

  testWidgets('Layers opens on its top area, also when it is wider than the '
      'screen', (tester) async {
    // One entry point above six areas in a row.
    final map = buildRepoMap(
      {
        'app/main.dart': utf8.encode(
          [for (var i = 0; i < 6; i++) "import '../part$i/m.dart';"].join('\n'),
        ),
        for (var i = 0; i < 6; i++)
          'part$i/m.dart': utf8.encode('class M {}\n'),
      },
      repo: _repo.slug,
      commit: 'abcdef0123456789',
    );
    await _pump(tester, map: map);
    await tester.tap(find.byTooltip('Layers'));
    await tester.pumpAndSettle();
    final drawing = tester.getRect(find.byKey(const Key('repo-area-layers')));
    final top = tester.getRect(
      find.byKey(const ValueKey('repo-layer-area:app')),
    );
    expect(top.center.dx, closeTo(drawing.center.dx, 1));
    expect(top.top, greaterThanOrEqualTo(drawing.top));
  });
}
