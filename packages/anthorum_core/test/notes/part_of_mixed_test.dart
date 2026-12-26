import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

/// Extracts `git archive v0.30.0+189 packages/tylog_core` into a temp dir, runs `dart pub get --offline`,
/// copies the fixture in as `test/old_core_probe_test.dart`, runs `dart test` there with `PROBE_NOTES` set,
/// and returns the `PROBE ` lines of its stdout. Throws when the tag does not exist.
Future<List<String>> runOldCore(Map<String, String> notes) async {
  final dir = await Directory.systemTemp.createTemp('old_core_');
  try {
    Future<ProcessResult> run(
      String executable,
      List<String> arguments, {
      String? workingDirectory,
      Map<String, String>? environment,
    }) => Process.run(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
    );

    void check(ProcessResult result, String command) {
      if (result.exitCode != 0) {
        throw StateError('$command failed: ${result.stdout}\n${result.stderr}');
      }
    }

    final root = await run('git', ['rev-parse', '--show-toplevel']);
    check(root, 'git rev-parse');
    final repo = (root.stdout as String).trim();
    final archive = '${dir.path}/core.tar';
    final archived = await run('git', [
      'archive',
      '--output=$archive',
      'v0.30.0+189',
      'packages/tylog_core',
    ], workingDirectory: repo);
    check(archived, 'git archive');
    final extracted = await run('tar', ['-xf', archive, '-C', dir.path]);
    check(extracted, 'tar');

    final core = '${dir.path}/packages/tylog_core';
    var pub = await run('dart', ['pub', 'get', '--offline'], workingDirectory: core);
    if (pub.exitCode != 0) {
      pub = await run('dart', ['pub', 'get'], workingDirectory: core);
    }
    check(pub, 'dart pub get');
    await File('$repo/packages/anthorum_core/test/fixtures/old_core_part_of_probe.dart.txt')
        .copy('$core/test/old_core_probe_test.dart');
    final notesPath = '${dir.path}/notes.json';
    await File(notesPath).writeAsString(jsonEncode(notes));
    final probe = await run(
      'dart',
      ['test', 'test/old_core_probe_test.dart'],
      workingDirectory: core,
      environment: {'PROBE_NOTES': notesPath},
    );
    check(probe, 'dart test');
    return const LineSplitter()
        .convert(probe.stdout as String)
        .where((line) => line.startsWith('PROBE '))
        .toList();
  } finally {
    await dir.delete(recursive: true);
  }
}

void main() {
  test(
    'the 0.30.0 core keeps a parent written by the new code',
    () async {
      final tag = await Process.run('git', [
        'rev-parse',
        '--verify',
        'v0.30.0+189',
      ]);
      if (tag.exitCode != 0) {
        markTestSkipped('tag v0.30.0+189 is not fetched');
        return;
      }

      partOfWritesLinks = false;
      addTearDown(() => partOfWritesLinks = true);

      final parentDraft = NoteMetadataDraft(
        id: 'par-1',
        title: 'Parent One',
        kind: 'note',
      );
      final parent = replaceNoteHeader('', parentDraft);
      ({String id, String title})? resolve(String target) =>
          target == 'par-1' || target == 'Parent One'
          ? (id: 'par-1', title: 'Parent One')
          : null;

      String child(String id, Object partOf, {bool writeLinks = false}) {
        final draft = NoteMetadataDraft(
          id: id,
          title: id,
          kind: 'note',
        );
        final empty = replaceNoteHeader('', draft);
        partOfWritesLinks = writeLinks;
        return replaceNotePartOf(
          empty,
          draft,
          partOf is List<String>
              ? partOfValue(partOf, resolve)
              : partOf as List<String>,
        );
      }

      final kidOff = child('kid-off', ['par-1']);
      final kidOn = child('kid-on', ['par-1'], writeLinks: true);
      final kidTitle = replaceNoteHeader(
        '',
        NoteMetadataDraft(
          id: 'kid-title',
          title: 'kid-title',
          kind: 'note',
          properties: {'part_of': ['Parent One']},
        ),
      );
      final kidWiki = replaceNoteHeader(
        '',
        NoteMetadataDraft(
          id: 'kid-wiki',
          title: 'kid-wiki',
          kind: 'note',
          properties: {'part_of': ['[[Parent One]]']},
        ),
      );

      expect(
        await runOldCore({
          'par-1': parent,
          'kid-off': kidOff,
          'kid-on': kidOn,
          'kid-title': kidTitle,
          'kid-wiki': kidWiki,
        }),
        [for (var i = 1; i <= 7; i++) 'PROBE $i ok'],
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
