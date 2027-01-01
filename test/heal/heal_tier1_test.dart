import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum/heal_card.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

/// Refuses to write the pages, as a folder without access does.
class _Refuses extends LocalVaultStorage {
  _Refuses(super.root);
  var refuses = false;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (refuses && path.startsWith('notes/')) {
      throw FileSystemException('Refused', path);
    }
    await super.writeBytes(path, bytes);
  }

  @override
  Future<void> writeText(String path, String text) async {
    if (refuses && path.startsWith('notes/')) {
      throw FileSystemException('Refused', path);
    }
    await super.writeText(path, text);
  }
}

class _Log extends AppLog {
  _Log() : super(File('unused'));
  final lines = <String>[];

  @override
  Future<void> record(String source, Object error, StackTrace? stack) async =>
      lines.add('$source: $error');
}

class _Fixture {
  _Fixture(this.root, this.storage, this.vault, this.controller);
  final Directory root;
  final _Refuses storage;
  final Vault vault;
  final WorkspaceController controller;
  Future<void> close() async {
    controller.dispose();
    await deleteTempDir(root);
  }
}

Future<_Fixture> _fixture(
  Map<String, String> notes, {
  bool onDevice = false,
}) async {
  final root = await Directory.systemTemp.createTemp('heal-tier1-');
  final storage = _Refuses(root);
  final vault = Vault.withStorage(storage);
  await vault.ensureCreated();
  for (final entry in notes.entries) {
    final slash = entry.key.lastIndexOf('/');
    await storage.createDirectory(entry.key.substring(0, slash));
    await storage.writeText(
      entry.key,
      replaceNoteHeader(
        entry.value,
        NoteMetadataDraft(
          id: entry.key.split('/').last.replaceAll('.typ', ''),
          title: entry.key.split('/').last.replaceAll('.typ', ''),
        ),
      ),
    );
  }
  final controller = WorkspaceController(
    taskScheduler: TaskScheduler(),
    reconcileTasks: (_) async {},
    onDevice: onDevice,
  )..vault = vault;
  controller.deviceId = 'devA';
  controller.index = await scanVaultStorage(storage);
  return _Fixture(root, storage, vault, controller);
}

Future<void> _claim(_Fixture f, String host) async {
  await claimHealer(f.storage, host: host, now: DateTime.utc(2026, 11, 30));
}

Future<List<Map<String, dynamic>>> _ledger(_Fixture f) async {
  if (!await f.storage.exists('_system/heal/devA.jsonl')) return [];
  return (await f.storage.readText('_system/heal/devA.jsonl'))
      .trim()
      .split('\n')
      .map((line) => jsonDecode(line) as Map<String, dynamic>)
      .toList();
}

final _hasTypst = () {
  try {
    return Process.runSync('typst', ['--version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.utc(2026, 11, 30, 12);

  test('the open app makes a card of a page that does not compile', () async {
    final f = await _fixture({'notes/bad.typ': '#no-such-function()'});
    addTearDown(f.close);
    await _claim(f, 'mac-1');
    Future<bool> carded() async => (await f.controller.loadHealCards()).cards
        .any((c) => c.record.detector == 'typst-compile-error');

    f.controller.lastEditAt = DateTime.now();
    await f.controller.healTier1IfDue(now: now, host: 'mac-1', phone: false);
    expect(await carded(), isFalse, reason: 'the person types');

    f.controller.lastEditAt = null;
    var later = now.add(const Duration(minutes: 16));
    await f.controller.healTier1IfDue(now: later, host: 'mac-1', phone: true);
    expect(await carded(), isFalse, reason: 'never on a phone');

    later = later.add(const Duration(minutes: 16));
    await f.controller.healTier1IfDue(now: later, host: 'mac-1', phone: false);
    expect(await carded(), isTrue);
  }, skip: _hasTypst ? false : 'no typst');

  test('missing healer claim returns zero and writes nothing', () async {
    final f = await _fixture({'notes/a.typ': 'x #tylog.ref-note("")[kept] y'});
    addTearDown(f.close);
    final before = await f.storage.readText('notes/a.typ');
    expect(await f.controller.healTier1IfDue(now: now, host: 'mac-1'), 0);
    expect(await f.storage.readText('notes/a.typ'), before);
    expect(await f.storage.exists('_system/heal/devA.jsonl'), isFalse);
  });

  test('a different claimed host returns zero', () async {
    final f = await _fixture({'notes/a.typ': 'x #tylog.ref-note("")[kept] y'});
    addTearDown(f.close);
    await _claim(f, 'mac-2');
    expect(await f.controller.healTier1IfDue(now: now, host: 'mac-1'), 0);
  });

  test('applies tier 1 on the claimed host and records applied', () async {
    final f = await _fixture({'notes/a.typ': 'x #tylog.ref-note("")[kept] y'});
    addTearDown(f.close);
    await _claim(f, 'mac-1');
    expect(await f.controller.healTier1IfDue(now: now, host: 'mac-1'), 1);
    expect(await f.storage.readText('notes/a.typ'), endsWith('x kept y'));
    final lines = await _ledger(f);
    expect(lines, hasLength(1));
    expect(lines.single['status'], 'applied');
    expect(lines.single['device'], 'devA');
  });

  // An app left open in the background sees only changes from elsewhere, and
  // `anthorum heal --apply` stands back while it runs.
  test('a change from elsewhere starts the repairs too', () async {
    final f = await _fixture({'notes/a.typ': 'x'}, onDevice: true);
    addTearDown(f.close);
    await _claim(f, healHost());
    final page = await f.storage.readText('notes/a.typ');
    await f.storage.writeText(
      'notes/a.typ',
      '$page #tylog.ref-note("")[kept] y',
    );
    await f.controller.applyExternalChanges({'notes/a.typ'});
    final clock = Stopwatch()..start();
    // The line about the run is its last write.
    while (!await f.storage.exists('_system/heal/last-run.json') &&
        clock.elapsed.inSeconds < 15) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(await f.storage.readText('notes/a.typ'), endsWith('kept y'));
  });

  test('who only reads a shared vault changes no page of it', () async {
    final f = await _fixture({'notes/a.typ': 'x #tylog.ref-note("")[kept] y'});
    addTearDown(f.close);
    await _claim(f, 'mac-1');
    final before = await f.storage.readText('notes/a.typ');
    await createGroupSpace(
      f.storage,
      const GroupSpace(
        id: 'trip-1',
        name: 'Trip',
        rolesAt: 1,
        members: [
          GroupMember(
            id: 'teo',
            name: 'Teo',
            role: GroupRole.owner,
            knowsRoles: true,
          ),
          GroupMember(
            id: 'ana',
            name: 'Ana',
            role: GroupRole.read,
            knowsRoles: true,
          ),
        ],
      ),
    );
    await writeGroupMe(f.storage, 'ana');
    // The last words are still in the editor when the role arrives, which
    // hands them over once.
    var held = 'last words';
    f.controller
      ..note = 'notes/b.typ'
      ..source = ''
      ..flushEditor = () {
        if (held.isEmpty || f.controller.noteIsExtension) return;
        f.controller.edit(held);
        held = '';
      };
    // A shared vault asks before it repairs, but not who only reads it.
    expect((await f.controller.loadHealCards(now: now)).cards, hasLength(1));
    await f.controller.reloadGroupRole();
    expect(f.controller.groupReadOnly, isTrue);
    expect((await f.controller.loadHealCards(now: now)).cards, isEmpty);
    expect(await f.storage.readText('notes/b.typ'), contains('last words'));
    expect(await f.controller.healTier1IfDue(now: now, host: 'mac-1'), 0);
    expect(
      await f.controller.mutateNote('notes/a.typ', (text) => '$text more'),
      isFalse,
    );
    expect(await f.storage.readText('notes/a.typ'), before);
  });

  test('failed save keeps a page editable after role changes', () async {
    final f = await _fixture({'notes/a.typ': 'x'});
    addTearDown(f.close);
    await createGroupSpace(
      f.storage,
      const GroupSpace(
        id: 'trip-1',
        name: 'Trip',
        rolesAt: 1,
        members: [
          GroupMember(
            id: 'ana',
            name: 'Ana',
            role: GroupRole.read,
            knowsRoles: true,
          ),
        ],
      ),
    );
    await writeGroupMe(f.storage, 'ana');
    f.controller
      ..note = 'notes'
      ..source = ''
      ..edit('last words');
    await f.controller.reloadGroupRole();
    expect(f.controller.groupReadOnly, isFalse);
    expect(f.controller.dirty, isTrue);
    expect(f.controller.source, 'last words');
  });

  test('typing during the save does not leave a reader a writer', () async {
    final f = await _fixture({'notes/a.typ': 'x'});
    addTearDown(f.close);
    await createGroupSpace(
      f.storage,
      const GroupSpace(
        id: 'trip-1',
        name: 'Trip',
        rolesAt: 1,
        members: [
          GroupMember(
            id: 'ana',
            name: 'Ana',
            role: GroupRole.read,
            knowsRoles: true,
          ),
        ],
      ),
    );
    await writeGroupMe(f.storage, 'ana');
    f.controller
      ..note = 'notes/b.typ'
      ..source = ''
      ..edit('first');
    final role = f.controller.reloadGroupRole();
    while (!await f.storage.exists('notes/b.typ')) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(f.controller.dirty, isTrue, reason: 'the save still runs');
    f.controller.edit('first and last');
    await role;
    expect(f.controller.groupReadOnly, isTrue);
    expect(await f.storage.readText('notes/b.typ'), contains('first and last'));
  });

  test('throttles for 15 minutes, then runs again', () async {
    final f = await _fixture({'notes/a.typ': 'x #tylog.ref-note("")[kept] y'});
    addTearDown(f.close);
    await _claim(f, 'mac-1');
    expect(await f.controller.healTier1IfDue(now: now, host: 'mac-1'), 1);
    expect(
      await f.controller.healTier1IfDue(
        now: now.add(const Duration(minutes: 5)),
        host: 'mac-1',
      ),
      0,
    );
    expect(await _ledger(f), hasLength(1));
    // Something new to repair: it waits for the quarter of an hour.
    await f.storage.writeText('notes/a.typ', 'x #tylog.ref-note("")[more] y');
    await f.controller.refreshIndex(always: true, updateStatus: false);
    for (final (minutes, repaired) in [(10, 0), (16, 1)]) {
      expect(
        await f.controller.healTier1IfDue(
          now: now.add(Duration(minutes: minutes)),
          host: 'mac-1',
        ),
        repaired,
        reason: 'after $minutes minutes',
      );
    }
  });

  test('never applies tier 2 create-page records', () async {
    final f = await _fixture({
      'notes/a.typ': '#tylog.ref-note("Maria Lopes")[Maria]',
    });
    addTearDown(f.close);
    await _claim(f, 'mac-1');
    final before = await f.storage.readText('notes/a.typ');
    expect(await f.controller.healTier1IfDue(now: now, host: 'mac-1'), 0);
    expect(await f.storage.readText('notes/a.typ'), before);
    expect(await f.storage.exists('notes/Maria Lopes.typ'), isFalse);
  });

  test(
    'refuses degraded index, records stale spans, and protects thesis notes',
    () async {
      final degraded = await _fixture({'notes/a.typ': 'plain'});
      addTearDown(degraded.close);
      await _claim(degraded, 'mac-1');
      final index = degraded.controller.index!;
      degraded.controller.index = VaultIndex(
        notesByPath: index.notesByPath,
        backlinksByTarget: index.backlinksByTarget,
        problems: List.generate(
          101,
          (_) => const PkmsProblem(
            code: 'metadata-fallback',
            severity: PkmsSeverity.warning,
            subject: 'notes/a.typ',
            message: 'fallback',
          ),
        ),
      );
      expect(
        await degraded.controller.healTier1IfDue(now: now, host: 'mac-1'),
        0,
      );

      final stale = await _fixture({
        'notes/a.typ': 'x #tylog.ref-note("")[kept] y',
      });
      addTearDown(stale.close);
      await _claim(stale, 'mac-1');
      await stale.storage.writeText('notes/a.typ', 'changed after index');
      expect(await stale.controller.healTier1IfDue(now: now, host: 'mac-1'), 0);
      // detection re-reads the file, so a span that vanished yields no record (stale cards are covered by heal_controller_test)
      expect(await _ledger(stale), isEmpty);
      expect(
        await stale.storage.readText('notes/a.typ'),
        'changed after index',
      );

      final thesis = await _fixture({
        'projects/thesis/t.typ': 'x #tylog.ref-note("")[kept] y',
      });
      addTearDown(thesis.close);
      await _claim(thesis, 'mac-1');
      final before = await thesis.storage.readText('projects/thesis/t.typ');
      expect(
        await thesis.controller.healTier1IfDue(now: now, host: 'mac-1'),
        0,
      );
      expect(await thesis.storage.readText('projects/thesis/t.typ'), before);
    },
  );

  test('does not reapply a record whose ledger status is reverted', () async {
    final f = await _fixture({'notes/a.typ': 'x #tylog.ref-note("")[kept] y'});
    addTearDown(f.close);
    await _claim(f, 'mac-1');
    final records = await detectHeal(
      f.controller.index!,
      f.vault.readText,
      await loadHealLedger(f.storage, now: now),
      now: now,
      device: 'devA',
      redirects: const {},
    );
    expect(records, hasLength(1));
    await appendHealRecords(f.storage, 'devA', [
      records.single.copyWith(status: 'reverted', at: now.toIso8601String()),
    ]);
    expect(await f.controller.healTier1IfDue(now: now, host: 'mac-1'), 0);
    expect((await _ledger(f)).single['status'], 'reverted');
    expect(
      await f.storage.readText('notes/a.typ'),
      contains('#anthorum.ref-note'),
    );
  });

  test('the last run of the app is not hidden by a refused job', () async {
    final f = await _fixture({'notes/a.typ': 'x #tylog.ref-note("")[kept] y'});
    addTearDown(f.close);
    await _claim(f, 'mac-1');
    Future<void> refuse(DateTime at) => writeHealRun(
      f.storage,
      host: 'mac-1',
      now: at,
      refused: 'Anthorum is running',
      by: 'job',
    );
    String stamp(DateTime t) => t.toLocal().toString().substring(0, 16);
    await refuse(now.subtract(const Duration(hours: 1)));
    expect(await f.controller.healTier1IfDue(now: now, host: 'mac-1'), 1);
    final run =
        'Last repair run: ${stamp(now)} by the app, found 1, fixed 1, undone 0';
    expect(await healRunLine(f.storage, now: now), run);
    final later = now.add(const Duration(hours: 1));
    await refuse(later);
    await refuse(later);
    expect(
      await healRunLine(f.storage, now: later),
      '$run. Tried ${stamp(later)} by the background job, '
      'refused: Anthorum is running',
    );
  });

  test('applies through mutateNote when the note is open', () async {
    final f = await _fixture({'notes/a.typ': 'x #tylog.ref-note("")[kept] y'});
    addTearDown(f.close);
    await _claim(f, 'mac-1');
    final source = await f.storage.readText('notes/a.typ');
    f.controller.replaceNote('notes/a.typ', source);
    expect(await f.controller.healTier1IfDue(now: now, host: 'mac-1'), 1);
    expect(f.controller.source, endsWith('x kept y'));
  });

  test('a repair that only the editor holds is not counted as made', () async {
    final f = await _fixture({'notes/a.typ': 'x #tylog.ref-note("")[kept] y'});
    addTearDown(f.close);
    await _claim(f, 'mac-1');
    f.controller.replaceNote(
      'notes/a.typ',
      await f.storage.readText('notes/a.typ'),
    );
    f.storage.refuses = true;
    expect(await f.controller.healTier1IfDue(now: now, host: 'mac-1'), 0);
    expect(f.controller.source, endsWith('x kept y'));
    final run = jsonDecode(
      await f.storage.readText('_system/heal/last-run.json'),
    ) as Map;
    expect(run['applied'], 0);
    f.storage.refuses = false;
    expect(await f.controller.save(syncAfter: false), isTrue);
    expect(await f.storage.readText('notes/a.typ'), endsWith('x kept y'));
  });

  test('why a repair was not written is in the app log', () async {
    final f = await _fixture({'notes/a.typ': 'x #tylog.ref-note("")[kept] y'});
    addTearDown(f.close);
    await _claim(f, 'mac-1');
    final log = _Log(), before = AppLog.instance;
    AppLog.instance = log;
    addTearDown(() => AppLog.instance = before);
    f.storage.refuses = true;
    expect(await f.controller.healTier1IfDue(now: now, host: 'mac-1'), 0);
    expect(log.lines.single, contains('repair a page: FileSystemException'));
  });

  test(
    'refreshIndex does not start a healer task under flutter test',
    () async {
      final f = await _fixture({
        'notes/a.typ': 'x #tylog.ref-note("")[kept] y',
      });
      addTearDown(f.close);
      await _claim(f, 'mac-1');
      await f.controller.refreshIndex(always: true);
      expect(await f.storage.exists('_system/heal/devA.jsonl'), isFalse);
    },
  );

  test('undoes the run when a page it touched gains a problem', () async {
    final f = await _fixture({'notes/a.typ': 'x #tylog.ref-note("")[kept] y'});
    addTearDown(f.close);
    await _claim(f, 'mac-1');
    // The scan here has no Typst, so every page carries metadata-fallback.
    // Hiding it from the index the run starts from makes the fixed page look
    // as if it stopped compiling after the fix.
    f.controller.index!.problems.removeWhere(
      (p) => p.code == 'metadata-fallback',
    );
    final before = await f.storage.readText('notes/a.typ');
    expect(await f.controller.healTier1IfDue(now: now, host: 'mac-1'), 0);
    expect(await f.storage.readText('notes/a.typ'), before);
    final statuses = (await _ledger(f)).map((l) => l['status']).toList();
    expect(statuses, ['applied', 'reverted']);
  });

  group('phone', () {
    const page = 'daily/2026-11-30.typ';
    Future<int> heal(_Fixture f, String phone, DateTime at) {
      f.controller.deviceId = phone;
      f.controller.deviceName = 'Phone $phone';
      return f.controller.healTier1IfDue(now: at, phone: true, host: phone);
    }

    test('a fresh vault gets an automatic fix with undo', () async {
      final f = await _fixture({page: '## Plan\n* milk'});
      addTearDown(f.close);
      // First it takes the job, and waits for a choice that sync may bring.
      expect(await heal(f, 'p1', now), 0);
      expect((await readHealerClaim(f.storage))!.name, 'Phone p1');
      final later = now.add(const Duration(minutes: 11));
      expect(await heal(f, 'p1', later), 2);
      expect(await f.storage.readText(page), endsWith('== Plan\n- milk'));
      final recent = (await f.controller.loadHealCards(now: later)).recent;
      expect(recent.map((r) => r.detector).toSet(), {
        'markdown-heading',
        'star-bullet',
      });
      for (final record in recent) {
        expect(
          await f.controller.undoHealFix(record, now: later),
          HealOutcome.done,
        );
      }
      expect(await f.storage.readText(page), endsWith('## Plan\n* milk'));
      // What was undone stays undone.
      expect(await heal(f, 'p1', later.add(const Duration(minutes: 20))), 0);
    });

    test('two devices never fix the same thing', () async {
      final f = await _fixture({page: '## Plan'});
      addTearDown(f.close);
      final later = now.add(const Duration(minutes: 11));
      await heal(f, 'p1', now);
      expect(await heal(f, 'p2', later), 0, reason: 'p1 has the job');
      // The owner's choice of a computer ends the phone's own claim.
      await claimHealer(f.storage, host: 'mac-1', now: later);
      expect(await heal(f, 'p1', later), 0);
      expect(await f.controller.healTier1IfDue(now: later, host: 'mac-1'), 1);
    });

    test('does nothing while repairs are off', () async {
      final f = await _fixture({page: '## Plan'});
      addTearDown(f.close);
      await claimHealer(f.storage, host: 'p1', now: now, off: true);
      final later = now.add(const Duration(days: 30));
      expect(await heal(f, 'p1', later), 0);
      expect(await f.storage.exists(autoHealerPath), isFalse);
    });

    test('leaves checks of the whole vault and the open page alone', () async {
      final f = await _fixture({
        page: '## Plan',
        'notes/a.typ': '#tylog.ref-note("B")[x]',
        'notes/b.typ': 'x',
      });
      addTearDown(f.close);
      await claimHealer(f.storage, host: 'p1', now: now);
      f.controller.replaceNote(page, await f.storage.readText(page));
      expect(await heal(f, 'p1', now), 0);
    });
  });

  test('asks first where other people write (SL.11)', () async {
    const page = 'daily/2026-11-30.typ';
    final f = await _fixture({page: '## Plan'});
    addTearDown(f.close);
    await _claim(f, 'mac-1');
    await f.storage.writeText(groupSpacePath, '{}');
    expect(await f.controller.healTier1IfDue(now: now, host: 'mac-1'), 0);
    expect(await f.storage.readText(page), endsWith('## Plan'));
    // `## Plan` doesn't compile either: with Typst that is a card of its own.
    final card = (await f.controller.loadHealCards(now: now)).cards
        .singleWhere((c) => c.record.detector == 'markdown-heading');
    expect(await f.controller.acceptHealCard(card, now: now), HealOutcome.done);
    expect(await f.storage.readText(page), endsWith('== Plan'));
  });

  test(
    'three rejected cards stop the check, turning it on brings it back',
    () async {
      final f = await _fixture({
        for (var i = 1; i <= 5; i++) 'daily/2026-11-0$i.typ': '- [ ] call $i',
      });
      addTearDown(f.close);
      var cards = (await f.controller.loadHealCards(now: now)).cards;
      expect(cards, hasLength(5));
      for (final (i, card) in cards.take(3).indexed) {
        await f.controller.declineHealCards([
          card,
        ], now: now.add(Duration(seconds: i)));
      }
      expect((await f.controller.loadHealCards(now: now)).cards, isEmpty);
      await resumeHealCheck(
        f.storage,
        'markdown-task',
        device: 'devA',
        now: now.add(const Duration(minutes: 1)),
      );
      cards = (await f.controller.loadHealCards(now: now)).cards;
      expect(cards, hasLength(2));
    },
  );

  test('one yes repairs all places, one no is one answer (SIM.12)', () async {
    const day = 'daily/2026-11-0';
    // Two repairs of one page: the first one moves the second.
    final f = await _fixture({
      '${day}1.typ': '#let p = ("import_format": "logseq")\n\\- a\n+ b\n\\- c',
      for (var i = 2; i <= 5; i++) '$day$i.typ': '- [ ] call $i',
    });
    addTearDown(f.close);
    var cards = (await f.controller.loadHealCards(now: now)).cards;
    List<HealCard> of(String what) => [
      for (final card in cards)
        if (card.record.detector.endsWith(what)) card,
    ];
    expect(of('bullet'), hasLength(2));
    expect(
      await f.controller.acceptHealCards(of('bullet'), now: now),
      HealOutcome.done,
    );
    expect(
      await f.storage.readText('${day}1.typ'),
      endsWith('\n- a\n- b\n- c'),
    );
    // Not the third no in a row, so the check goes on.
    await f.controller.declineHealCards(of('task').take(3).toList(), now: now);
    cards = (await f.controller.loadHealCards(now: now)).cards;
    expect(of('task'), hasLength(1));
  });
}
