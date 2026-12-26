import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/src/fact_write.dart';
import 'package:test/test.dart';

import '../../bin/mcp.dart';

String page(String id, String body) =>
    '#import "/_system/tylog.typ" as tylog\n'
    '#show: tylog.note.with(id: "$id", title: "$id", kind: "note")\n\n$body';

void main() {
  test('passages: paragraphs, headings and list items, without the header', () {
    final source = page(
      'a',
      '= Plan\nWe meet\n  on Monday.\n\n- buy putty\n  and paint\n- call\n'
          '\n// tylog:auto-entities\nGenerated.\n',
    );
    expect(notePassages(source), [
      '= Plan',
      'We meet on Monday.',
      '- buy putty and paint',
      '- call',
    ]);
    // Spaces and line breaks are no correction.
    expect(
      passageShas(source),
      passageShas(
        source.replaceFirst('We meet\n  on Monday.', 'We  meet on\nMonday.'),
      ),
    );
    expect(passageWith(source, 'on  Monday'), 'We meet on Monday.');
    expect(passageWith(source, 'nothing'), null);
    // Two different paragraphs hold it.
    expect(passageWith(source, 'n'), null);
  });

  group('a decision that rests on a paragraph', () {
    late Directory vault;
    late LocalVaultStorage storage;
    late String id;
    const secret = 'Zebra rent is 900';
    final note = page('rent', '$secret a month.\n\nThe door is green.\n');

    Future<String> call(String tool, Map<String, Object?> args) async {
      final result =
          await callMcpTool(vault, {'name': tool, 'arguments': args}) as Map;
      return (result['content'] as List).single['text'] as String;
    }

    Future<String> recall() => call('recall', {'query': 'zebra'});

    setUp(() async {
      vault = await Directory.systemTemp.createTemp('corrections');
      storage = LocalVaultStorage(vault);
      await storage.createDirectory('.anthorum');
      await storage.writeText('.anthorum/settings.json', '{"version":5}');
      await storage.createDirectory('notes');
      await storage.writeText('notes/rent.typ', note);
      await storage.writeText('notes/other.typ', page('other', 'Paint.\n'));
      await VaultMaintenance(storage, publishDonor: false).buildIndex();
      id = await proposeFact(
        vault,
        statement: 'Budget with zebra rent 900',
        cites: ['note:rent "rent is 900"'],
        source: 'chat',
        agent: 'test',
      );
      final fact = (await readFactRecords(storage)).single;
      await recordFactDecision(storage, fact, 'accepted');
    });
    tearDown(() => vault.delete(recursive: true));

    test('keeps a fingerprint and not the words', () async {
      final fact = (await readFactRecords(storage)).single;
      expect(fact.citeTexts, ['note:rent']);
      expect(fact.shas['note:rent'], passageSha('$secret a month.'));
      expect(await storage.readText(fact.path), isNot(contains(secret)));
    });

    test('an agent must name the paragraph; a wrong one is refused', () async {
      for (final (cite, why) in [
        ('note:rent', 'which paragraph'),
        ('note:rent "blue door"', 'not in exactly one paragraph'),
        ('note:none "x"', 'No note with id none'),
      ]) {
        await expectLater(
          proposeFact(
            vault,
            statement: 'Other',
            cites: [cite],
            source: 'chat',
            agent: 'test',
          ),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'why',
              contains(why),
            ),
          ),
        );
      }
    });

    test('is given while its paragraph stands, wherever it moves', () async {
      expect(await recall(), contains('[same] Budget with zebra rent 900'));
      await storage.delete('notes/rent.typ');
      await storage.writeText(
        'notes/moved.typ',
        page('rent', 'The door is blue now.\n\n$secret\na month.\n'),
      );
      expect(await recall(), contains('[same] Budget with zebra rent 900'));
    });

    test('is held back once the person changes the paragraph', () async {
      await storage.writeText('notes/rent.typ', note.replaceAll('900', '950'));
      final text = await recall();
      expect(text, contains('$id: note:rent changed'));
      expect(text, isNot(contains('Budget with zebra')));
      final explored = await call('explore', {'what': 'rent'});
      expect(explored, isNot(contains('Budget with zebra')));
      expect(explored, contains('Held back: 1 decision rests'));
      // Undoing the correction gives it back.
      await storage.writeText('notes/rent.typ', note);
      expect(await recall(), contains('[same] Budget with zebra'));
    });

    test('is held back when the note is gone, also as of a past day', () async {
      await storage.delete('notes/rent.typ');
      expect(await recall(), contains('$id: note:rent is not here'));
      final past = await call('recall', {
        'query': 'zebra',
        'as_of': DateTime.now().toUtc().toIso8601String().substring(0, 10),
      });
      expect(past, isNot(contains('Budget with zebra')));
    });

    test('a decision without a fingerprint says it is not checked', () async {
      final fact = (await readFactRecords(storage)).single;
      await storage.writeText(
        fact.path,
        (await storage.readText(
          fact.path,
        )).replaceAll(fact.shas['note:rent']!, ''),
      );
      await recordFactDecision(
        storage,
        (await readFactRecords(storage)).single,
        'accepted',
      );
      expect(await recall(), contains('[unchecked] Budget with zebra'));
    });
  });
}
