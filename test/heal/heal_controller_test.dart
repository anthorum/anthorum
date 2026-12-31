import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum/widgets/heal_cards.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

class _Fixture {
  _Fixture(this.root, this.storage, this.vault, this.controller);
  final Directory root;
  final _RefusingStorage storage;
  final Vault vault;
  final WorkspaceController controller;
  Future<void> close() async {
    controller.dispose();
    await deleteTempDir(root);
  }
}

class _RefusingStorage extends LocalVaultStorage {
  _RefusingStorage(super.root);
  bool refuse = false;

  @override
  Future<void> writeBytes(String path, List<int> bytes) =>
      refuse && path == 'notes/a.typ'
      ? Future.error(const FileSystemException('disk full'))
      : super.writeBytes(path, bytes);

  @override
  Future<void> writeText(String path, String text) =>
      writeBytes(path, utf8.encode(text));
}

Future<_Fixture> _fixture(Map<String, String> notes) async {
  final root = await Directory.systemTemp.createTemp('heal-controller-');
  final storage = _RefusingStorage(root);
  final vault = Vault.withStorage(storage);
  await vault.ensureCreated();
  for (final entry in notes.entries) {
    await storage.createDirectory(
      entry.key.substring(0, entry.key.lastIndexOf('/')),
    );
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
  )..vault = vault;
  controller.deviceId = 'devA';
  controller.index = await scanVaultStorage(storage);
  return _Fixture(root, storage, vault, controller);
}

Future<HealCard> _oneCard(_Fixture f, {DateTime? now}) async =>
    (await f.controller.loadHealCards(now: now)).cards.single;

HealRecord _record(String status, DateTime at, {String id = 'x'}) => HealRecord(
  id: id,
  detector: 'journal-date',
  tier: 1,
  status: status,
  at: at.toIso8601String(),
  device: 'devA',
  subject: 'notes/a.typ',
  edits: const [
    HealEdit(path: 'notes/a.typ', start: 0, before: 'old', after: 'new'),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.utc(2026, 11, 30, 12);

  test('missing page becomes a tier 2 create-page card', () async {
    final f = await _fixture({
      'notes/a.typ': '#tylog.ref-note("Maria Lopes")[Maria]',
    });
    addTearDown(f.close);
    final result = await f.controller.loadHealCards(now: now);
    expect(result.refused, isNull);
    expect(result.recent, isEmpty);
    expect(result.cards, hasLength(1));
    expect(result.cards.single.record.detector, 'create-page');
    expect(result.cards.single.record.tier, 2);
    expect(result.cards.single.before, isEmpty);
    expect(result.cards.single.after, isNotEmpty);
  });

  test(
    'suffix id link becomes a drop-link card with the call preview',
    () async {
      final f = await _fixture({
        'notes/abc.typ': 'Page',
        'notes/a.typ': 'see #tylog.ref-note("abc-2")[the post] end',
      });
      addTearDown(f.close);
      final card = await _oneCard(f, now: now);
      expect(card.record.detector, 'drop-link');
      expect(card.before, contains('#anthorum.ref-note("abc-2")[the post]'));
      expect(card.after, contains('the post'));
    },
  );

  test('accept applies once and records accepted', () async {
    final f = await _fixture({
      'notes/abc.typ': 'Page',
      'notes/a.typ': 'see #tylog.ref-note("abc-2")[the post] end',
    });
    addTearDown(f.close);
    final card = await _oneCard(f, now: now);
    expect(await f.controller.acceptHealCard(card, now: now), HealOutcome.done);
    expect(
      await f.storage.readText('notes/a.typ'),
      endsWith('see the post end'),
    );
    final lines = (await f.storage.readText(
      '_system/heal/devA.jsonl',
    )).trim().split('\n');
    expect(jsonDecode(lines.single)['status'], 'accepted');
    expect((await f.controller.loadHealCards(now: now)).cards, isEmpty);
  });

  test('undo restores the text; missing span cannot be undone', () async {
    final f = await _fixture({
      'notes/abc.typ': 'Page',
      'notes/a.typ': 'see #tylog.ref-note("abc-2")[the post] end',
    });
    addTearDown(f.close);
    final card = await _oneCard(f, now: now);
    final original = await f.storage.readText('notes/a.typ');
    await f.controller.acceptHealCard(card, now: now);
    final accepted = parseHealLog(
      await f.storage.readText('_system/heal/devA.jsonl'),
    ).single;
    expect(
      await f.controller.undoHealFix(
        accepted,
        now: now.add(const Duration(minutes: 1)),
      ),
      HealOutcome.done,
    );
    expect(await f.storage.readText('notes/a.typ'), original);
    expect(
      parseHealLog(
        await f.storage.readText('_system/heal/devA.jsonl'),
      ).last.status,
      'reverted',
    );
    await f.storage.writeText('notes/a.typ', 'edited away');
    final count = parseHealLog(
      await f.storage.readText('_system/heal/devA.jsonl'),
    ).length;
    expect(
      await f.controller.undoHealFix(accepted, now: now),
      HealOutcome.cannotUndo,
    );
    expect(
      parseHealLog(await f.storage.readText('_system/heal/devA.jsonl')),
      hasLength(count),
    );
  });

  test(
    'accepting create-page writes page source but leaves broken link',
    () async {
      const source = '#anthorum.ref-note("Maria Lopes")[Maria]';
      final f = await _fixture({'notes/a.typ': source});
      addTearDown(f.close);
      final card = await _oneCard(f, now: now);
      expect(
        await f.controller.acceptHealCard(card, now: now),
        HealOutcome.done,
      );
      expect(await f.storage.exists('notes/Maria Lopes.typ'), isTrue);
      expect(await f.storage.readText('notes/a.typ'), contains(source));
      expect(
        parseHealLog(
          await f.storage.readText('_system/heal/devA.jsonl'),
        ).single.status,
        'accepted',
      );
    },
  );

  test('decline is permanent and later expires after seven days', () async {
    final rejected = await _fixture({
      'notes/a.typ': '#tylog.ref-note("Maria Lopes")[Maria]',
    });
    addTearDown(rejected.close);
    final card = await _oneCard(rejected, now: now);
    await rejected.controller.declineHealCards([card], now: now);
    expect(
      parseHealLog(
        await rejected.storage.readText('_system/heal/devA.jsonl'),
      ).single.status,
      'rejected',
    );
    expect(
      (await rejected.controller.loadHealCards(
        now: now.add(const Duration(days: 30)),
      )).cards,
      isEmpty,
    );

    final ignored = await _fixture({
      'notes/a.typ': '#tylog.ref-note("Maria Lopes")[Maria]',
    });
    addTearDown(ignored.close);
    final laterCard = await _oneCard(ignored, now: now);
    await ignored.controller.laterHealCards([laterCard], now: now);
    expect(
      parseHealLog(
        await ignored.storage.readText('_system/heal/devA.jsonl'),
      ).single.status,
      'ignored',
    );
    expect((await ignored.controller.loadHealCards(now: now)).cards, isEmpty);
    expect(
      (await ignored.controller.loadHealCards(
        now: now.add(const Duration(days: 8)),
      )).cards,
      hasLength(1),
    );
  });

  test('stale card records outdated without changing the note', () async {
    final f = await _fixture({
      'notes/abc.typ': 'Page',
      'notes/a.typ': 'see #tylog.ref-note("abc-2")[the post] end',
    });
    addTearDown(f.close);
    final card = await _oneCard(f, now: now);
    await f.storage.writeText('notes/a.typ', 'span removed');
    expect(
      await f.controller.acceptHealCard(card, now: now),
      HealOutcome.outdated,
    );
    expect(await f.storage.readText('notes/a.typ'), 'span removed');
    expect(
      parseHealLog(
        await f.storage.readText('_system/heal/devA.jsonl'),
      ).single.status,
      'outdated',
    );
  });

  test(
    'recent includes only newest applied records from the last 30 days',
    () async {
      final f = await _fixture({'notes/a.typ': 'plain'});
      addTearDown(f.close);
      await appendHealRecords(f.storage, 'devA', [
        _record('applied', now.subtract(const Duration(days: 1)), id: 'newest'),
        _record('applied', now.subtract(const Duration(days: 2)), id: 'recent'),
        _record('applied', now.subtract(const Duration(days: 40)), id: 'old'),
        _record(
          'reverted',
          now.subtract(const Duration(days: 1)),
          id: 'reverted',
        ),
        _record(
          'applied',
          now.subtract(const Duration(days: 3)),
          id: 'accepted',
        ).copyWith(status: 'accepted'),
      ]);
      final result = await f.controller.loadHealCards(now: now);
      expect(result.recent.map((r) => r.id).toList(), ['newest', 'recent']);
    },
  );

  test('degraded index refuses cards with count only', () async {
    final f = await _fixture({'notes/a.typ': 'plain'});
    addTearDown(f.close);
    final index = f.controller.index!;
    f.controller.index = VaultIndex(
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
    final result = await f.controller.loadHealCards(now: now);
    expect(result.refused, '101 metadata-fallback problems');
    expect(result.cards, isEmpty);
  });

  test('thesis project links are protected', () async {
    final f = await _fixture({
      'projects/thesis/t.typ': '#tylog.ref-note("abc-2")[the post]',
    });
    addTearDown(f.close);
    final before = await f.storage.readText('projects/thesis/t.typ');
    expect((await f.controller.loadHealCards(now: now)).cards, isEmpty);
    expect(await f.storage.readText('projects/thesis/t.typ'), before);
  });

  test('accept mutates an open note buffer', () async {
    final f = await _fixture({
      'notes/abc.typ': 'Page',
      'notes/a.typ': 'see #tylog.ref-note("abc-2")[the post] end',
    });
    addTearDown(f.close);
    final card = await _oneCard(f, now: now);
    f.controller.replaceNote(
      'notes/a.typ',
      await f.storage.readText('notes/a.typ'),
    );
    f.controller.edit('see #anthorum.ref-note("abc-2")[the post] end');
    expect(await f.controller.acceptHealCard(card, now: now), HealOutcome.done);
    expect(f.controller.source, endsWith('see the post end'));
  });

  test('a repair of the open page counts as made when its save is refused, '
      'and Undo too', () async {
    final f = await _fixture({
      'notes/abc.typ': 'Page',
      'notes/a.typ': 'see #tylog.ref-note("abc-2")[the post] end',
    });
    addTearDown(f.close);
    final card = await _oneCard(f, now: now);
    final original = await f.storage.readText('notes/a.typ');
    f.controller.replaceNote('notes/a.typ', original);
    f.storage.refuse = true;
    Future<HealRecord> last() async =>
        parseHealLog(await f.storage.readText('_system/heal/devA.jsonl')).last;

    expect(await f.controller.acceptHealCard(card, now: now), HealOutcome.done);
    expect(f.controller.source, endsWith('see the post end'));
    expect(f.controller.dirty, isTrue);
    expect(await f.storage.readText('notes/a.typ'), original);
    final accepted = await last();
    expect(accepted.status, 'accepted');

    f.controller.edit('${f.controller.source}\n\nTyped');
    expect(
      await f.controller.undoHealFix(accepted, now: now),
      HealOutcome.done,
    );
    expect((await last()).status, 'reverted');
    expect(f.controller.source, contains('ref-note("abc-2")'));
    expect(f.controller.source, endsWith('Typed'));

    f.storage.refuse = false;
    expect(await f.controller.save(), isTrue);
    expect(await f.storage.readText('notes/a.typ'), f.controller.source);
  });
}
