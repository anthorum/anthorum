import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/cli.dart';

String _line(Map<String, Object?> entry) => jsonEncode(entry);

void main() {
  group('readSessionTranscript', () {
    test('finds the start, the model, PR links and no log', () {
      final session = readSessionTranscript(
        [
          _line({
            'type': 'user',
            'timestamp': '2026-12-13T09:00:00.000Z',
            'message': {'role': 'user', 'content': 'Fix it'},
          }),
          'not json',
          _line({
            'type': 'assistant',
            'timestamp': '2026-12-13T09:05:00.000Z',
            'message': {
              'role': 'assistant',
              'model': 'claude-opus-5-5',
              'content': [
                {
                  'type': 'text',
                  'text':
                      'Opened https://github.com/o/r/pull/12 and again https://github.com/o/r/pull/12',
                },
              ],
            },
          }),
          _line({
            'type': 'user',
            'message': {
              'role': 'user',
              'content': [
                {
                  'type': 'tool_result',
                  'content': 'see https://github.com/o/r/pull/99',
                },
              ],
            },
          }),
        ].join('\n'),
      );
      expect(session.start, DateTime.utc(2026, 12, 13, 9));
      expect(session.model, 'claude-opus-5-5');
      expect(session.prs, ['https://github.com/o/r/pull/12']);
      expect(session.logged, false);
    });

    test('a save_conversation call counts once it succeeded (25.6)', () {
      bool logged(Map<String, Object?>? result) => readSessionTranscript(
        [
          _line({
            'message': {
              'role': 'assistant',
              'content': [
                {
                  'type': 'tool_use',
                  'id': 'call-1',
                  'name': 'mcp__tylog__save_conversation',
                  'input': <String, Object>{},
                },
              ],
            },
          }),
          if (result != null)
            _line({
              'message': {
                'role': 'user',
                'content': [
                  {
                    'type': 'tool_result',
                    'tool_use_id': 'call-1',
                    'content': 'x',
                    ...result,
                  },
                ],
              },
            }),
        ].join('\n'),
      ).logged;
      expect(logged({}), true);
      expect(logged({'is_error': true}), false);
      expect(logged(null), false, reason: 'cut off before its result');
    });

    test('collects the notes its save_conversation calls wrote', () {
      final session = readSessionTranscript(
        [
          _line({
            'message': {
              'role': 'assistant',
              'content': [
                {
                  'type': 'tool_use',
                  'id': 'call-1',
                  'name': 'mcp__tylog__save_conversation',
                },
                {'type': 'tool_use', 'id': 'call-2', 'name': 'search'},
              ],
            },
          }),
          _line({
            'message': {
              'role': 'user',
              'content': [
                {
                  'type': 'tool_result',
                  'tool_use_id': 'call-1',
                  'content': [
                    {
                      'type': 'text',
                      'text': '{"path":"notes/Work.typ","id":"x"}',
                    },
                  ],
                },
                {
                  'type': 'tool_result',
                  'tool_use_id': 'call-2',
                  'content': '{"path":"notes/Other.typ"}',
                },
              ],
            },
          }),
        ].join('\n'),
      );
      expect(session.loggedNotes, ['notes/Work.typ']);
    });
  });

  test('isWorkLogNotePath accepts only notes/<name>.typ', () {
    expect(isWorkLogNotePath('notes/Work 2.typ'), true);
    expect(isWorkLogNotePath('notes/../daily/x.typ'), false);
    expect(isWorkLogNotePath('notes/a/b.typ'), false);
    expect(isWorkLogNotePath('daily/x.typ'), false);
  });

  group('buildSessionLog', () {
    test('is null without commits or PRs', () {
      expect(buildSessionLog(repo: 'r', commits: [], prs: []), isNull);
    });

    test('lists commits, decisions and PRs, short', () {
      final entry = buildSessionLog(
        repo: 'TypstSeq',
        commits: [
          (
            hash: 'abc1234',
            subject: 'Add the thing',
            body: 'Why.\n\nDecision: 0007 keep it',
          ),
          (hash: 'def5678', subject: 'Test the thing', body: ''),
        ],
        prs: ['https://github.com/o/r/pull/3'],
      )!;
      expect(entry.title, 'TypstSeq: Add the thing, +1');
      expect(entry.summary, contains('- Add the thing (`abc1234`)'));
      expect(entry.summary, contains('- Decision: 0007 keep it'));
      expect(entry.summary, contains('- PR: https://github.com/o/r/pull/3'));
      expect(entry.summary.split('\n').length, lessThanOrEqualTo(7));
    });

    test('caps the commit list', () {
      final entry = buildSessionLog(
        repo: 'r',
        commits: [
          for (var i = 0; i < 12; i++) (hash: 'h$i', subject: 'c$i', body: ''),
        ],
        prs: [],
      )!;
      expect(entry.summary, contains('- and 4 more'));
      expect(entry.summary, isNot(contains('c8')));
    });

    test('leaves out lines about private life', () {
      final entry = buildSessionLog(
        repo: 'r',
        commits: [
          (hash: 'a1', subject: "Test sync on my wife's vault", body: ''),
          (
            hash: 'b2',
            subject: 'Fix sync',
            body: 'Decision: 0001 family laptop',
          ),
        ],
        prs: [],
      )!;
      expect(entry.summary.toLowerCase(), isNot(contains('wife')));
      expect(entry.summary.toLowerCase(), isNot(contains('family')));
      expect(entry.title, 'r: Fix sync');
    });
  });

  group('tylog session-log', () {
    late Directory vault;
    late Directory repo;
    late File transcript;

    Future<ProcessResult> git(List<String> args) =>
        Process.run('git', ['-C', repo.path, ...args]);

    Future<ProcessResult> run([List<String> extra = const []]) =>
        Process.run(Platform.resolvedExecutable, [
          cliFile,
          'session-log',
          vault.path,
          '--repo',
          repo.path,
          '--transcript',
          transcript.path,
          ...extra,
        ]);

    setUp(() async {
      vault = await Directory.systemTemp.createTemp('anthorum_session_vault_');
      final init = await Process.run(Platform.resolvedExecutable, [
        cliFile,
        'init',
        vault.path,
      ]);
      expect(init.exitCode, 0, reason: '${init.stderr}');
      await Directory('${vault.path}/projects').create(recursive: true);
      await File('${vault.path}/projects/TyLog.typ').writeAsString(
        '#import "/_system/tylog.typ" as tylog\n'
        '#show: tylog.note.with(id: "proj-tylog", title: "TyLog", kind: "project")\n',
      );
      final base = await Directory.systemTemp.createTemp(
        'anthorum_session_repo_',
      );
      repo = await Directory('${base.path}/MyRepo').create();
      await git(['init', '-q']);
      await git(['config', 'user.email', 'a@example.com']);
      await git(['config', 'user.name', 'A']);
      await File('${repo.path}/old.txt').writeAsString('old');
      await git(['add', '.']);
      await Process.run(
        'git',
        ['-C', repo.path, 'commit', '-qm', 'Old work'],
        environment: {
          'GIT_COMMITTER_DATE': '2020-01-01T00:00:00Z',
          'GIT_AUTHOR_DATE': '2020-01-01T00:00:00Z',
        },
      );
      await File('${repo.path}/new.txt').writeAsString('new');
      await git(['add', '.']);
      await git([
        'commit',
        '-qm',
        'Add logging',
        '-m',
        'Decision: 0003 log at session end',
      ]);
      transcript = File('${base.path}/t.jsonl');
      await transcript.writeAsString(
        '${_line({
          'timestamp': '2025-06-01T00:00:00Z',
          'message': {'role': 'user', 'content': 'go'},
        })}\n',
      );
    });

    tearDown(() async {
      await vault.delete(recursive: true);
      await repo.parent.delete(recursive: true);
    });

    test('logs the session commits to the project, creating the day', () async {
      final result = await run(['--project-title', 'tylog']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final saved =
          jsonDecode(
                (result.stdout as String).replaceFirst('session-log: ', ''),
              )
              as Map;
      expect(saved['daily_created'], true);
      final source = await File(
        '${vault.path}/${saved['path']}',
      ).readAsString();
      final note = scanNote(saved['path'] as String, source);
      expect(note.title, 'MyRepo: Add logging');
      expect(note.project, 'proj-tylog');
      expect(note.tags, containsAll(['chat', 'work-log']));
      expect(source, contains('Decision: 0003 log at session end'));
      expect(source, isNot(contains('Old work')));
      expect(note.properties['transcript'], transcript.absolute.path);
      expect(
        await File('${vault.path}/${saved['daily']}').readAsString(),
        contains('[MyRepo: Add logging]'),
      );
    });

    test('leaves out the work of others that a pull brought in', () async {
      final other = '${repo.parent.path}/Other';
      await Process.run('git', ['clone', '-q', repo.path, other]);
      await File('$other/theirs.txt').writeAsString('theirs');
      for (final args in [
        ['add', '.'],
        [
          ...['-c', 'user.name=B', '-c', 'user.email=b@example.com'],
          ...['commit', '-qm', 'Work of another session'],
        ],
      ]) {
        await Process.run('git', ['-C', other, ...args]);
      }
      expect((await git(['pull', '-q', '--ff-only', other])).exitCode, 0);
      final result = await run(['--project-title', 'tylog']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final notes = Directory('${vault.path}/notes')
          .listSync()
          .whereType<File>()
          .map((f) => f.readAsStringSync())
          .where((text) => text.contains('Logged at session end'));
      expect(notes.single, contains('Add logging'));
      expect(notes.single, isNot(contains('Work of another session')));
    });

    for (final how in ['pull', 'rebase'])
      test('keeps the own commits that a $how moved', () async {
        final other = '${repo.parent.path}/Other';
        await Process.run('git', ['clone', '-q', repo.path, other]);
        Future<void> commit(String folder, String name) async {
          await File('$folder/$name.txt').writeAsString(name);
          for (final args in [
            ['add', '.'],
            [
              ...['-c', 'user.name=B', '-c', 'user.email=b@example.com'],
              ...['commit', '-qm', name],
            ],
          ]) {
            await Process.run('git', ['-C', folder, ...args]);
          }
        }

        await commit(other, 'Work of another session');
        await commit(repo.path, 'Own work');
        await git(['fetch', '-q', other]);
        final pull = await git([
          ...['-c', 'user.name=B', '-c', 'user.email=b@example.com'],
          if (how == 'pull') ...['pull', '-q', '--rebase', other],
          if (how == 'rebase') ...['rebase', '-q', 'FETCH_HEAD'],
        ]);
        expect(pull.exitCode, 0, reason: '${pull.stderr}');
        final result = await run(['--project-title', 'tylog']);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        final note = Directory('${vault.path}/notes')
            .listSync()
            .whereType<File>()
            .map((f) => f.readAsStringSync())
            .singleWhere((text) => text.contains('Logged at session end'));
        expect(note, contains('Own work'));
        expect(note, isNot(contains('Work of another session')));
      });

    test('does nothing when the agent logged itself', () async {
      await transcript.writeAsString(
        [
          _line({
            'timestamp': '2025-06-01T00:00:00Z',
            'message': {
              'role': 'assistant',
              'content': [
                {
                  'type': 'tool_use',
                  'id': 'call-1',
                  'name': 'mcp__tylog__save_conversation',
                },
              ],
            },
          }),
          _line({
            'message': {
              'role': 'user',
              'content': [
                {
                  'type': 'tool_result',
                  'tool_use_id': 'call-1',
                  'content': 'saved',
                },
              ],
            },
          }),
        ].join('\n'),
      );
      final result = await run();
      expect(result.exitCode, 0);
      expect(result.stdout, contains('already logged'));
      expect(await Directory('${vault.path}/notes').list().isEmpty, true);
    });

    test('adds transcript and PR links to the note the agent saved', () async {
      await Directory('${vault.path}/notes').create(recursive: true);
      final notePath = 'notes/Agent work.typ';
      await File('${vault.path}/$notePath').writeAsString(
        '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(\n  id: "agent-work",\n  title: "Agent work",\n'
        '  properties: (agent: "Claude Code", prs: ("https://github.com/o/r/pull/1",)),\n)\n\nDone.\n',
      );
      await transcript.writeAsString(
        [
          _line({
            'timestamp': '2025-06-01T00:00:00Z',
            'message': {
              'role': 'assistant',
              'content': [
                {
                  'type': 'text',
                  'text': 'Opened https://github.com/o/r/pull/2',
                },
                {
                  'type': 'tool_use',
                  'id': 'c1',
                  'name': 'mcp__tylog__save_conversation',
                },
              ],
            },
          }),
          _line({
            'message': {
              'role': 'user',
              'content': [
                {
                  'type': 'tool_result',
                  'tool_use_id': 'c1',
                  'content': jsonEncode({'path': notePath}),
                },
              ],
            },
          }),
        ].join('\n'),
      );
      final result = await run();
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('added to 1 note'));
      final source = await File('${vault.path}/$notePath').readAsString();
      final note = scanNote(notePath, source);
      expect(note.properties['transcript'], transcript.absolute.path);
      expect(note.properties['prs'], [
        'https://github.com/o/r/pull/1',
        'https://github.com/o/r/pull/2',
      ]);
      expect(source, contains('Done.'));
      final again = await run();
      expect(again.stdout, isNot(contains('added to')));
    });

    test('does nothing without commits', () async {
      await transcript.writeAsString(
        _line({
          'timestamp': '2099-01-01T00:00:00Z',
          'message': {'role': 'user'},
        }),
      );
      final result = await run();
      expect(result.exitCode, 0);
      expect(result.stdout, contains('nothing logged'));
    });
  });
}
