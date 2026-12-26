import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  late Directory temp;
  setUp(
    () async =>
        temp = await Directory.systemTemp.createTemp('anthorum_repo_map_'),
  );
  tearDown(() => temp.delete(recursive: true));

  Future<void> write(String path, String text) async {
    final file = File('${temp.path}/$path');
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  test(
    'repo-map reads a checkout, skips generated folders, writes JSON',
    () async {
      await write('repo/lib/a.dart', "import 'b.dart';\nclass A {}\n");
      await write('repo/lib/b.dart', 'class B {}\n');
      await write('repo/node_modules/x/index.js', '');
      await write('repo/.git/HEAD', 'ref: main\n');
      final out = '${temp.path}/map.json';
      final result = await Process.run(Platform.resolvedExecutable, [
        'run',
        'bin/anthorum.dart',
        'repo-map',
        '${temp.path}/repo',
        '--repo',
        'me/repo',
        '--commit',
        '0123456789',
        '--out',
        out,
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final today = DateTime.now().toIso8601String().substring(0, 10);
      expect(
        result.stdout,
        startsWith(
          'Map of me/repo at 0123456, as of $today\nme/repo @ 0123456 · 2 files',
        ),
      );
      expect(result.stdout, contains('- lib/b.dart (1): B'));
      final map = RepoMap.decode(await File(out).readAsString());
      expect(map.files.map((f) => f.path), ['lib/a.dart', 'lib/b.dart']);
      expect(map.commit, '0123456789');
      expect(map.at, today);
    },
  );

  test(
    'repo-map saved into a vault writes its graph claims beside it',
    () async {
      await write('repo/lib/a.dart', "import 'b.dart';\nclass A {}\n");
      await write('repo/lib/b.dart', 'class B {}\n');
      final out =
          '${temp.path}/vault/${repoMapPath(const GitHubRepoRef('me', 'repo'))}';
      await File(out).parent.create(recursive: true);
      final result = await Process.run(Platform.resolvedExecutable, [
        'run',
        'bin/anthorum.dart',
        'repo-map',
        '${temp.path}/repo',
        '--repo',
        'me/repo',
        '--commit',
        '0123456789',
        '--out',
        out,
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stderr, contains('Graph claims: '));
      final claims = File(
        '${temp.path}/vault/${repoAreaClaimPath('me/repo', 'lib')}',
      );
      expect(
        claims.readAsStringSync(),
        contains('"r":"imports","o":"me/repo:lib/b.dart"'),
      );
    },
  );

  test('MCP repo_map lists maps and answers by repo and area', () async {
    final vault = Directory('${temp.path}/vault');
    await write('vault/.anthorum/settings.json', '{"version":5}');
    await Directory('${vault.path}/notes').create(recursive: true);
    final map = buildRepoMap(
      {
        'src/a.py': utf8.encode('from b import go\nclass A:\n    pass\n'),
        'src/b.py': utf8.encode('def go():\n    pass\n'),
      },
      repo: 'Org/Tool',
      commit: 'feedbeef',
    );
    await write(
      'vault/${repoMapPath(const GitHubRepoRef('Org', 'Tool'))}',
      map.encode(),
    );
    final process = await Process.start(Platform.resolvedExecutable, [
      'run',
      'bin/anthorum.dart',
      'mcp',
      vault.path,
    ]);
    final lines = StreamIterator(
      process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    var id = 0;
    Future<Map> call(String method, [Map<String, Object>? params]) async {
      process.stdin.writeln(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': ++id,
          'method': method,
          'params': ?params,
        }),
      );
      expect(await lines.moveNext(), true);
      return (jsonDecode(lines.current) as Map)['result'] as Map;
    }

    Future<Map> tool(Map<String, Object> args) =>
        call('tools/call', {'name': 'repo_map', 'arguments': args});
    String text(Map result) => result['content'][0]['text'] as String;

    expect(
      (await call('tools/list'))['tools'].map((t) => t['name']),
      contains('repo_map'),
    );
    expect(text(await tool({})), 'Mapped repositories:\n- Org/Tool');
    final overview = text(await tool({'repo': 'https://github.com/Org/Tool'}));
    expect(overview, startsWith('Map of Org/Tool at feedbee, as of '));
    expect(overview.split('\n')[1], startsWith('Org/Tool @ feedbee · 2 files'));
    expect(
      text(await tool({'repo': 'Org/Tool', 'area': 'src'})),
      contains('- src/b.py (python, 2 lines, imported by 1): function go:1'),
    );
    expect((await tool({'repo': 'other/thing'}))['isError'], true);
    expect((await tool({'repo': 'Org/Tool', 'budget': 5}))['isError'], true);
    await process.stdin.close();
    expect(await process.exitCode, 0);
    await lines.cancel();
  });
}
