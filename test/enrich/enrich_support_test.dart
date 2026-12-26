import 'dart:convert';
import 'dart:io';

import 'package:anthorum/enrich_support.dart';
import 'package:anthorum/incoming_writes.dart';
import 'package:anthorum/review_queue.dart';
import 'package:anthorum/workspace_controller.dart'
    show syncStageWaitsForServer;
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

/// Counts the files that were read.
class _Counting extends LocalVaultStorage {
  _Counting(super.root);
  final read = <String>[];

  @override
  Future<String> readText(String path) {
    read.add(path);
    return super.readText(path);
  }
}

void main() {
  test('a day page is named by its day, any other page by its file', () {
    expect(enrichDayLabel('daily/2026/10/2026-10-22.typ'), 'Thu 22 Oct');
    expect(enrichDayLabel('daily/2026-02-31.typ'), '2026-02-31');
    expect(enrichDayLabel('notes/Plans.typ'), 'Plans');
  });

  test(
    'mentions and answers are read again only when a file changed',
    () async {
      final dir = await Directory.systemTemp.createTemp('proposal-inputs');
      addTearDown(() => deleteTempDir(dir));
      final storage = _Counting(dir);
      String row(String name) => jsonEncode(
        EnrichFeedback(
          surface: name,
          entity: name,
          note: 'n',
          at: '2026-10-22T10:00:00Z',
          accepted: true,
        ),
      );
      await storage.createDirectory(enrichFeedbackDir);
      await storage.writeText('$enrichFeedbackDir/a.jsonl', row('Ana'));
      expect((await readProposalInputs(storage)).ledger, hasLength(1));
      storage.read.clear();
      expect((await readProposalInputs(storage)).ledger, hasLength(1));
      expect(storage.read, isEmpty);
      await storage.writeText('$enrichFeedbackDir/b.jsonl', row('Ben'));
      expect((await readProposalInputs(storage)).ledger, hasLength(2));
    },
  );

  test('one unreadable page does not hide the other suggestions', () async {
    final dir = await Directory.systemTemp.createTemp('agent-rows');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    await storage.createDirectory('notes');
    for (final name in ['a', 'b']) {
      await storage.writeText('notes/$name.typ', 'Tea\n');
      await saveAgentProposal(
        storage,
        tool: 'edit_note',
        client: 'Test',
        title: name,
        edits: [AgentEdit.between('notes/$name.typ', 'Tea\n', 'Tea\nMilk\n')],
      );
    }
    await File('${dir.path}/notes/a.typ').writeAsBytes([0xff, 0xfe, 0xff]);
    final rows = await waitingAgentEdits(storage);
    expect(
      {for (final row in rows) row.proposal.title: row.open},
      {'a': false, 'b': true},
    );
  });

  test('an accepted task goes above the generated block, once', () {
    const task = AudioProposal('audio:v:1', 'n', 'Call', 'task', '2026-10-23');
    const source =
        'From: #anthorum.ref-note("ana")\n'
        '// tylog:auto-entities\nrest\n';
    final next = withProposedTask(source, task, isPerson: (id) => id == 'ana');
    expect(next.indexOf('Call'), lessThan(next.indexOf('// tylog:auto')));
    expect(next, contains('"ana"'));
    expect(withProposedTask(next, task, isPerson: (_) => true), next);
  });

  test('an accepted name does not replace one that is there', () {
    String page(String more) =>
        '#show: anthorum.note.with(id: "a", title: "Ana", kind: "person"$more)\n';
    const name = AudioProposal('p', 'notes/a.typ', 'Anya', 'alias', null);
    expect(scanNote('notes/a.typ', withProposedNames(page(''), name)).aliases, [
      'Anya',
    ]);
    final named = page(', aliases: ("Annie",)');
    expect(withProposedNames(named, name), named);
    const tags = AudioProposal('p', 'notes/a.typ', 'tea, , milk', 'tags', null);
    expect(
      scanNote('notes/a.typ', withProposedNames(page(''), tags)).tags,
      containsAll(['tea', 'milk']),
    );
  });

  test('only the first stages wait for the server', () {
    expect(syncStageWaitsForServer('probe-root'), isTrue);
    expect(syncStageWaitsForServer('push-local'), isFalse);
    expect(syncStageWaitsForServer(null), isFalse);
  });

  test('the sign test gives the chance of an uneven split', () {
    expect(signTest(0, 0), 1);
    expect(signTest(5, 5), 1);
    expect(signTest(0, 5), closeTo(2 / 32, 1e-12));
    expect(signTest(8, 2), signTest(2, 8));
  });
}
