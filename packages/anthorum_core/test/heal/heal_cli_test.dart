import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/src/attention.dart';
import 'package:anthorum_core/src/scanner.dart';
import 'package:anthorum_core/src/storage.dart';
import 'package:anthorum_core/src/vault.dart';

void main() {
  late Directory vault;
  late Directory home;

  setUp(() async {
    vault = await Directory.systemTemp.createTemp('anthorum_heal_');
    home = await Directory.systemTemp.createTemp('anthorum_heal_home_');
    final settings = File('${vault.path}/.anthorum/settings.json');
    await settings.parent.create(recursive: true);
    await settings.writeAsString('{"version":5}');
  });

  tearDown(() async {
    await vault.delete(recursive: true);
    await home.delete(recursive: true);
  });

  Future<void> note(String path, String id, String body) async {
    final file = File('${vault.path}/$path');
    await file.parent.create(recursive: true);
    await file.writeAsString(
      '#import "/_system/tylog.typ" as tylog\n'
      '#show: tylog.note.with(id: "$id", title: "$id")\n\n'
      '$body\n',
    );
  }

  Future<void> writeIndex() async {
    final storage = LocalVaultStorage(vault);
    final index = await scanVaultStorage(storage);
    await storage.writeBytes(
      AnthorumVaultPaths.index,
      encodeVaultIndexBytes(index),
    );
  }

  Future<ProcessResult> runHeal(List<String> args) => Process.run(
    Platform.resolvedExecutable,
    ['run', 'bin/anthorum.dart', 'heal', vault.path, ...args],
    environment: {'HOME': home.path},
  );

  Future<Map<String, List<int>>> snapshot() async {
    final result = <String, List<int>>{};
    await for (final entity in vault.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is File) {
        result[entity.path.substring(vault.path.length + 1)] = await entity
            .readAsBytes();
      }
    }
    return result;
  }

  test(
    'a folder that is missing or no vault is said so and left alone',
    () async {
      final other = Directory('${home.path}/other');
      await other.create();
      await File('${other.path}/file.txt').writeAsString('mine');
      for (final path in ['${home.path}/typo', other.path]) {
        for (final args in [
          ['--apply'],
          ['--claim'],
          ['--undo', 'x'],
        ]) {
          final result = await Process.run(
            Platform.resolvedExecutable,
            ['run', 'bin/anthorum.dart', 'heal', path, ...args],
            environment: {
              'HOME': home.path,
              'ANTHORUM_HEAL_SKIP_APP_CHECK': '1',
            },
          );
          expect(result.exitCode, 1, reason: '$path $args ${result.stdout}');
          expect(result.stderr, contains('not an Anthorum vault'));
        }
      }
      expect(await Directory('${home.path}/typo').exists(), false);
      expect(
        [await for (final entry in other.list()) entry.uri.pathSegments.last],
        ['file.txt'],
      );
    },
  );

  test(
    'dry run reports counts and leaves every vault byte unchanged',
    () async {
      await note('notes/a.typ', 'a', 'See #tylog.ref-note("")[kept] now');
      await note('notes/b.typ', 'b', 'See #tylog.ref-note("Ghost#Missing")[x]');
      await note(
        'projects/thesis/t.typ',
        't',
        'See #tylog.ref-note("")[thesis]',
      );
      await writeIndex();
      final before = await snapshot();

      final result = await runHeal([]);

      expect(result.exitCode, 0, reason: 'heal should complete');
      expect((result.stdout as String).trim().split('\n'), [
        'heal dry-run',
        'empty-target 1',
        'tier1 1',
        'tier2 0',
        'broken 2',
      ]);
      expect('${result.stdout}\n${result.stderr}', isNot(contains('kept')));
      expect(
        '${result.stdout}\n${result.stderr}',
        isNot(contains('notes/a.typ')),
      );
      expect('${result.stdout}\n${result.stderr}', isNot(contains('Ghost')));
      expect(await snapshot(), before);
    },
  );

  test('a link the owner redirected is repaired, as in the app', () async {
    await note('notes/a.typ', 'a', 'See #tylog.ref-note("old-page")[x] now');
    await note('notes/new.typ', 'new-page', 'Here');
    await writeIndex();
    final decisions = File('${vault.path}/$decisionsDir/mac.jsonl');
    await decisions.parent.create(recursive: true);
    await decisions.writeAsString(
      encodeDecisions([
        const Decision(
          at: '2026-12-01T10:00:00Z',
          device: 'mac',
          item: 'old-page',
          source: redirectDecisionSource,
          action: 'accepted',
          target: 'new-page',
        ),
      ]),
    );

    final result = await runHeal([]);

    expect((result.stdout as String).split('\n'), contains('redirect 1'));
  });

  test('--json writes private records to a mode-600 file', () async {
    await note('notes/a.typ', 'a', 'See #tylog.ref-note("")[kept] now');
    await note('notes/b.typ', 'b', 'See #tylog.ref-note("Ghost#Missing")[x]');
    await writeIndex();
    final out = File('${home.path}/out.json');

    final result = await runHeal(['--json', out.path]);

    expect(result.exitCode, 0, reason: 'heal should complete');
    final json = jsonDecode(await out.readAsString()) as Map<String, dynamic>;
    expect(json['refused'], isNull);
    expect(json['broken'], 2);
    final records = json['records'] as List<dynamic>;
    expect(records, hasLength(1));
    final record = records.single as Map<String, dynamic>;
    expect(record['detector'], 'empty-target');
    expect(record['tier'], 1);
    final edits = record['edits'] as List<dynamic>;
    final edit = edits.first as Map<String, dynamic>;
    expect(edit['path'], 'notes/a.typ');
    expect(edit['before'], '#tylog.ref-note("")[kept]');
    expect(edit['after'], 'kept');
    expect(FileStat.statSync(out.path).mode & 0x1FF, 0x180);
    expect('${result.stdout}\n${result.stderr}', isNot(contains('kept')));
  });

  test('--only filters detectors and unknown names are usage errors', () async {
    await note('notes/a.typ', 'a', 'See #tylog.ref-note("")[kept] now');
    await writeIndex();

    final filtered = await runHeal(['--only', 'journal-date']);
    expect(filtered.exitCode, 0, reason: 'heal should complete');
    expect((filtered.stdout as String).trim().split('\n'), [
      'heal dry-run',
      'tier1 0',
      'tier2 0',
      'broken 1',
    ]);

    final unknown = await runHeal(['--only', 'nonsense']);
    expect(unknown.exitCode, 64);
  });

  test('degraded index is refused and JSON contains no records', () async {
    for (var i = 0; i < 101; i++) {
      final file = File('${vault.path}/notes/n$i.typ');
      await file.parent.create(recursive: true);
      await file.writeAsString('not a note: synthetic $i\n');
    }
    await writeIndex();

    final refused = await runHeal([]);
    expect(refused.exitCode, 2);
    expect(
      (refused.stdout as String).trim(),
      'refused: 101 metadata-fallback problems',
    );

    final out = File('${home.path}/out.json');
    final withJson = await runHeal(['--json', out.path]);
    expect(withJson.exitCode, 2);
    final json = jsonDecode(await out.readAsString()) as Map<String, dynamic>;
    expect(json['refused'], '101 metadata-fallback problems');
    expect(json['records'], isEmpty);
  });

  test('missing index reports that anthorum index must run first', () async {
    final result = await runHeal([]);
    expect(result.exitCode, 1);
    expect(result.stderr, contains('anthorum index'));
  });
}
