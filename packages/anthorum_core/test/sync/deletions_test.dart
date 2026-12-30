// SL.9: a deletion leaves a receipt without words, and a check finds what
// still holds the deleted text. The vault is made up.
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

import '../../bin/mcp.dart' show callMcpTool;
import '../support/busy_storage.dart';

String page(String id, String body) =>
    '#show: tylog.note.with(id: "$id", title: "$id", kind: "note")\n\n$body';

void main() {
  late Directory vault;
  late LocalVaultStorage storage;
  const words = 'Mira keeps the spare key under the green pot.';
  final source = page('mira-key', '$words\n\nYes.\n');

  Future<void> write(String path, String text) async {
    if (path.contains('/')) {
      await storage.createDirectory(path.substring(0, path.lastIndexOf('/')));
    }
    await storage.writeText(path, text);
  }

  Future<void> delete() async {
    await storage.delete('notes/mira-key.typ');
    await recordDeletion(
      storage,
      path: 'notes/mira-key.typ',
      source: source,
      device: 'phone',
    );
  }

  Future<String> call(String tool, Map<String, Object?> args) async {
    final result =
        await callMcpTool(vault, {'name': tool, 'arguments': args}) as Map;
    return (result['content'] as List).single['text'] as String;
  }

  setUp(() async {
    vault = await Directory.systemTemp.createTemp('deletions');
    addTearDown(() => vault.delete(recursive: true));
    storage = LocalVaultStorage(vault);
    await write('.anthorum/settings.json', '{"version":5}');
    await write('notes/mira-key.typ', source);
    await write('notes/other.typ', page('other', 'Paint.\n'));
  });

  test('the receipt has no word of the note, not even of its path', () async {
    await delete();
    final log = await storage.readText('$correctionsDir/phone.jsonl');
    for (final word in ['Mira ', 'spare', 'green', 'notes/', '.typ']) {
      expect(log, isNot(contains(word)));
    }
    final receipt = (await readDeletionReceipts(storage))['mira-key']!;
    expect(receipt.device, 'phone');
    // "Yes." stands in many notes by itself.
    expect(receipt.passages, {passageSha(words)});
  });

  test('suggestions made from the note go with it', () async {
    await writeEnrichRecord(storage, 'notes/mira-key.typ', {'v': 1});
    await writeEnrichRecord(storage, 'notes/other.typ', {'v': 1});
    await delete();
    expect(await readEnrichRecord(storage, 'notes/mira-key.typ'), null);
    expect(await readEnrichRecord(storage, 'notes/other.typ'), isNotNull);
    expect(await correctionLeftovers(storage), isEmpty);
  });

  test('the check finds an id, a path and a copied paragraph', () async {
    await write(
      '_system/derived/x.json',
      jsonEncode({
        'rows': [
          {'note': 'mira-key'},
        ],
      }),
    );
    await write(
      '_system/jobs/y.json',
      jsonEncode({'at': 'notes/mira-key.typ'}),
    );
    await write('_system/enrich/z.jsonl', '${jsonEncode({'t': words})}\n');
    await write('notes/copy.typ', page('copy', 'Before.\n\n$words\n'));
    await write('_system/revisions/r.json', jsonEncode({'body': source}));
    await write(
      '_system/reading/mac.json',
      jsonEncode({'about': 'mira-keyboard'}),
    );
    expect(await correctionLeftovers(storage), isEmpty);
    await delete();
    final left = await correctionLeftovers(storage);
    expect(left.map((l) => (l.path, l.what, l.kind)), [
      ('_system/derived/x.json', 'id', 'use'),
      ('_system/enrich/z.jsonl', 'text', 'use'),
      ('_system/jobs/y.json', 'id', 'use'),
      ('_system/revisions/r.json', 'text', 'history'),
      ('notes/copy.typ', 'text', 'use'),
    ]);
    final report = await call('corrections', {});
    expect(report, contains('Still in use after a deletion: 4'));
    expect(report, contains('no agent tool reads: 1'));
    // The quick check for the Problems page: only what machines made.
    expect(
      (await correctionLeftovers(storage, inUse: true)).map((l) => l.path),
      [
        '_system/derived/x.json',
        '_system/enrich/z.jsonl',
        '_system/jobs/y.json',
      ],
    );
    // The page is back (undo): nothing is left over.
    await write('notes/mira-key.typ', source);
    expect(await correctionLeftovers(storage), isEmpty);
  });

  test('a day in a file is no reference to a deleted daily page', () async {
    final daily = page('2026-12-24', 'Nothing much happened on this day.\n');
    await write('_system/a.json', '{"day": "2026-12-24"}');
    await write('_system/b.json', '{"note": "2026-12-24"}');
    await recordDeletion(
      storage,
      path: 'daily/2026/12/2026-12-24.typ',
      source: daily,
      device: 'phone',
    );
    expect((await correctionLeftovers(storage)).map((l) => l.path), [
      '_system/b.json',
    ]);
  });

  test('clean removes suggestions a deletion elsewhere left', () async {
    await delete();
    await writeEnrichRecord(storage, 'notes/mira-key.typ', {
      'items': [words],
    });
    expect(await correctionLeftovers(storage), hasLength(1));
    expect(await cleanLeftovers(storage), 1);
    expect(await correctionLeftovers(storage), isEmpty);
  });

  test('a claim a model read from the note goes with its words', () async {
    Claim claim(String by, String o) => Claim(
      s: 'mira-key',
      r: 'mentions',
      o: o,
      src: const ClaimSource(id: 'mira-key', quote: 'spare key  under'),
      by: by,
      sure: 'inferred',
      why: 'read',
      at: '2026-12-25',
    );
    final claims = [claim('model:x', 'pot'), claim('human', 'key')];
    expect(await standingClaims(storage, claims), hasLength(2));
    await write(
      'notes/mira-key.typ',
      source.replaceAll('spare key', 'umbrella'),
    );
    expect((await standingClaims(storage, claims)).map((c) => c.by), ['human']);
  });

  test('an agent hears once what was corrected since it read it', () async {
    final session = SessionReads(storage);
    await callMcpTool(vault, {
      'name': 'get_note',
      'arguments': {'id': 'mira-key'},
    }, session: session);
    expect(await session.corrected(), null);
    // Something added is no correction of what was read.
    await write('notes/mira-key.typ', '$source\nMore about the garden.\n');
    expect(await session.corrected(), null);
    await write('notes/mira-key.typ', source.replaceAll('green', 'red'));
    expect(
      await session.corrected(),
      'Corrected since you read it: note:mira-key (changed). Read it again '
      'before you use what it said.',
    );
    expect(await session.corrected(), null);
    await delete();
    expect(await session.corrected(), contains('note:mira-key (gone)'));
  });

  group('a decision held back', () {
    late AgentFact fact;
    setUp(() async {
      await write('notes/records/fact/f.typ', '''
#show: tylog.note.with(id: "f", title: "Key", kind: "fact", properties: (
  "statement": "Key is outside", "cites": ("note:mira-key",),
  "cite_shas": ("${passageSha(words)}",),
  "cite_places": ("${passagePlace(source, passageSha(words))}",),
))
''');
      fact = (await readFactRecords(storage)).single;
      await recordFactDecision(storage, fact, 'accepted');
      expect(await waitingFacts(storage), isEmpty);
    });

    test('one that waits shows the paragraph it rests on', () async {
      await storage.delete(factDecisionsPath);
      final item = (await waitingFacts(storage)).single;
      expect(item.status, 'proposed');
      expect(item.now, isEmpty);
      final rests = item.rests['note:mira-key']!;
      expect(rests.path, 'notes/mira-key.typ');
      expect(passageSha(rests.text), item.fact.shas['note:mira-key']);
    });

    test('Still holds ties it to the paragraph as it is now', () async {
      await write(
        'notes/mira-key.typ',
        page('mira-key', 'Ключ теперь у соседа.\n\nYes.\n'),
      );
      final item = (await waitingFacts(storage)).single;
      expect(item.status, 'held');
      expect(item.now['note:mira-key']!.text, 'Ключ теперь у соседа.');
      expect(await acceptWaitingFact(storage, item), true);
      expect(await waitingFacts(storage), isEmpty);
      final after = (await readFactRecords(storage)).single;
      expect(after.shas['note:mira-key'], passageSha('Ключ теперь у соседа.'));
      expect(factStatus(after, await readFactDecisions(storage)), 'accepted');
    });

    test(
      'Still holds keeps what is written to the decision meanwhile',
      () async {
        await write(
          'notes/mira-key.typ',
          page('mira-key', 'Ключ теперь у соседа.\n\nYes.\n'),
        );
        final item = (await waitingFacts(storage)).single;
        final busy = BusyStorage(
          vault,
          fact.path,
          (now) => '$now\nTyped meanwhile.\n',
        );
        expect(await acceptWaitingFact(busy, item), true);
        await busy.saved;
        expect(await storage.readText(fact.path), contains('Typed meanwhile.'));
        expect(
          (await readFactRecords(storage)).single.shas['note:mira-key'],
          passageSha('Ключ теперь у соседа.'),
        );
      },
    );

    test('Still holds says no when the decision has other words now', () async {
      await write('notes/mira-key.typ', page('mira-key', 'New words.\n'));
      final item = (await waitingFacts(storage)).single;
      final source = await storage.readText(fact.path);
      await write(
        fact.path,
        source.replaceFirst('Key is outside', 'Key is inside'),
      );
      expect(await acceptWaitingFact(storage, item), false);
      expect(await storage.readText(fact.path), contains('Key is inside'));
    });

    test('a removed paragraph can only be dropped', () async {
      await write('notes/mira-key.typ', page('mira-key', 'Yes.\n'));
      final item = (await waitingFacts(storage)).single;
      expect(item.now, {'note:mira-key': null});
      expect(await acceptWaitingFact(storage, item), false);
      await recordFactDecision(storage, fact, 'retracted');
      expect(await waitingFacts(storage), isEmpty);
    });

    test('Still holds says no when the note or the fact went away', () async {
      await write('notes/mira-key.typ', page('mira-key', 'New words.\n'));
      final item = (await waitingFacts(storage)).single;
      await storage.delete('notes/mira-key.typ');
      expect(await acceptWaitingFact(storage, item), false);
      await write('notes/mira-key.typ', page('mira-key', 'New words.\n'));
      await storage.delete('notes/records/fact/f.typ');
      expect(await acceptWaitingFact(storage, item), false);
    });

    test('a decision without a full day does not break a look back', () {
      final memory = factIsMemoryOn(
        fact,
        [FactDecision(fact.id, 'accepted', fact.contentHash, '2026')],
        '2026-12-24',
        asOf: true,
      );
      expect(memory, false);
    });

    test('a note not here asks only when it was deleted', () async {
      await storage.delete('notes/mira-key.typ');
      expect(await waitingFacts(storage), isEmpty);
      // An earlier version kept for undo is not the note.
      await write('.anthorum/older/mira-key.typ', source);
      await delete0(storage, source);
      expect((await waitingFacts(storage)).single.now, {'note:mira-key': null});
    });

    test('a renamed note is no correction', () async {
      await storage.delete('notes/mira-key.typ');
      await write(
        'notes/key.typ',
        source.replaceAll('id: "mira-key"', 'id: "key"'),
      );
      await write(
        '$decisionsDir/mac.jsonl',
        '${jsonEncode(const Decision(at: '2026-12-25T10:00:00Z', device: 'mac', item: 'mira-key', source: redirectDecisionSource, action: 'accepted', target: 'key', context: 'rename').toJson())}\n',
      );
      expect(await readPassageShas(storage, {'mira-key'}), isNotEmpty);
      expect(await waitingFacts(storage), isEmpty);
    });
  });

  test('a device notes once when it first met a correction', () async {
    for (var i = 0; i < 2; i++) {
      await recordSeen(storage, ['deleted:a@1'], device: 'mac');
    }
    await recordSeen(storage, ['deleted:a@1'], device: 'phone');
    expect(
      const LineSplitter().convert(
        await storage.readText('$correctionsDir/mac.jsonl'),
      ),
      hasLength(1),
    );
    expect(await storage.exists('$correctionsDir/phone.jsonl'), true);
  });
}

Future<void> delete0(VaultStorage storage, String source) => recordDeletion(
  storage,
  path: 'notes/mira-key.typ',
  source: source,
  device: 'phone',
);
