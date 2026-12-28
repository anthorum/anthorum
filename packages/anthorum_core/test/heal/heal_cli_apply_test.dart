import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_run.dart';

import '../support/cli.dart';

void main() {
  test('heal claim, apply, undo, and refuse while Anthorum runs', () async {
    final typst = await Process.run('typst', ['--version']);
    if (typst.exitCode != 0) {
      markTestSkipped('Typst is not installed');
      return;
    }

    final repository = Directory.current.parent.parent.absolute;
    final root = await Directory.systemTemp.createTemp('anthorum_heal_cli_');
    final home = await Directory.systemTemp.createTemp('anthorum_heal_home_');
    final fakeBin = await Directory.systemTemp.createTemp('anthorum_heal_bin_');
    addTearDown(() async {
      await root.delete(recursive: true);
      await home.delete(recursive: true);
      await fakeBin.delete(recursive: true);
    });
    final note = File('${root.path}/notes/a.typ');
    const original = 'See #tylog.ref-note("")[kept] now';
    final environment = {
      ...Platform.environment,
      'HOME': home.path,
      'ANTHORUM_APP_DIR': '${home.path}/app',
      'ANTHORUM_REPOSITORY_ROOT': repository.path,
      'ANTHORUM_HEAL_SKIP_APP_CHECK': '1',
    };

    final init = await _cli(['init', root.path], environment);
    expect(init.exitCode, 0, reason: init.stderr.toString());
    await note.parent.create(recursive: true);
    await note.writeAsString(original);
    await File('${root.path}/notes/b.typ').writeAsString('Plain note');
    final index = await _cli(['index', root.path, '--force'], environment);
    expect(index.exitCode, 0, reason: index.stderr.toString());

    final unclaimed = await _cli(['heal', root.path, '--apply'], environment);
    expect(unclaimed.exitCode, 2);
    expect(unclaimed.stdout, startsWith('refused: no healer host claimed'));
    expect(await note.readAsString(), original);

    final claim = await _cli(['heal', root.path, '--claim'], environment);
    expect(claim.exitCode, 0, reason: claim.stderr.toString());
    expect(claim.stdout.toString().trim(), 'claimed');
    final healer =
        jsonDecode(
              await File(
                '${root.path}/_system/heal/healer.json',
              ).readAsString(),
            )
            as Map;
    expect(healer['host'], healHost());

    final applied = await _cli(['heal', root.path, '--apply'], environment);
    expect(applied.exitCode, 0, reason: applied.stderr.toString());
    expect(
      applied.stdout.toString().trim(),
      // Neither page has a header, which only a person can mend (SIM.2).
      'pages 2; page cards 2\napplied empty-target 1; cards 0; broken 1 -> 0',
    );
    expect(await note.readAsString(), 'See kept now');
    final backups = Directory('${home.path}/app/backups');
    final backupFiles = backups
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('/notes/a.typ'))
        .toList();
    expect(backupFiles, hasLength(1));
    expect(await backupFiles.single.readAsString(), original);
    final ledgerFile = File('${root.path}/_system/heal/${healHost()}.jsonl');
    final ledger = (await ledgerFile.readAsLines())
        .map((line) => jsonDecode(line) as Map)
        .toList();
    expect(ledger.map((row) => (row['detector'], row['status'])), [
      ('empty-target', 'applied'),
      ('missing-note-header', 'proposed'),
      ('missing-note-header', 'proposed'),
    ]);
    final id = ledger.first['id'] as String;
    expect('${applied.stdout}${applied.stderr}', isNot(contains('kept')));
    expect(
      '${applied.stdout}${applied.stderr}',
      isNot(contains('notes/a.typ')),
    );

    final undone = await _cli(['heal', root.path, '--undo', id], environment);
    expect(undone.exitCode, 0, reason: undone.stderr.toString());
    expect(undone.stdout.toString().trim(), 'reverted');
    expect(await note.readAsString(), original);
    final afterUndo = (await ledgerFile.readAsLines())
        .map((line) => jsonDecode(line) as Map)
        .toList();
    expect(afterUndo.last['status'], 'reverted');
    final unknown = await _cli([
      'heal',
      root.path,
      '--undo',
      'unknown-id',
    ], environment);
    expect(unknown.exitCode, 4);
    expect(unknown.stdout, contains('unknown id'));

    final appliedAgain = await _cli([
      'heal',
      root.path,
      '--apply',
    ], environment);
    expect(appliedAgain.exitCode, 0, reason: appliedAgain.stderr.toString());
    // The pages are looked at once a day, not in every run.
    expect(appliedAgain.stdout.toString().trim(), 'applied none');
    expect(await note.readAsString(), original);

    final fakePgrep = File('${fakeBin.path}/pgrep');
    await fakePgrep.writeAsString('#!/bin/sh\necho 999999999\n');
    await Process.run('chmod', ['+x', fakePgrep.path]);
    final runningEnvironment = {
      ...environment,
      'PATH': '${fakeBin.path}:${Platform.environment['PATH'] ?? ''}',
    }..remove('ANTHORUM_HEAL_SKIP_APP_CHECK');
    final running = await _cli([
      'heal',
      root.path,
      '--apply',
    ], runningEnvironment);
    expect(running.exitCode, 2);
    expect(running.stdout, startsWith('refused: Anthorum is running'));

    final invalid = await _cli([
      'heal',
      root.path,
      '--claim',
      '--apply',
    ], environment);
    expect(invalid.exitCode, 64);
    // Six `dart run` starts plus typst compiles: over 30 s on the Linux CI runner.
  }, timeout: const Timeout(Duration(minutes: 3)));
}

Future<ProcessResult> _cli(
  List<String> arguments,
  Map<String, String> environment,
) => Process.run(
  Platform.resolvedExecutable,
  [cliFile, ...arguments],
  workingDirectory: Directory.current.path,
  environment: environment,
);
