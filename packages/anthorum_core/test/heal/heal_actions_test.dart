import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_actions.dart';
import 'package:anthorum_core/src/heal_apply.dart';
import 'package:anthorum_core/src/heal_record.dart';

final now = DateTime.utc(2026, 12, 3, 12);
const path = 'notes/a.typ';

HealRecord record({String before = 'old', String after = 'new', String filePath = path}) =>
    HealRecord.proposed(
      detector: 'fake',
      tier: 1,
      at: '2026-12-03T11:00:00Z',
      device: 'source',
      subject: filePath,
      edits: [HealEdit(path: filePath, start: 0, before: before, after: after)],
    );

class Memory {
  final files = <String, String>{path: 'old'};
  final ledger = <HealRecord>[];

  Future<String?> read(String path) async => files[path];

  Future<bool> write(String path, String Function(String current) transform) async {
    files[path] = transform(files[path] ?? '');
    return true;
  }

  Future<void> append(List<HealRecord> rows) async => ledger.addAll(rows);

  Future<HealOutcome> apply(HealRecord r, {String status = 'applied', String device = 'devA'}) =>
      applyHealRecord(r, read: read, write: write, append: append, status: status, device: device, now: now);
}

void main() {
  test('applies one edit and records hashes and metadata', () async {
    final memory = Memory();
    expect(await memory.apply(record()), HealOutcome.done);
    expect(memory.files[path], 'new');
    expect(memory.ledger, hasLength(1));
    final row = memory.ledger.single;
    expect(row.status, 'applied');
    expect(row.at, now.toIso8601String());
    expect(row.device, 'devA');
    expect(row.shaBefore[path], healSha('old'));
    expect(row.shaAfter[path], healSha('new'));
  });

  test('writes the ledger before invoking the file writer', () async {
    final memory = Memory();
    var ledgerLengthAtWrite = -1;
    Future<bool> write(String path, String Function(String current) transform) async {
      ledgerLengthAtWrite = memory.ledger.length;
      memory.files[path] = transform(memory.files[path] ?? '');
      return true;
    }

    expect(await applyHealRecord(record(), read: memory.read, write: write, append: memory.append,
        status: 'applied', device: 'devA', now: now), HealOutcome.done);
    expect(ledgerLengthAtWrite, 1);
  });

  test('stale text is logged outdated without an edit', () async {
    final memory = Memory()..files[path] = 'gone';
    expect(await memory.apply(record()), HealOutcome.outdated);
    expect(memory.files[path], 'gone');
    expect(memory.ledger.map((r) => r.status), ['outdated']);
  });

  test('a missing ordinary file is outdated, while an empty create succeeds', () async {
    final missing = Memory()..files.clear();
    expect(await missing.apply(record()), HealOutcome.outdated);
    expect(missing.ledger.single.status, 'outdated');

    final created = Memory()..files.clear();
    expect(await created.apply(record(before: '', after: 'page')), HealOutcome.done);
    expect(created.files[path], 'page');
  });

  test('a race during write leaves the other text and leaves the repair open', () async {
    final memory = Memory();
    Future<bool> racingWrite(String path, String Function(String current) transform) async {
      memory.files[path] = 'other writer';
      memory.files[path] = transform(memory.files[path]!);
      return true;
    }

    expect(await applyHealRecord(record(), read: memory.read, write: racingWrite, append: memory.append,
        status: 'applied', device: 'devA', now: now), HealOutcome.outdated);
    expect(memory.files[path], 'other writer');
    expect(memory.ledger.map((r) => r.status), ['applied', 'proposed']);
    expect(HealLedger(memory.ledger).blocks(record().id), isFalse);
  });

  test('a repair that was not written can be offered again', () async {
    final memory = Memory();
    Future<bool> failedWrite(String path, String Function(String current) transform) async => false;
    expect(await applyHealRecord(record(), read: memory.read, write: failedWrite, append: memory.append,
        status: 'applied', device: 'devA', now: now), HealOutcome.failed);
    expect(memory.ledger.map((r) => r.status), ['applied', 'proposed']);
    expect(memory.ledger.last.evidence['reason'], 'write-failed');
    final ledger = HealLedger(memory.ledger);
    expect(ledger.blocks(record().id), isFalse);
    expect(recentHeals(ledger, now, accepted: true), isEmpty);
  });

  test('an undo that was not written can be tried again', () async {
    for (final changed in [false, true]) {
      final memory = Memory();
      await memory.apply(record(), status: 'accepted');
      Future<bool> failed(String path, String Function(String current) transform) async {
        if (changed) transform('typed meanwhile');
        return false;
      }
      HealRecord listed() => recentHeals(HealLedger(memory.ledger), now, accepted: true).single;
      Future<HealOutcome> undo(HealWrite write) => undoHealRecord(listed(), read: memory.read,
          write: write, append: memory.append, device: 'devA', now: now);
      expect(await undo(failed), changed ? HealOutcome.outdated : HealOutcome.failed);
      expect(listed().status, 'accepted');
      expect(await undo(memory.write), HealOutcome.done);
      expect(memory.files[path], 'old');
      expect(HealLedger(memory.ledger).statusOf(record().id), 'reverted');
    }
  });

  test('a write that throws counts as one that failed', () async {
    final memory = Memory();
    Future<bool> full(String path, String Function(String current) transform) =>
        Future.error(const FileSystemException('disk full'));
    Future<HealOutcome> apply(HealWrite write) => applyHealRecord(record(),
        read: memory.read, write: write, append: memory.append,
        status: 'accepted', device: 'devA', now: now);
    expect(await apply(full), HealOutcome.failed);
    expect(HealLedger(memory.ledger).blocks(record().id), isFalse);

    expect(await apply(memory.write), HealOutcome.done);
    expect(await undoHealRecord(memory.ledger.last, read: memory.read, write: full,
        append: memory.append, device: 'devA', now: now), HealOutcome.failed);
    expect(HealLedger(memory.ledger).statusOf(record().id), 'accepted');
  });

  test('a repair that is on the page counts, also when the write says no', () async {
    for (final typed in ['', '\nmore typed']) {
      final memory = Memory()..files[path] = 'old line';
      Future<bool> typedOn(String path, String Function(String current) transform) async {
        memory.files[path] = '${transform(memory.files[path]!)}$typed';
        if (typed.isEmpty) throw StateError('after it was written');
        return false;
      }
      expect(await applyHealRecord(record(), read: memory.read, write: typedOn,
          append: memory.append, status: 'accepted', device: 'devA', now: now), HealOutcome.done);
      expect(memory.ledger.map((r) => r.status), ['accepted']);
      expect(memory.files[path], 'new line$typed');
    }
  });

  test('an undo that is on the page counts, also when the write says no', () async {
    final memory = Memory();
    await memory.apply(record(), status: 'accepted');
    Future<bool> undone(String path, String Function(String current) transform) async {
      memory.files[path] = transform(memory.files[path]!);
      return false;
    }
    expect(await undoHealRecord(memory.ledger.single, read: memory.read, write: undone,
        append: memory.append, device: 'devA', now: now), HealOutcome.done);
    expect(HealLedger(memory.ledger).statusOf(record().id), 'reverted');
  });

  test('two devices accepting the same card apply it only once', () async {
    final files = <String, String>{path: 'old'};
    final a = <HealRecord>[];
    final b = <HealRecord>[];
    Future<String?> read(String path) async => files[path];
    Future<bool> write(String path, String Function(String current) transform) async {
      files[path] = transform(files[path] ?? '');
      return true;
    }
    Future<void> appendA(List<HealRecord> rows) async => a.addAll(rows);
    Future<void> appendB(List<HealRecord> rows) async => b.addAll(rows);

    final card = record();
    expect(await applyHealRecord(card, read: read, write: write, append: appendA,
        status: 'accepted', device: 'devA', now: now), HealOutcome.done);
    expect(await applyHealRecord(card, read: read, write: write, append: appendB,
        status: 'accepted', device: 'devB', now: now), HealOutcome.outdated);
    expect(files[path], 'new');
    expect(a.map((r) => r.status), ['accepted']);
    expect(b.map((r) => r.status), ['outdated']);
    expect(HealLedger([...a, ...b]).statusOf(card.id), 'accepted');
  });

  test('undo restores the prior text and records before writing', () async {
    final memory = Memory();
    await memory.apply(record());
    final applied = memory.ledger.single;
    var ledgerLengthAtWrite = -1;
    Future<bool> write(String path, String Function(String current) transform) async {
      ledgerLengthAtWrite = memory.ledger.length;
      memory.files[path] = transform(memory.files[path] ?? '');
      return true;
    }

    expect(await undoHealRecord(record().copyWith(shaAfter: applied.shaAfter), read: memory.read,
        write: write, append: memory.append, device: 'devA', now: now), HealOutcome.done);
    expect(memory.files[path], 'old');
    expect(memory.ledger.last.status, 'reverted');
    expect(ledgerLengthAtWrite, 2);
  });

  test('cannot undo changed or missing text and makes no ledger row or write', () async {
    final memory = Memory()..files[path] = 'edited elsewhere';
    var writes = 0;
    Future<bool> write(String path, String Function(String current) transform) async {
      writes++;
      memory.files[path] = transform(memory.files[path] ?? '');
      return true;
    }
    expect(await undoHealRecord(record(), read: memory.read, write: write, append: memory.append,
        device: 'devA', now: now), HealOutcome.cannotUndo);
    expect(memory.ledger, isEmpty);
    expect(writes, 0);

    memory.files.clear();
    expect(await undoHealRecord(record(), read: memory.read, write: write, append: memory.append,
        device: 'devA', now: now), HealOutcome.cannotUndo);
    expect(memory.ledger, isEmpty);
    expect(writes, 0);
  });

  test('decline and later append their statuses and edits and block the id', () async {
    final rejected = Memory();
    final card = record();
    await declineHealRecord(card, rejected.append, status: 'rejected', device: 'devA', now: now);
    expect(rejected.ledger.single.status, 'rejected');
    expect(
      rejected.ledger.single.edits.map((edit) => edit.toJson()).toList(),
      card.edits.map((edit) => edit.toJson()).toList(),
    );
    expect(HealLedger(rejected.ledger).blocks(card.id), isTrue);

    final ignored = Memory();
    await declineHealRecord(card, ignored.append, status: 'ignored', device: 'devA', now: now);
    expect(ignored.ledger.single.status, 'ignored');
    // Later blocks for 7 days after the row's time: read the ledger at the
    // test's clock, not today's (this failed from 2026-12-10 12:00 UTC on).
    expect(HealLedger(ignored.ledger, now: now).blocks(card.id), isTrue);
  });

  test('protected thesis path throws before recording or writing', () async {
    final memory = Memory();
    final protected = record(filePath: 'projects/thesis/t.typ');
    await expectLater(memory.apply(protected), throwsArgumentError);
    expect(memory.ledger, isEmpty);
    expect(memory.files.keys, [path]);
  });

  test('a repair that cannot be written down is not made', () async {
    final memory = Memory();
    Future<void> full(List<HealRecord> rows) => Future.error('disk full');
    expect(
      await applyHealRecord(record(), read: memory.read, write: memory.write,
          append: full, status: 'applied', device: 'devA', now: now),
      HealOutcome.failed,
    );
    expect(memory.files[path], 'old');
    await memory.apply(record());
    expect(
      await undoHealRecord(memory.ledger.single, read: memory.read,
          write: memory.write, append: full, device: 'devA', now: now),
      HealOutcome.failed,
    );
    expect(memory.files[path], 'new');
  });
}
