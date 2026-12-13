import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tylog_core/tylog_core.dart';

void main() {
  late Directory temp;
  late Directory vault;
  Future<void> write(String path, String text) async {
    final file = File('${temp.path}/$path');
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('tylog_agent_memory_');
    vault = Directory('${temp.path}/vault');
    await write('vault/.tylog/settings.json', '{"version":5}');
    await write(
      'vault/notes/sync-notes.typ',
      '#import "/_system/tylog.typ" as tylog\n\n'
          '#show: tylog.note.with(id: "sync-notes", title: "Sync notes", kind: "note")\n\n'
          'Line merge and deletions on two devices.\n',
    );
    final map = buildRepoMap(
      {
        'lib/sync.dart': utf8.encode(
          'class SyncMerge {}\nvoid mergeLines() {}\n',
        ),
      },
      repo: 'me/app',
      commit: 'feedbeef00',
    );
    await write(
      'vault/${repoMapPath(const GitHubRepoRef('me', 'app'))}',
      map.encode(),
    );
  });
  tearDown(() => temp.delete(recursive: true));

  Future<ProcessResult> cli(List<String> args) => Process.run(
    Platform.resolvedExecutable,
    ['run', 'bin/tylog.dart', ...args],
  );

  test(
    'remember proposes, recall returns only accepted facts, checked',
    () async {
      final process = await Process.start(Platform.resolvedExecutable, [
        'run',
        'bin/tylog.dart',
        'mcp',
        vault.path,
      ]);
      final lines = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      );
      var id = 0;
      Future<Map> tool(String name, Map<String, Object> args) async {
        process.stdin.writeln(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': ++id,
            'method': 'tools/call',
            'params': {'name': name, 'arguments': args},
          }),
        );
        expect(await lines.moveNext(), true);
        return (jsonDecode(lines.current) as Map)['result'] as Map;
      }

      String text(Map result) => result['content'][0]['text'] as String;

      // A citation the map does not know is refused, with the reason.
      final wrong = await tool('remember', {
        'statement': 'Merge lives in sync',
        'agent': 'Claude Code',
        'cites': ['me/app:lib/sync.dart#NoSuchThing'],
      });
      expect(wrong['isError'], true);
      expect(text(wrong), contains('not in the repo map'));
      expect(
        (await tool('remember', {
          'statement': 'x',
          'agent': 'a',
          'cites': ['lib/sync.dart'],
        }))['isError'],
        true,
      );

      final saved =
          jsonDecode(
                text(
                  await tool('remember', {
                    'statement': 'Line merge keeps deletions',
                    'reason': 'PR 71 fixed lost deletions',
                    'agent': 'Claude Code',
                    'cites': [
                      'me/app:lib/sync.dart#mergeLines',
                      'note:sync-notes',
                    ],
                    'source': 'https://github.com/me/app/pull/71',
                  }),
                ),
              )
              as Map;
      expect(saved['status'], 'proposed');
      expect(saved['cites'], [
        'me/app@feedbeef00:lib/sync.dart#mergeLines',
        'note:sync-notes',
      ]);
      final factId = saved['id'] as String;
      expect(
        File('${vault.path}/notes/records/fact/$factId.typ').existsSync(),
        true,
      );

      var recalled = text(
        await tool('recall', {'query': 'merge', 'repo': 'me/app'}),
      );
      expect(recalled, contains('No accepted facts match.'));
      expect(recalled, contains('Proposed, not yet accepted: 1'));
      expect(recalled, contains('- Sync notes (sync-notes)'));
      expect(recalled, contains('Repo map:'));
      expect(recalled, contains('me/app @ feedbee'));

      await process.stdin.close();
      expect(await process.exitCode, 0);
      await lines.cancel();

      final listed = await cli(['facts', vault.path]);
      expect(listed.exitCode, 0, reason: '${listed.stderr}');
      expect(listed.stdout, contains('$factId [proposed] Line merge keeps'));
      expect(listed.stdout, contains('cites: note:sync-notes'));

      final accepted = await cli(['facts', vault.path, 'accept', factId]);
      expect(accepted.exitCode, 0, reason: '${accepted.stderr}');
      expect(accepted.stdout, contains('$factId: accepted'));

      var result = await cli(['recall', vault.path, 'merge deletions']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(
        result.stdout,
        contains(
          '- [ok] Line merge keeps deletions — '
          'me/app@feedbeef00:lib/sync.dart#mergeLines, note:sync-notes · $factId',
        ),
      );
      final seen =
          jsonDecode(File('${vault.path}/$factsSeenPath').readAsStringSync())
              as Map;
      expect(seen.keys, [factId]);

      // The code moves on and the declaration is gone: the fact is broken.
      final moved = buildRepoMap(
        {'lib/sync.dart': utf8.encode('class SyncMerge {}\n')},
        repo: 'me/app',
        commit: 'cafe000000',
      );
      await write(
        'vault/${repoMapPath(const GitHubRepoRef('me', 'app'))}',
        moved.encode(),
      );
      result = await cli(['recall', vault.path, '--repo', 'me/app']);
      expect(result.stdout, contains('- [broken] Line merge keeps deletions'));
      expect(result.stdout, contains('do not rely on this'));

      final retracted = await cli(['facts', vault.path, 'retract', factId]);
      expect(retracted.exitCode, 0, reason: '${retracted.stderr}');
      result = await cli(['recall', vault.path]);
      expect(result.stdout, contains('No accepted facts match.'));
      expect((await cli(['facts', vault.path, 'accept', 'nope'])).exitCode, 1);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
