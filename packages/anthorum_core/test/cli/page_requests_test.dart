import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

import '../../bin/mcp.dart' show callMcpTool;
import 'cli_runner.dart';

void main() {
  late CliRunner cli;
  late Directory vault;

  setUpAll(() async => cli = await CliRunner.build());
  tearDownAll(() => cli.dispose());

  Future<void> page(String path, String id, String title) async {
    final file = File('${vault.path}/$path');
    await file.create(recursive: true);
    await file.writeAsString(
      replaceNoteHeader('Body\n', NoteMetadataDraft(id: id, title: title)),
    );
  }

  setUp(() async {
    vault = await Directory.systemTemp.createTemp('page_requests_');
    final made = await cli.call(['init', vault.path]);
    expect(made.exitCode, 0, reason: '${made.stderr}');
    await page('notes/a.typ', 'id-a', 'Alpha');
    await page('notes/b.typ', 'id-b', 'Beta');
    await page('notes/twin.typ', 'id-t', 'Beta');
  });
  tearDown(() => vault.delete(recursive: true));

  List<FileSystemEntity> requests() {
    final folder = Directory('${vault.path}/$pageRequestsDir');
    return folder.existsSync() ? folder.listSync() : const [];
  }

  /// Claims the first request and answers it, as the app does.
  Future<PageRequest> app(PageAnswer answer) async {
    while (true) {
      for (final file in requests().whereType<File>()) {
        if (!file.path.endsWith('.json')) continue;
        final stem = file.path.substring(0, file.path.length - 5);
        final claim = await file.rename('$stem.running');
        final request = PageRequest.parse(await claim.readAsString());
        await writePageAnswer(File('$stem.done'), answer);
        await claim.delete();
        return request;
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  const soon = {'ANTHORUM_PAGE_CLAIM_MS': '200'};

  test('rename-page asks the app and prints the new path', () async {
    final asked = app((ok: true, message: 'Renamed', path: 'notes/New.typ'));
    final result = await cli.call(['rename-page', vault.path, 'alpha', 'New']);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect('${result.stdout}', contains('notes/New.typ'));
    final request = await asked;
    expect(
      (request.id, request.path, request.title),
      ('id-a', 'notes/a.typ', 'New'),
    );
    expect(requests(), isEmpty);
  });

  test('a refusal of the app is exit 1 with its words', () async {
    final asked = app((ok: false, message: 'No such luck', path: null));
    final result = await cli.call(['rename-page', vault.path, 'id-a', 'New']);
    expect(result.exitCode, 1);
    expect('${result.stderr}', contains('No such luck'));
    await asked;
  });

  test('join-pages copies both pages and names the two', () async {
    final asked = app((ok: true, message: 'Joined', path: 'notes/a.typ'));
    final result = await cli.call([
      'join-pages',
      vault.path,
      'notes/a.typ',
      'id-b',
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final request = await asked;
    expect(
      (request.id, request.removeId, request.removePath),
      ('id-a', 'id-b', 'notes/b.typ'),
    );
    final folder = const LineSplitter()
        .convert('${result.stdout}')
        .first
        .replaceFirst('Backup: ', '');
    expect(File('$folder/notes/a.typ').existsSync(), isTrue);
    expect(File('$folder/notes/b.typ').existsSync(), isTrue);
  });

  test('without an app nothing is left, with --later the request is', () async {
    final now = await cli.call([
      'rename-page',
      vault.path,
      'id-a',
      'New',
    ], environment: soon);
    expect(now.exitCode, 1);
    expect('${now.stderr}', contains('not open'));
    expect(requests(), isEmpty);

    final later = await cli.call([
      'rename-page',
      vault.path,
      'id-a',
      'New',
      '--later',
    ], environment: soon);
    expect(later.exitCode, 0, reason: '${later.stderr}');
    expect(requests(), hasLength(1));
  });

  test('a claim without an answer is said to be still worked on', () async {
    final running = cli.call(
      ['rename-page', vault.path, 'id-a', 'New'],
      environment: {'ANTHORUM_PAGE_ANSWER_MS': '200'},
    );
    while (!requests().any((f) => f.path.endsWith('.json'))) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final file = requests().single as File;
    await file.rename(file.path.replaceFirst('.json', '.running'));
    final result = await running;
    expect(result.exitCode, 75);
    expect('${result.stderr}', contains('still working'));
  });

  test('the next command says what an earlier --later could not do', () async {
    final folder = Directory('${vault.path}/$pageRequestsDir');
    Future<File> left(String name, PageAnswer answer, Duration age) async {
      final file = File('${folder.path}/$name.done');
      await writePageAnswer(file, answer);
      await file.setLastModified(DateTime.now().subtract(age));
      return file;
    }

    const hour = Duration(hours: 1);
    final refused = await left('1', (
      ok: false,
      message: 'Could not rename notes/a.typ',
      path: null,
    ), hour);
    final done = await left('2', (ok: true, message: 'x', path: null), hour);
    // Another command waits for this one.
    final fresh = await left('3', (
      ok: false,
      message: 'Not yours',
      path: null,
    ), Duration.zero);
    final result = await cli.call([
      'rename-page',
      vault.path,
      'id-a',
      'New',
    ], environment: soon);
    expect(
      '${result.stderr}',
      allOf(
        contains('An earlier request: Could not rename notes/a.typ'),
        isNot(contains('Not yours')),
      ),
    );
    expect([refused, done, fresh].map((file) => file.existsSync()), [
      false,
      false,
      true,
    ]);
    // Also with the flag first.
    await left('4', (ok: false, message: 'No room', path: null), hour);
    final flag = await cli.call([
      'rename-page',
      '--later',
      vault.path,
      'id-a',
      'New',
    ], environment: soon);
    expect('${flag.stderr}', contains('An earlier request: No room'));
  });

  test('a page that is not one page writes nothing', () async {
    await page('ext/x/notes/e.typ', 'id-e', 'Outside');
    for (final args in [
      ['rename-page', vault.path, 'Nothing', 'New'],
      ['rename-page', vault.path, 'Beta', 'New'],
      ['rename-page', vault.path, 'id-e', 'New'],
      ['join-pages', vault.path, 'id-a', 'notes/a.typ'],
    ]) {
      final result = await cli.call(args, environment: soon);
      expect(result.exitCode, 1, reason: '$args ${result.stdout}');
      expect(requests(), isEmpty);
      if (args[2] == 'Beta') {
        expect('${result.stderr}', contains('notes/twin.typ'));
      }
    }
  });

  group('the tool rename_page', () {
    Future<(String, bool)> rename(Map<String, Object?> args) async {
      final result =
          await callMcpTool(vault, {'name': 'rename_page', 'arguments': args})
              as Map;
      return (
        ((result['content'] as List).single as Map)['text'] as String,
        result['isError'] == true,
      );
    }

    test('asks the app, gives the new path and logs it', () async {
      final asked = app((ok: true, message: 'Renamed', path: 'notes/New.typ'));
      final (text, failed) = await rename({'id': 'id-a', 'title': 'New'});
      expect(failed, false, reason: text);
      expect(jsonDecode(text), {'path': 'notes/New.typ', 'id': 'id-a'});
      final request = await asked;
      expect((request.id, request.title), ('id-a', 'New'));
      expect(
        File('${vault.path}/_system/decisions/mcp.jsonl').readAsStringSync(),
        contains('renamed-page'),
      );
    });

    test('passes on a refusal, and knows no titles', () async {
      final asked = app((ok: false, message: 'No such luck', path: null));
      final (text, failed) = await rename({'id': 'id-a', 'title': 'New'});
      expect(failed, true);
      expect(text, contains('No such luck'));
      await asked;
      final (_, unknown) = await rename({'id': 'Alpha', 'title': 'New'});
      expect(unknown, true);
      expect(requests(), isEmpty);
    });

    test('a rename that takes long is asked for, not failed', () async {
      final running = cli.call(
        ['call', vault.path, 'rename_page', '{"id": "id-a", "title": "New"}'],
        environment: {'ANTHORUM_PAGE_ANSWER_MS': '200'},
      );
      while (!requests().any((f) => f.path.endsWith('.json'))) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final file = requests().single as File;
      await file.rename(file.path.replaceFirst('.json', '.running'));
      final result = await running;
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect('${result.stdout}', contains('not finished yet'));
      expect(
        File('${vault.path}/_system/decisions/mcp.jsonl').readAsStringSync(),
        contains('asked-to-rename-page'),
      );
    });

    test('asks for nothing where agents only propose', () async {
      await writeAgentWrites(
        LocalVaultStorage(vault),
        const AgentWrites(propose: true),
      );
      final (text, failed) = await rename({'id': 'id-a', 'title': 'New'});
      expect(failed, true);
      expect(text, contains('Ask the user'));
      expect(requests(), isEmpty);
    });
  });
}
