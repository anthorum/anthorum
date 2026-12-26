import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

// SC.5 (ADR 0005): /bug and /featurerequest write markers that make an issue
// line at once, without five earlier uses or a configured marker list.
void main() {
  test('GitHub commands write the issue markers', () {
    final github = builtInShortCommands.where((c) => c.extension == 'github');
    expect(
      {for (final c in github) c.name: c.writes},
      {
        'bug': '@fixit ',
        'featurerequest': '@featurerequest ',
        'feature': '@featurerequest ',
      },
    );
    expect(githubIssueMarkers, {
      'fixit': 'bug',
      'featurerequest': 'enhancement',
    });
  });

  test('the written lines are issues of the named project', () async {
    final dir = await Directory.systemTemp.createTemp('github-commands');
    addTearDown(() => dir.delete(recursive: true));
    final storage = LocalVaultStorage(dir);
    await storage.writeText(
      'notes/tylog.typ',
      '#show: tylog.note.with(id: "tylog", title: "TyLog", kind: "project")',
    );
    await storage.writeText(
      'daily/2026/12/2026-12-11.typ',
      '- 23:40 TyLog \\@fixit crash when saving a table\n'
          '- 23:41 TyLog \\@featurerequest dark mode for boards\n'
          '- 23:42 a feature of TyLog, not an issue\n',
    );
    final index = await scanVaultStorage(storage);
    expect(index.issues.map((i) => '${i.line} ${i.projectId} ${i.marker}'), [
      '1 tylog fixit',
      '2 tylog featurerequest',
    ]);
  });

  test('/done writes @done: the issue is done; board metadata wins', () async {
    final dir = await Directory.systemTemp.createTemp('github-done');
    addTearDown(() => dir.delete(recursive: true));
    final storage = LocalVaultStorage(dir);
    await storage.writeText(
      'notes/tylog.typ',
      '#show: tylog.note.with(id: "tylog", title: "TyLog", kind: "project")',
    );
    await storage.writeText(
      'daily/2026/12/2026-12-11.typ',
      '- TyLog \\@fixit crash \\@done\n'
          '- TyLog \\@fixit slow start #metadata(("tylog-issue-gh": 12)) \\@done\n'
          '- TyLog \\@fixit menu #metadata(("tylog-issue-status": "doing")) \\@done\n'
          '- TyLog \\@fixit user\\@done.com typo\n',
    );
    final issues = (await scanVaultStorage(storage)).issues;
    expect(issues.map((i) => '${i.line} ${i.status} ${i.githubNumber}'), [
      '1 done null',
      '2 done 12',
      '3 doing null',
      '4 todo null',
    ]);
  });
}
