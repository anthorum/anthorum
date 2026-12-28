import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show emptyDailyTemplate, loadProgramTexts, programWritesDir;

import 'package:anthorum/write_turns.dart';

import '../support/memory_vault.dart';
import '../support/scan_inspector.dart';

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('condition was not met in time');
    }
    await Future.delayed(const Duration(milliseconds: 5));
  }
}

/// Brings [text] as a sync does, right after the app saw that [path] is free.
class _SyncedVault extends MemoryVault {
  String? path;
  String text = '';

  @override
  Future<void> createDirectory(String folder) async {
    await super.createDirectory(folder);
    final arrives = path;
    if (arrives == null || !arrives.startsWith('$folder/')) return;
    path = null;
    await inWriteTurn(this, arrives, () => super.writeText(arrives, text));
  }
}

const _openPath = 'notes/open.typ';
const _closedPath = 'notes/closed.typ';

Future<WorkspaceController> _openFixture(MemoryVault storage) async {
  final controller = WorkspaceController(
    taskScheduler: TaskScheduler(),
    inspector: ScanInspector(),
    reconcileTasks: (_) async {},
  );
  addTearDown(controller.dispose);
  await controller.openVault(
    const VaultEntry(id: 'deleted-note', name: 'Fake', path: '/fake'),
    storage: storage,
  );
  await _waitUntil(() => controller.index != null && !controller.indexing);
  await storage.writeText(
    _openPath,
    '#show: tylog.note.with(id: "open", title: "Open")\nOpen body',
  );
  await storage.writeText(
    _closedPath,
    '#show: tylog.note.with(id: "closed", title: "Closed")\nClosed body',
  );
  await controller.refreshIndex(always: true);
  controller.replaceNote(_openPath, await storage.readText(_openPath));
  expect(controller.index!.notesByPath, contains(_openPath));
  expect(controller.index!.notesByPath, contains(_closedPath));
  expect(controller.note, isNot(_closedPath));
  storage.writes.clear();
  return controller;
}

final _deletedNote = throwsA(
  isA<NoteDeletedException>().having(
    (error) => error.toString(),
    'message',
    'this page was deleted',
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'mutating an externally deleted note removes it from the index',
    () async {
      final storage = MemoryVault();
      final controller = await _openFixture(storage);
      await storage.delete(_closedPath);

      await expectLater(
        controller.mutateNote(_closedPath, (source) => '$source x'),
        _deletedNote,
      );
      expect(await storage.exists(_closedPath), isFalse);
      expect(storage.writes, isNot(contains(_closedPath)));
      await _waitUntil(
        () => !controller.index!.notesByPath.containsKey(_closedPath),
      );
      expect(controller.index!.notesByPath, contains(_openPath));
    },
  );

  test(
    'only a page that something else than a person wrote is marked for sync, '
    'and never the open one',
    () async {
      final storage = MemoryVault();
      final controller = await _openFixture(storage);
      final before = await storage.readText(_closedPath);
      await controller.mutateNote(_closedPath, (source) => '$source typed');
      expect(await storage.exists(programWritesDir), isFalse);

      final typed = await storage.readText(_closedPath);
      await controller.mutateNote(
        _closedPath,
        (source) => '$source repaired',
        program: 'repair',
      );
      final after = await storage.readText(_closedPath);
      String sha(String text) => sha256.convert(utf8.encode(text)).toString();
      Future<DateTime?> marked(String from) async => (await loadProgramTexts(
        storage,
        _closedPath,
        base: sha(from),
        since: DateTime.now().subtract(const Duration(days: 1)),
      )).writtenAt(sha(after));
      expect(await marked(typed), isNotNull);
      // What was typed before it is not the program's.
      expect(await marked(before), isNull);

      final open = await storage.readText(_openPath);
      await controller.mutateNote(
        _openPath,
        (source) => '$source repaired',
        program: 'repair',
      );
      expect(
        (await loadProgramTexts(
          storage,
          _openPath,
          base: sha(open),
          since: DateTime.now().subtract(const Duration(days: 1)),
        )).writtenAt(sha(await storage.readText(_openPath))),
        isNull,
      );
    },
  );

  test('a first line on a day without a page starts its page', () async {
    final storage = MemoryVault();
    final controller = await _openFixture(storage);
    final day = await controller.ensureTodayNote(DateTime(2027, 3, 19));
    expect(await storage.exists(day), isFalse);

    expect(
      await controller.mutateNote(day, (source) => '$source\n- Concert\n'),
      isTrue,
    );
    final written = await storage.readText(day);
    expect(written, startsWith(emptyDailyTemplate(day)!));
    expect(written, endsWith('- Concert\n'));
    await _waitUntil(() => controller.index!.notesByPath.containsKey(day));
  });

  test(
    'a day page that sync brings at the first line keeps its text',
    () async {
      final storage = _SyncedVault();
      final controller = await _openFixture(storage);
      final day = await controller.ensureTodayNote(DateTime(2027, 3, 21));
      storage
        ..path = day
        ..text = '${emptyDailyTemplate(day)!}\n- From the phone\n';

      expect(
        await controller.mutateNote(day, (source) => '$source- Concert\n'),
        isTrue,
      );
      final written = await storage.readText(day);
      expect(written, contains('- From the phone\n'));
      expect(written, endsWith('- Concert\n'));
    },
  );

  test('a new page that sync brings at the same moment stays', () async {
    final storage = _SyncedVault();
    final controller = await _openFixture(storage);
    storage
      ..path = 'notes/River.typ'
      ..text = '#show: tylog.note.with(id: "river", title: "River")\nBanks';

    expect(await controller.createPage('River'), 'notes/River.typ');
    expect(await storage.readText('notes/River.typ'), contains('Banks'));
  });

  test('a change that finds nothing on a day without a page fails', () async {
    final storage = MemoryVault();
    final controller = await _openFixture(storage);
    final day = await controller.ensureTodayNote(DateTime(2027, 3, 20));

    await expectLater(
      controller.mutateNote(day, (source) => source),
      _deletedNote,
    );
    expect(await storage.exists(day), isFalse);
  });

  test('mutation queued after deletion reports the note was deleted', () async {
    final storage = MemoryVault();
    final controller = await _openFixture(storage);

    final deletion = controller.deleteNote(_closedPath);
    final mutation = controller.mutateNote(
      _closedPath,
      (source) => '$source x',
    );
    final exception = expectLater(mutation, _deletedNote);
    expect(await deletion, isTrue);
    await exception;
    expect(await storage.exists(_closedPath), isFalse);
    expect(storage.writes, isNot(contains(_closedPath)));
  });
}
