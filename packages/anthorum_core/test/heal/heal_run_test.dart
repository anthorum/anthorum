import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_record.dart';
import 'package:anthorum_core/src/heal_run.dart';
import 'package:anthorum_core/src/storage.dart';

final now = DateTime.utc(2026, 12, 3, 12);

HealRecord record(String path, String before, String after, {String detector = 'empty-target', int tier = 1, int? start}) =>
    HealRecord.proposed(
      detector: detector,
      tier: tier,
      at: now.toIso8601String(),
      device: 'source',
      subject: path,
      edits: [HealEdit(path: path, start: start ?? 0, before: before, after: after)],
    );

void main() {
  late Directory temp;
  late Directory vault;
  late Directory backups;
  late LocalVaultStorage storage;

  test('a run that fixes nothing is written and named', () async {
    await writeHealRun(storage, host: 'mac.local', now: now, found: 4);
    final row = jsonDecode(await storage.readText(healLastRunPath)) as Map;
    expect(row['at'], now.toIso8601String());
    expect((row['found'], row['applied'], row['undone']), (4, 0, 0));
    expect(row['refused'], isNull);
    final line = await healRunLine(storage, now: now);
    expect(line, startsWith('Last repair run: '));
    expect(line, endsWith('found 4, fixed 0, undone 0'));
  });

  test('a healer silent for two days is named', () async {
    await claimHealer(storage, host: 'mac.local', now: now);
    expect(await healRunLine(storage, now: now), isNull);
    const warning = 'Healer mac.local has not run for two days';
    final later = now.add(const Duration(days: 2, minutes: 1));
    expect(await healRunLine(storage, now: later), contains(warning));
    await writeHealRun(storage, host: 'mac.local', now: later);
    expect(await healRunLine(storage, now: later), isNot(contains(warning)));
  });

  test('a refused run does not count as a completed one', () async {
    await claimHealer(storage, host: 'mac.local', now: now);
    await writeHealRun(storage, host: 'mac.local', now: now);
    final later = now.add(const Duration(days: 3));
    await writeHealRun(
      storage,
      host: 'mac.local',
      now: later,
      refused: 'Anthorum is running',
    );
    final row = jsonDecode(await storage.readText(healLastRunPath)) as Map;
    expect(row['completed_at'], now.toIso8601String());
    final line = await healRunLine(storage, now: later);
    expect(line, contains('refused: Anthorum is running'));
    expect(line, contains('has not run for two days'));
  });

  test('a file written before `by` still reads', () async {
    final later = now.add(const Duration(hours: 1));
    await storage.createDirectory('_system/heal');
    await storage.writeText(
      healLastRunPath,
      jsonEncode({
        'at': later.toIso8601String(),
        'host': 'mac.local',
        'found': 0,
        'applied': 0,
        'undone': 0,
        'refused': 'Anthorum is running',
        'completed_at': now.toIso8601String(),
      }),
    );
    final line = (await healRunLine(storage, now: later))!;
    expect(line, isNot(contains('found')));
    expect(line, isNot(contains(' by ')));
    expect(line, contains('refused: Anthorum is running'));
    await writeHealRun(
      storage,
      host: 'mac.local',
      now: later,
      refused: 'Anthorum is running',
      by: 'job',
    );
    expect(await healRunLine(storage, now: later), isNot(contains('found')));
  });

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('heal-run-');
    vault = Directory('${temp.path}/vault')..createSync();
    backups = Directory('${temp.path}/backups');
    storage = LocalVaultStorage(vault);
  });
  tearDown(() async => temp.delete(recursive: true));

  test('applies records, backs up originals, and writes ledger first', () async {
    await storage.writeText('notes/a.typ', 'before X');
    await storage.writeText('notes/b.typ', 'before X');
    var reindexes = 0;
    final result = await runHealApply(
      storage: storage,
      records: [record('notes/a.typ', 'before X', 'after Y'), record('notes/b.typ', 'before X', 'after Y')],
      device: 'devA', backupDir: backups,
      compiles: (path) async => !(await storage.readText(path)).contains('BROKEN'),
      reindex: () async { reindexes++; return 0; }, brokenBefore: 0, now: now,
    );
    expect(result.applied, {'empty-target': 2});
    expect(await storage.readText('notes/a.typ'), 'after Y');
    expect(await storage.readText('notes/b.typ'), 'after Y');
    expect(await File('${backups.path}/notes/a.typ').readAsBytes(), utf8.encode('before X'));
    expect(parseHealLog(await storage.readText('_system/heal/devA.jsonl')).map((r) => r.status), ['applied', 'applied']);
    expect(result.revertedRun, isFalse);
    expect(reindexes, 1);
  });

  test('reverts only a file that compiled before and failed after', () async {
    await storage.writeText('notes/a.typ', 'before X');
    await storage.writeText('notes/b.typ', 'before X');
    final result = await runHealApply(
      storage: storage,
      records: [record('notes/a.typ', 'before X', 'BROKEN'), record('notes/b.typ', 'before X', 'after Y')],
      device: 'devA', backupDir: backups,
      compiles: (path) async => !(await storage.readText(path)).contains('BROKEN'),
      reindex: () async => 0, brokenBefore: 0, now: now,
    );
    expect(await storage.readText('notes/a.typ'), 'before X');
    expect(await storage.readText('notes/b.typ'), 'after Y');
    expect(parseHealLog(await storage.readText('_system/heal/devA.jsonl')).map((r) => r.status), ['applied', 'reverted', 'applied']);
    expect(result.revertedFiles, 1);
    expect(result.applied, {'empty-target': 1});
  });

  test('keeps an edit when its file already failed compilation before', () async {
    await storage.writeText('notes/a.typ', 'BROKEN before X');
    final result = await runHealApply(
      storage: storage, records: [record('notes/a.typ', 'before X', 'after Y')], device: 'devA', backupDir: backups,
      compiles: (path) async => !(await storage.readText(path)).contains('BROKEN'),
      reindex: () async => 0, brokenBefore: 0, now: now,
    );
    expect(await storage.readText('notes/a.typ'), 'BROKEN after Y');
    expect(result.applied, {'empty-target': 1});
    expect(result.revertedFiles, 0);
  });

  test('reverts the whole run when broken links rise and reindexes again', () async {
    await storage.writeText('notes/a.typ', 'before X');
    await storage.writeText('notes/b.typ', 'before X');
    var reindexes = 0;
    final result = await runHealApply(
      storage: storage, records: [record('notes/a.typ', 'before X', 'after Y'), record('notes/b.typ', 'before X', 'after Y')],
      device: 'devA', backupDir: backups,
      compiles: (path) async => true,
      reindex: () async => ++reindexes == 1 ? 1 : 0, brokenBefore: 0, now: now,
    );
    expect(await storage.readText('notes/a.typ'), 'before X');
    expect(await storage.readText('notes/b.typ'), 'before X');
    expect(parseHealLog(await storage.readText('_system/heal/devA.jsonl')).where((r) => r.status == 'reverted'), hasLength(2));
    expect(result.revertedRun, isTrue);
    expect(result.applied, isEmpty);
    expect(reindexes, 2);
  });

  test('a repair that could not be taken back counts as applied', () async {
    await storage.writeText('notes/a.typ', 'before X');
    final result = await runHealApply(
      storage: storage, records: [record('notes/a.typ', 'before X', 'BROKEN')],
      device: 'devA', backupDir: backups,
      compiles: (path) async {
        if (!(await storage.readText(path)).contains('BROKEN')) return true;
        await storage.writeText(path, 'typed since');
        return false;
      },
      reindex: () async => 0, brokenBefore: 0, now: now,
    );
    expect(await storage.readText('notes/a.typ'), 'typed since');
    expect(result.undone, 0);
    expect(result.applied, {'empty-target': 1});
  });

  for (final brokenAfter in [0, -1]) {
    test('keeps changes when reindex count rises by $brokenAfter or less', () async {
      await storage.writeText('notes/a.typ', 'before X');
      final result = await runHealApply(
        storage: storage, records: [record('notes/a.typ', 'before X', 'after Y')], device: 'devA', backupDir: backups,
        compiles: (path) async => true, reindex: () async => brokenAfter, brokenBefore: 0, now: now,
      );
      expect(await storage.readText('notes/a.typ'), 'after Y');
      expect(result.revertedRun, isFalse);
    });
  }

  test('logs stale records as outdated without writing', () async {
    await storage.writeText('notes/a.typ', 'changed elsewhere');
    final result = await runHealApply(
      storage: storage, records: [record('notes/a.typ', 'before X', 'after Y')], device: 'devA', backupDir: backups,
      compiles: (path) async => true, reindex: () async => 0, brokenBefore: 0, now: now,
    );
    expect(await storage.readText('notes/a.typ'), 'changed elsewhere');
    expect(parseHealLog(await storage.readText('_system/heal/devA.jsonl')).single.status, 'outdated');
    expect(result.applied, isEmpty);
  });

  test('applies same-file records from highest offset first', () async {
    await storage.writeText('notes/a.typ', '01234567890123456789012345');
    final result = await runHealApply(
      storage: storage,
      records: [record('notes/a.typ', '5', 'FIVE', start: 5), record('notes/a.typ', '0', 'ZERO', detector: 'other', start: 20)],
      device: 'devA', backupDir: backups, compiles: (path) async => true,
      reindex: () async => 0, brokenBefore: 0, now: now,
    );
    final text = await storage.readText('notes/a.typ');
    expect(text.substring(5, 9), 'FIVE');
    expect(text.substring(23, 27), 'ZERO');
    expect(result.applied, {'empty-target': 1, 'other': 1});
  });

  test('skips tier two and rejects a protected path before backup or ledger writes', () async {
    await storage.writeText('notes/a.typ', 'before X');
    final skipped = await runHealApply(
      storage: storage, records: [record('notes/a.typ', 'before X', 'after Y', tier: 2)], device: 'devA', backupDir: backups,
      compiles: (path) async => true, reindex: () async => 0, brokenBefore: 0, now: now,
    );
    expect(skipped.applied, isEmpty);
    expect(await storage.exists('_system/heal/devA.jsonl'), isFalse);
    await expectLater(runHealApply(
      storage: storage, records: [record('projects/thesis/t.typ', 'before X', 'after Y')], device: 'devA', backupDir: backups,
      compiles: (path) async => true, reindex: () async => 0, brokenBefore: 0, now: now,
    ), throwsArgumentError);
    expect(backups.existsSync(), isFalse);
    expect(await storage.exists('_system/heal/devA.jsonl'), isFalse);
  });

  final typstAvailable = () {
    try { return Process.runSync('typst', ['--version']).exitCode == 0; } on ProcessException { return false; }
  }();
  test('compiles a valid note and rejects malformed Typst', () async {
    final root = Directory('${temp.path}/typst-vault')..createSync();
    final repo = Directory.current.parent.parent;
    await Directory('${root.path}/_system').create(recursive: true);
    await File('${root.path}/_system/tylog.typ').writeAsBytes(await File('${repo.path}/typst/tylog/lib.typ').readAsBytes());
    await File('${root.path}/notes/good.typ').create(recursive: true);
    await File('${root.path}/notes/good.typ').writeAsString('#import "../_system/tylog.typ": *\n= Valid note\n');
    await File('${root.path}/notes/bad.typ').writeAsString('#tylog.ref-note("x"');
    expect(await typstCompiles(root, 'notes/good.typ'), isTrue);
    expect(await typstCompiles(root, 'notes/bad.typ'), isFalse);
  }, skip: typstAvailable ? false : 'typst --version failed');
}
