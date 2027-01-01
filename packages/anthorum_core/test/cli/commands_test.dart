// Commands that no other test starts, run as a person does.
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/sync_paths.dart';
import 'package:test/test.dart';

import 'cli_runner.dart';

void main() {
  late CliRunner cli;
  late Directory temp;
  late String vault;

  setUpAll(() async {
    cli = await CliRunner.build();
    temp = await Directory.systemTemp.createTemp('anthorum_commands_');
    vault = '${temp.path}/vault';
    final init = await cli(['init', vault]);
    expect(init.exitCode, 0, reason: '${init.stderr}');
  });
  tearDownAll(() async {
    await cli.dispose();
    await temp.delete(recursive: true);
  });

  Future<String> ok(List<String> args) async {
    final run = await cli(args);
    expect(run.exitCode, 0, reason: '$args\n${run.stdout}\n${run.stderr}');
    return run.stdout as String;
  }

  Future<File> note(String path, String id, String body) async {
    final file = File('$vault/$path');
    await file.parent.create(recursive: true);
    return file.writeAsString(
      '#import "/_system/tylog.typ" as tylog\n'
      '#show: tylog.note.with(id: "$id", title: "$id")\n\n$body\n',
    );
  }

  test('a new vault holds the package files the app writes', () async {
    final files = [
      await for (final f in Directory(
        '$vault/_system/packages/tylog',
      ).list(recursive: true))
        if (f is File) f.path,
    ];
    expect(files, contains(endsWith('lib.typ')));
    expect(files.where((f) => f.contains('/tests/')), isEmpty);
    expect(files.where((f) => f.contains('/examples/')), isEmpty);
  });

  test('disk-space, dead-code and recap', () async {
    expect(await ok(['disk-space', vault]), contains('_system'));
    final code = Directory('${temp.path}/code/lib')
      ..createSync(recursive: true);
    File('${code.path}/a.dart').writeAsStringSync('void unused() {}\n');
    expect(await ok(['dead-code', '${temp.path}/code']), isNotEmpty);
    await ok(['index', vault]);
    expect(await ok(['recap', vault, '--year', '2026']), isNotEmpty);
  });

  test('import-contacts shows first and writes with --write', () async {
    final cards = File('${temp.path}/c.vcf')
      ..writeAsStringSync(
        'BEGIN:VCARD\nVERSION:3.0\nFN:Mira Example\n'
        'EMAIL:mira@example.org\nEND:VCARD\n',
      );
    Future<bool> made() async => [
      await for (final f in Directory('$vault/notes').list(recursive: true))
        if (f is File && (await f.readAsString()).contains('Mira Example')) f,
    ].isNotEmpty;
    final args = ['import-contacts', '--vault', vault, '--file', cards.path];
    await ok(args);
    expect(await made(), false);
    await ok([...args, '--write']);
    expect(await made(), true);
  });

  test('export-domain and slm-readiness', () async {
    final out = '${temp.path}/domain';
    await ok(['export-domain', '--vault', vault, '--id', 'core', '--out', out]);
    expect(Directory(out).listSync(), isNotEmpty);
    expect(await ok(['slm-readiness', '--vault', vault]), isNotEmpty);
  });

  test('clean-legacy and rename-helper', () async {
    await ok(['clean-legacy']);
    final other = '${temp.path}/renamed';
    await ok(['init', other]);
    await ok([
      'rename-helper',
      other,
      '--to',
      'anthorum',
      '--backup',
      '${temp.path}/backup',
    ]);
    expect(File('$other/_system/anthorum.typ').existsSync(), true);
  });

  test('project-move lists first, then moves and puts back', () async {
    final own = '${temp.path}/Garden';
    await note('notes/garden.typ', 'garden', 'Beds and paths.');
    final list = await ok(['project-move', vault, 'garden', own]);
    expect(list, contains('goes  notes/garden.typ'));
    expect(list, contains('Nothing was changed'));
    expect(Directory(own).existsSync(), isFalse);
    final page = File('$vault/notes/garden.typ');
    final before = page.readAsStringSync();
    if (!Platform.isWindows) {
      // A `pgrep` that finds the app.
      final bin = await Directory('${temp.path}/bin').create();
      final pgrep = File('${bin.path}/pgrep');
      await pgrep.writeAsString('#!/bin/sh\necho 999999999\n');
      await Process.run('chmod', ['755', pgrep.path]);
      final run = await cli.call(
        ['project-move', vault, 'garden', own, '--write'],
        environment: {
          'ANTHORUM_HEAL_SKIP_APP_CHECK': '',
          'PATH': '${bin.path}:${Platform.environment['PATH']}',
        },
      );
      expect(run.exitCode, 1);
      expect(run.stderr, contains('quit Anthorum first'));
      expect(Directory(own).existsSync(), isFalse);
    }
    await ok(['project-move', vault, 'garden', own, '--write']);
    expect(page.readAsStringSync(), isNot(contains('Beds and paths')));
    expect(File('$own/notes/garden.typ').readAsStringSync(), before);
    await ok(['project-move', vault, 'garden', own, '--back', '--write']);
    // One empty line more, so that a device with the short page takes it.
    expect(page.readAsStringSync(), '$before\n');
    final twice = await cli(['project-move', vault, 'garden', vault]);
    expect(twice.exitCode, isNot(0));
  });

  test('project-move leaves no folder when it can not read', () async {
    final own = '${temp.path}/Unread';
    await note('notes/garden.typ', 'garden', 'Beds.');
    final mounts = File('$vault/_system/settings/mounts.json');
    await mounts.parent.create(recursive: true);
    await mounts.writeAsString('{');
    addTearDown(mounts.delete);
    final run = await cli(['project-move', vault, 'garden', own, '--write']);
    expect(run.exitCode, isNot(0));
    expect(Directory(own).existsSync(), isFalse, reason: '${run.stderr}');
  });

  test('review and group files say what is wrong', () async {
    final bad = File('${temp.path}/bad.zip')..writeAsStringSync('no zip');
    for (final args in [
      ['review-open', bad.path, vault],
      ['group-sync-open', bad.path, vault],
      ['group-sync-build', vault, 'me', '${temp.path}/o.anthorumsync'],
      ['review-build', vault, '${temp.path}/o.anthorumreview', 'Mira', 'mira'],
      ['preview', '${temp.path}/none.typ', '--no-open'],
    ]) {
      final run = await cli(args);
      expect(run.exitCode, 1, reason: '$args ${run.stdout}');
      expect(run.stderr, isNotEmpty, reason: '$args');
    }
  });

  test('learn-report refuses a folder that is no vault', () async {
    final run = await cli(['learn-report', temp.path]);
    expect(run.exitCode, 1);
    expect(run.stderr, contains('vault marker'));
  });

  test('facts add says when a citation names no paragraph', () async {
    await note('notes/long.typ', 'long', 'First words.\n\nSecond words.');
    final vague = await cli([
      'facts',
      vault,
      'add',
      'A',
      '--cite',
      'note:long',
    ]);
    expect(vague.exitCode, 0, reason: '${vague.stderr}');
    expect(vague.stderr, contains('note:long has several paragraphs'));
    final exact = await cli([
      'facts',
      vault,
      'add',
      'B',
      '--cite',
      'note:long "Second words"',
    ]);
    expect(exact.exitCode, 0, reason: '${exact.stderr}');
    expect(exact.stderr, isEmpty);
  });

  test('a written password is reported in every project', () async {
    final page = await note('projects/thesis/a.typ', 'a', 'password: made-up');
    final said = await ok(['vault-health', vault]);
    expect(said, contains('plaintext-secret: projects/thesis/a.typ'));
    expect(said, isNot(contains('made-up')));
    await page.delete();
  });

  test('two computers of one name have two ids; each keeps its own', () async {
    final donors = Directory('$vault/_system/index');
    Future<String> id(String computer) async {
      if (donors.existsSync()) donors.deleteSync(recursive: true);
      // An id that came with a copy of the vault.
      File('$vault/.anthorum/cli-device-id')
        ..createSync(recursive: true)
        ..writeAsStringSync('cli-0123456789ab');
      final run = await cli(
        ['index', vault],
        environment: {'ANTHORUM_APP_DIR': '${temp.path}/$computer'},
      );
      expect(run.exitCode, 0, reason: '${run.stderr}');
      return donors.listSync().single.path;
    }

    final first = await id('one');
    expect(first, isNot(contains('0123456789ab')));
    expect(await id('two'), isNot(first));
    expect(await id('one'), first);
  });

  test('the copy that export prints from does not sync', () {
    expect(isSyncableVaultPath('notes/.a.typ.export.typ'), false);
    expect(isSyncableVaultPath('notes/a.export.typ'), true);
  });

  test('--out replaces a file, follows a link and writes to a pipe', () async {
    final repo = await Directory('${temp.path}/repo').create();
    await File('${repo.path}/a.dart').writeAsString('void a() {}\n');
    final out = File('${temp.path}/map.json')..writeAsStringSync('old');
    await ok(['repo-map', repo.path, '--out', out.path]);
    final map = await out.readAsString();
    expect(jsonDecode(map), isMap);
    final link = Link('${temp.path}/link.json')..createSync(out.path);
    out.writeAsStringSync('old');
    await ok(['repo-map', repo.path, '--out', link.path]);
    expect(link.existsSync(), isTrue);
    expect(await out.readAsString(), map);
    final said = await ok(['repo-map', repo.path, '--out', '/dev/stdout']);
    expect(said, contains(map.trim()));
    // `>> file`: what the file held stays.
    final log = File('${temp.path}/log')..writeAsStringSync('before\n');
    final call = [
      Platform.resolvedExecutable,
      cli.program,
      'repo-map',
      repo.path,
      '--out',
      '/dev/stdout',
    ].map((part) => "'$part'").join(' ');
    final run = await Process.run('sh', ['-c', "$call >> '${log.path}'"]);
    expect(run.exitCode, 0, reason: '${run.stderr}');
    expect(log.readAsStringSync(), startsWith('before\n'));
    expect(log.readAsStringSync(), contains(map.trim()));
  }, testOn: '!windows');
}
