import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory temp;
  late LocalVaultStorage vault, copy;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('anthorum_fact_export_');
    vault = LocalVaultStorage(Directory('${temp.path}/vault'));
    copy = LocalVaultStorage(Directory('${temp.path}/copy'));
    await vault.createDirectory(factRecordsFolder);
    await copy.createDirectory(factRecordsFolder);
  });
  tearDown(() => temp.delete(recursive: true));

  Future<AgentFact> fact(
    VaultStorage storage,
    String id,
    String cite, {
    String tags = '()',
    String? decision,
  }) async {
    await storage.writeText(
      '$factRecordsFolder/$id.typ',
      '#import "/_system/tylog.typ" as tylog\n\n'
          '#show: tylog.note.with(id: "$id", title: "$id", kind: "fact", '
          'tags: $tags, properties: ("statement": "About $id", '
          '"cites": ("$cite",),))\n',
    );
    final fact = (await readFactRecords(
      storage,
    )).singleWhere((f) => f.id == id);
    if (decision != null) await recordFactDecision(storage, fact, decision);
    return fact;
  }

  Future<List<String>> ids(VaultStorage storage) async => [
    for (final f in await readFactRecords(storage)) f.id,
  ];

  test('export copies accepted decisions about the repository, never private '
      'or undecided ones, and takes back what is no longer accepted', () async {
    final code = await fact(
      vault,
      'fact-a',
      'me/app:lib/a.dart',
      decision: 'accepted',
    );
    await vault.createDirectory('notes');
    await vault.writeText(
      'notes/plan.typ',
      '#show: tylog.note.with(id: "plan", title: "Plan", kind: "note")\n',
    );
    await fact(vault, 'fact-b', 'note:plan', decision: 'accepted');
    // It rests on a note the person deleted.
    await fact(vault, 'fact-gone', 'note:gone', decision: 'accepted');
    await fact(vault, 'fact-c', 'you/other:x.dart', decision: 'accepted');
    await fact(
      vault,
      'fact-d',
      'me/app:lib/d.dart',
      tags: '("private",)',
      decision: 'accepted',
    );
    await fact(vault, 'fact-e', 'me/app:lib/e.dart');
    await fact(copy, 'fact-p', 'me/app:lib/p.dart');
    final done = await exportFacts(
      vault,
      copy,
      repo: 'me/app',
      today: '2026-12-22',
    );
    expect(done.copied, ['fact-a', 'fact-b']);
    expect(done.private, ['fact-d']);
    expect(await ids(copy), ['fact-a', 'fact-b', 'fact-p']);
    final rows = await copy.readText(factDecisionsPath);
    expect(rows, isNot(contains('fact-d')));
    expect(rows, isNot(contains('fact-c')));
    final copied = await readFactDecisions(copy);
    for (final f in await readFactRecords(copy)) {
      expect(factStatus(f, copied), f.id == 'fact-p' ? 'proposed' : 'accepted');
    }

    await recordFactDecision(vault, code, 'retracted');
    await exportFacts(vault, copy, repo: 'me/app', today: '2026-12-22');
    expect(await ids(copy), ['fact-b', 'fact-p']);
  });

  test('import brings waiting proposals once, up to the limit', () async {
    await fact(vault, 'fact-a', 'note:plan', decision: 'retracted');
    for (final id in ['fact-a', 'fact-n', 'fact-m']) {
      await fact(copy, id, 'note:plan');
    }
    await fact(copy, 'fact-done', 'note:plan', decision: 'accepted');
    for (var i = 0; i < maxWaitingProposals - 1; i++) {
      await fact(vault, 'fact-w$i', 'note:plan');
    }
    final done = await importFactProposals(copy, vault);
    expect(done.added, ['fact-m']);
    expect(done.noRoom, 1);
    expect(
      factStatus(
        (await readFactRecords(vault)).singleWhere((f) => f.id == 'fact-m'),
        await readFactDecisions(vault),
      ),
      'proposed',
    );
    expect((await importFactProposals(copy, vault)).added, isEmpty);
  });

  test('a cited note the copy cannot see is unchecked, not missing', () async {
    final note = await fact(copy, 'fact-b', 'note:plan');
    expect(verifyFact(note, maps: {}, passages: null).label, 'unchecked');
    expect(verifyFact(note, maps: {}, passages: {}).label, 'missing');
  });
}
