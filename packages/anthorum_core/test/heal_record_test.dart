import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_record.dart';
import 'package:anthorum_core/src/storage.dart';

HealRecord record({
  String id = 'id1',
  String status = 'proposed',
  String at = '2026-12-01T10:00:00',
  String detector = 'empty-target',
  List<HealEdit>? edits,
}) => HealRecord(
  id: id,
  detector: detector,
  tier: 1,
  status: status,
  at: at,
  device: 'devA',
  subject: 'notes/a.typ',
  edits:
      edits ??
      [
        const HealEdit(
          path: 'notes/a.typ',
          start: 4,
          before: '#x[a]',
          after: 'a',
        ),
      ],
);

void main() {
  group('heal record', () {
    test('id is the first 16 SHA1 hex characters of its fields', () {
      final expected = sha1
          .convert(utf8.encode('empty-target\nnotes/a.typ\nX\nY'))
          .toString()
          .substring(0, 16);
      expect(healRecordId('empty-target', 'notes/a.typ', 'X', 'Y'), expected);
      expect(healRecordId('other', 'notes/a.typ', 'X', 'Y'), isNot(expected));
      expect(
        healRecordId('empty-target', 'notes/a.typ', 'X', 'Z'),
        isNot(expected),
      );
    });

    test(
      'proposed records derive ids from their edit or empty-edit target',
      () {
        final edited = HealRecord.proposed(
          detector: 'empty-target',
          tier: 1,
          at: '2026-12-01T10:00:00',
          device: 'devA',
          subject: 'notes/a.typ',
          edits: [
            const HealEdit(
              path: 'notes/a.typ',
              start: 4,
              before: '#x[a]',
              after: 'a',
            ),
          ],
          evidence: {'target': ''},
        );
        expect(edited.status, 'proposed');
        expect(
          edited.id,
          healRecordId('empty-target', 'notes/a.typ', '#x[a]', 'a'),
        );
        final noEdit = HealRecord.proposed(
          detector: 'needs-import',
          tier: 2,
          at: '2026-12-01T10:00:00',
          device: 'devA',
          subject: 'notes/a.typ',
          edits: [],
          evidence: {'target': 'IADE/x.pdf'},
        );
        expect(
          noEdit.id,
          healRecordId('needs-import', 'notes/a.typ', 'IADE/x.pdf', ''),
        );
      },
    );

    test('JSON line round trips and escapes embedded newlines and quotes', () {
      final r = record(
        edits: [
          const HealEdit(
            path: 'notes/a.typ',
            start: 0,
            before: 'a\n"b',
            after: 'c\n"d',
          ),
        ],
      );
      final line = encodeHealLine(r);
      expect(line, isNot(contains('\n')));
      final decoded = parseHealLog(line);
      expect(decoded, hasLength(1));
      expect(decoded.single.toJson(), r.toJson());
      expect(r.toJson().keys.toList(), [
        'id',
        'detector',
        'tier',
        'status',
        'at',
        'device',
        'subject',
        'edits',
        'sha_before',
        'sha_after',
        'evidence',
      ]);
      expect((r.toJson()['edits'] as List).single.keys.toList(), [
        'path',
        'start',
        'before',
        'after',
      ]);
    });

    test(
      'parser skips malformed lines and keeps valid records in file order',
      () {
        final first = record(id: 'first');
        final second = record(id: 'second');
        final invalidEdit = {
          ...record().toJson(),
          'edits': [
            {'path': 'notes/a.typ', 'start': 'x', 'before': '', 'after': ''},
          ],
        };
        final lines = [
          encodeHealLine(first),
          '',
          'not json',
          '[]',
          '{}',
          jsonEncode(invalidEdit),
          encodeHealLine(second),
        ].join('\n');
        expect(parseHealLog(lines).map((r) => r.id), ['first', 'second']);
      },
    );
  });

  group('heal ledger', () {
    test(
      'newest timestamp wins regardless of input order; equal timestamps use later entry',
      () {
        final applied = record(status: 'applied', at: '2026-12-01T10:00:00');
        final reverted = record(status: 'reverted', at: '2026-12-02T10:00:00');
        expect(HealLedger([applied, reverted]).statusOf('id1'), 'reverted');
        expect(HealLedger([reverted, applied]).statusOf('id1'), 'reverted');
        final laterList = record(status: 'accepted', at: applied.at);
        expect(HealLedger([applied, laterList]).statusOf('id1'), 'accepted');
      },
    );

    test(
      'outdated preserves terminal statuses, but overrides ignored or no status',
      () {
        for (final status in ['applied', 'accepted', 'rejected', 'reverted']) {
          expect(
            HealLedger([
              record(status: status),
              record(status: 'outdated', at: '2026-12-02T10:00:00'),
            ]).statusOf('id1'),
            status,
          );
        }
        expect(
          HealLedger([
            record(status: 'ignored'),
            record(status: 'outdated', at: '2026-12-02T10:00:00'),
          ]).statusOf('id1'),
          'outdated',
        );
        expect(
          HealLedger([record(status: 'outdated')]).statusOf('id1'),
          'outdated',
        );
      },
    );

    test('ignored expires after seven days', () {
      final ignored = record(status: 'ignored', at: '2026-12-02T00:00:00');
      final expired = HealLedger([
        ignored,
      ], now: DateTime.parse('2026-12-10T00:00:00'));
      expect(expired.statusOf('id1'), isNull);
      expect(expired.blocks('id1'), isFalse);
      expect(expired.latest, isNot(contains('id1')));
      final active = HealLedger([
        ignored,
      ], now: DateTime.parse('2026-12-05T00:00:00'));
      expect(active.statusOf('id1'), 'ignored');
      expect(active.blocks('id1'), isTrue);
    });

    test('blocks only applied, accepted, rejected and reverted', () {
      final ledger = HealLedger([
        for (final status in [
          'applied',
          'accepted',
          'rejected',
          'reverted',
          'proposed',
          'outdated',
        ])
          record(id: status, status: status),
      ]);
      for (final status in ['applied', 'accepted', 'rejected', 'reverted']) {
        expect(ledger.blocks(status), isTrue);
      }
      for (final status in ['proposed', 'outdated']) {
        expect(ledger.blocks(status), isFalse);
      }
      expect(ledger.blocks('missing'), isFalse);
    });

    test(
      'loads only top-level device JSONL ledgers and tolerates a missing directory',
      () async {
        final root = await Directory.systemTemp.createTemp('heal-ledger-');
        addTearDown(() => root.delete(recursive: true));
        final storage = LocalVaultStorage(root);
        await storage.createDirectory(healDir);
        await storage.writeText(
          '$healDir/devA.jsonl',
          '${encodeHealLine(record(id: 'a', status: 'applied'))}\n',
        );
        await storage.writeText(
          '$healDir/devB.jsonl',
          '${encodeHealLine(record(id: 'b', status: 'accepted'))}\n',
        );
        await storage.createDirectory('$healDir/shadow');
        await storage.writeText(
          '$healDir/shadow/2026-12-03.jsonl',
          '${encodeHealLine(record(id: 'shadow', status: 'applied'))}\n',
        );
        await storage.writeText(
          '$healDir/healer.json',
          encodeHealLine(record(id: 'healer', status: 'applied')),
        );
        final ledger = await loadHealLedger(storage);
        expect(ledger.statusOf('a'), 'applied');
        expect(ledger.statusOf('b'), 'accepted');
        expect(ledger.statusOf('shadow'), isNull);
        expect(ledger.statusOf('healer'), isNull);
        final emptyRoot = await Directory.systemTemp.createTemp(
          'heal-ledger-empty-',
        );
        addTearDown(() => emptyRoot.delete(recursive: true));
        expect(
          (await loadHealLedger(LocalVaultStorage(emptyRoot))).latest,
          isEmpty,
        );
      },
    );

    test(
      'append creates the per-device log, appends rows, and ignores empty batches',
      () async {
        final root = await Directory.systemTemp.createTemp('heal-append-');
        addTearDown(() => root.delete(recursive: true));
        final storage = LocalVaultStorage(root);
        final path = '$healDir/devA.jsonl';
        await appendHealRecords(storage, 'devA', [
          record(id: 'one'),
          record(id: 'two'),
        ]);
        var text = await storage.readText(path);
        expect(const LineSplitter().convert(text), hasLength(2));
        expect(
          text.split('\n').take(2).every((line) => line.isNotEmpty),
          isTrue,
        );
        expect(text.endsWith('\n'), isTrue);
        await appendHealRecords(storage, 'devA', [record(id: 'three')]);
        text = await storage.readText(path);
        expect(const LineSplitter().convert(text), hasLength(3));
        final absentRoot = await Directory.systemTemp.createTemp(
          'heal-append-empty-',
        );
        addTearDown(() => absentRoot.delete(recursive: true));
        final absentStorage = LocalVaultStorage(absentRoot);
        await appendHealRecords(absentStorage, 'devA', []);
        expect(await absentStorage.exists('$healDir/devA.jsonl'), isFalse);
      },
    );
  });
}
