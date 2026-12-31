import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

String _record(String id, String statement) =>
    '#import "/_system/tylog.typ" as tylog\n\n'
    '#show: tylog.note.with(\n  id: "$id",\n  title: "$statement",\n  kind: "fact",\n'
    '  properties: (statement: "$statement", reason: "Because.", agent: "user"),\n)\n';

void main() {
  late Directory root;
  late LocalVaultStorage storage;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('anthorum_fact_store_');
    storage = LocalVaultStorage(root);
    await Directory('${root.path}/notes/records/fact').create(recursive: true);
  });

  tearDown(() => root.delete(recursive: true));

  test('no records and no decisions read as empty', () async {
    await Directory('${root.path}/notes').delete(recursive: true);
    expect(await readFactRecords(storage), isEmpty);
    expect(await readFactDecisions(storage), isEmpty);
  });

  test(
    'a decision row accepts the exact content; an edit asks again',
    () async {
      final file = File('${root.path}/notes/records/fact/fact-a.typ');
      await file.writeAsString(_record('fact-a', 'Search lives in Library'));
      await File(
        '${root.path}/notes/records/fact/fact-b.typ',
      ).writeAsString(_record('fact-b', 'Short commands write words'));
      var facts = await readFactRecords(storage);
      expect(facts.map((f) => f.id), ['fact-a', 'fact-b']);
      var waiting = await waitingFacts(storage);
      expect(waiting.map((w) => (w.fact.id, w.status)), [
        ('fact-a', 'proposed'),
        ('fact-b', 'proposed'),
      ]);

      await recordFactDecision(
        storage,
        facts.first,
        'accepted',
        now: DateTime.utc(2026, 12, 14, 12),
      );
      await recordFactDecision(storage, facts.last, 'retracted');
      final row =
          jsonDecode(
                (await File(
                  '${root.path}/$factDecisionsPath',
                ).readAsLines()).first,
              )
              as Map;
      expect(row, {
        'at': '2026-12-14T12:00:00.000Z',
        'fact': 'fact-a',
        'decision': 'accepted',
        'hash': facts.first.contentHash,
        'by': 'human',
      });
      expect(await waitingFacts(storage), isEmpty);

      await file.writeAsString(
        _record('fact-a', 'Search lives in the Library tab'),
      );
      facts = await readFactRecords(storage);
      waiting = await waitingFacts(storage);
      expect(waiting.map((w) => (w.fact.id, w.status)), [('fact-a', 'edited')]);
    },
  );

  test('refuses a decision that is not a human decision kind', () async {
    await File(
      '${root.path}/notes/records/fact/fact-a.typ',
    ).writeAsString(_record('fact-a', 'X'));
    final fact = (await readFactRecords(storage)).single;
    expect(
      () => recordFactDecision(storage, fact, 'proposed'),
      throwsArgumentError,
    );
  });

  test('a later answer wins, also when an older row stands below it', () async {
    // Rows joined from another vault are appended after the newer ones.
    String row(String at, String decision) =>
        '${jsonEncode({'at': at, 'fact': 'f1', 'decision': decision, 'hash': 'h', 'by': 'human'})}\n';
    await storage.writeText(
      factDecisionsPath,
      row('2026-12-30T10:00:00.000Z', 'retracted') +
          row('2026-12-29T10:00:00.000Z', 'accepted'),
    );
    final rows = await readFactDecisions(storage);
    expect([for (final r in rows) r.decision], ['accepted', 'retracted']);
  });
}
