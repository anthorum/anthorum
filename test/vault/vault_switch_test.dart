import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/write_turns.dart';
import 'package:anthorum/app_mobile/paper_page.dart';
import 'package:anthorum_ui/error_text.dart' show OtherVaultOpen;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/unsaved_text.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/graph.dart';

import '../support/temp_dir.dart';

/// Opens vaults as the app does: with the vault worker.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AnthorumDatabase database;
  late WorkspaceController controller;

  setUp(() {
    database = AnthorumDatabase(NativeDatabase.memory());
    controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
      database: Future.value(database),
      fetchFeed: (_) async => '',
    );
  });
  tearDown(() async {
    await controller.shutdown();
    controller.dispose();
    await database.close();
  });

  Future<VaultEntry> vault(String name) async {
    final root = await Directory.systemTemp.createTemp('anthorum-switch-');
    addTearDown(() => deleteTempDir(root));
    return VaultEntry(id: name, name: name, path: root.path);
  }

  Future<void> until(bool Function() done, String what) async {
    final clock = Stopwatch()..start();
    while (!done()) {
      if (clock.elapsed > const Duration(seconds: 20)) fail('No $what');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<void> opened(VaultEntry entry) async {
    await controller.openVault(entry);
    await until(() => controller.index != null, 'index: ${controller.status}');
    await controller.refreshIndex(always: true);
  }

  test('a PDF cannot create a page in another vault', () async {
    await opened(await vault('one'));
    final original = controller.vault!;
    await opened(await vault('two'));
    await expectLater(
      createPaperPage(controller, original, 'files/example.pdf'),
      throwsA(isA<OtherVaultOpen>()),
    );
  });

  test('typing keeps the hourly calendar refresh; closing ends it', () async {
    await opened(await vault('one'));
    expect(controller.feedsRefreshHourly, isTrue);
    controller.edit('${controller.source}\nTyped');
    expect(controller.feedsRefreshHourly, isTrue);
    await controller.save();
    controller.close('Closed');
    expect(controller.feedsRefreshHourly, isFalse);
  });

  test('a worker that died is replaced by the next scan', () async {
    final entry = await vault('one');
    await opened(entry);
    final first = controller.worker!;
    await first.kill();
    await File(
      '${entry.path}/notes/after.typ',
    ).writeAsString('= Written after the crash\n');
    await controller.refreshIndex(always: true);
    expect(controller.worker, isNot(same(first)));
    expect(controller.index!.notesByPath, contains('notes/after.typ'));
    expect(controller.status, isNot(contains('failed')));
  });

  test('a search and a scan after a crash share one new worker', () async {
    await opened(await vault('one'));
    await controller.worker!.kill();
    await Future.wait([
      controller.searchNotes('anything'),
      controller.refreshIndex(always: true),
    ]);
    expect(controller.worker!.stopped, isFalse);
    expect(controller.status, isNot(contains('failed')));
  });

  test('what is typed while another vault opens stays in its own', () async {
    final kept = await Directory.systemTemp.createTemp('anthorum-kept-');
    addTearDown(() => deleteTempDir(kept));
    controller.unsavedStore = UnsavedTextStore(kept);
    final first = await vault('one');
    final second = await vault('two');
    await opened(first);
    final today = controller.note!;
    final slow = _SlowStorage(Directory(second.path));
    final switching = controller.openVault(second, storage: slow);
    await until(() => slow.looking, 'look at the second vault');
    controller.edit('${controller.source}\nTyped at the last moment');
    slow.look.complete();
    await until(() => slow.reading, 'read of the second vault');
    // The old page is gone from the screen, and no page takes text yet.
    expect(controller.note, isNull);
    controller.edit('Too late');
    expect(controller.dirty, isFalse);
    slow.read.complete();
    await switching;
    expect(controller.note, today);
    expect(controller.source, isNot(contains('Typed')));
    expect(controller.source, isNot(contains('Too late')));
    expect(
      File('${first.path}/$today').readAsStringSync(),
      contains('Typed at the last moment'),
    );
  });

  test('what is typed while a vault fails to open is kept', () async {
    final kept = await Directory.systemTemp.createTemp('anthorum-kept-');
    addTearDown(() => deleteTempDir(kept));
    controller.unsavedStore = UnsavedTextStore(kept);
    final first = await vault('one');
    final second = await vault('two');
    await opened(first);
    final today = controller.note!;
    final slow = _SlowStorage(Directory(second.path));
    final switching = controller.openVault(second, storage: slow);
    await until(() => slow.looking, 'look at the second vault');
    controller.edit('${controller.source}\nTyped before it failed');
    slow
      ..gone = true
      ..look.complete();
    await switching;
    expect(controller.vault, isNull);
    expect(
      File('${first.path}/$today').readAsStringSync(),
      contains('Typed before it failed'),
    );
  });

  test('text that nothing takes keeps its page open', () async {
    final kept = await Directory.systemTemp.createTemp('anthorum-kept-');
    addTearDown(() => deleteTempDir(kept));
    // A file where the folder should be: nothing can be kept.
    final blocked = File('${kept.path}/blocked')..writeAsStringSync('');
    controller.unsavedStore = UnsavedTextStore(Directory(blocked.path));
    final first = await vault('one');
    final storage = _SlowStorage(Directory(first.path))
      ..look.complete()
      ..read.complete();
    await controller.openVault(first, storage: storage);
    storage.full = true;
    controller.edit('${controller.source}\nNowhere to go');
    await controller.openVault(await vault('two'));
    expect(controller.entry!.id, 'one');
    expect(controller.source, contains('Nowhere to go'));
    expect(controller.dirty, isTrue);
    storage.full = false;
    expect(await controller.save(syncAfter: false), isTrue);
  });

  test('an old write that hangs does not land on newer text', () async {
    final kept = await Directory.systemTemp.createTemp('anthorum-kept-');
    addTearDown(() => deleteTempDir(kept));
    controller
      ..unsavedStore = UnsavedTextStore(kept)
      ..leavingSaveLimit = const Duration(milliseconds: 100);
    final first = await vault('one');
    final slow = _SlowStorage(Directory(first.path))
      ..look.complete()
      ..read.complete();
    await controller.openVault(first, storage: slow);
    final today = File('${first.path}/${controller.note!}');
    slow.holdDays = true;
    controller.edit('${controller.source}\nOlder');
    unawaited(controller.save(syncAfter: false));
    await until(() => slow.writing, 'write');
    controller.edit('${controller.source} and newer');
    // The person hears of it, and the text is kept meanwhile.
    expect(await controller.save(syncAfter: false), isFalse);
    expect(controller.saveUnanswered, isTrue);
    expect(controller.status, contains('took too long'));
    expect(kept.listSync(), hasLength(1));
    await controller.openVault(await vault('two'));
    // Back while it still hangs: the kept text waits.
    await controller.openVault(first);
    expect(kept.listSync(), hasLength(1));
    slow.write.complete();
    // The folder answers from here; a busy machine may take longer than the limit above.
    controller.leavingSaveLimit = const Duration(seconds: 10);
    await until(
      () => today.existsSync() && today.readAsStringSync().contains('Older'),
      'old write',
    );
    await controller.openVault(await vault('two'));
    await controller.openVault(first);
    expect(controller.source, contains('Older and newer'));
    expect(kept.listSync(), isEmpty);
  });

  test(
    'what is added to the open page counts as added on a slow disk',
    () async {
      final first = await vault('one');
      final storage = _SlowStorage(Directory(first.path))
        ..look.complete()
        ..read.complete();
      await controller.openVault(first, storage: storage);
      storage.full = true;
      expect(
        await controller.addToNote(
          controller.note!,
          't-1',
          (source) => '$source\nt-1',
        ),
        isTrue,
      );
      expect(controller.status, startsWith('Save failed'));
      expect(
        await controller
            .addToNote('notes/x.typ', 't-2', (source) => 't-2')
            .then((added) => added, onError: (_) => false),
        isFalse,
      );
      storage.full = false;
      expect(await controller.save(syncAfter: false), isTrue);
    },
  );

  test('two texts kept of one page are both there in the end', () async {
    final kept = await Directory.systemTemp.createTemp('anthorum-kept-');
    addTearDown(() => deleteTempDir(kept));
    controller
      ..unsavedStore = UnsavedTextStore(kept)
      ..leavingSaveLimit = const Duration(milliseconds: 100);
    final first = await vault('one');
    final slow = _SlowStorage(Directory(first.path))
      ..look.complete()
      ..read.complete();
    await controller.openVault(first, storage: slow);
    final today = controller.note!;
    final before = controller.source;
    slow.holdDays = true;
    controller.edit('$before\nThe first text');
    await controller.openVault(await vault('two'));
    // The page is the old one here, and is typed on as it is.
    await controller.openVault(first);
    expect(controller.source, isNot(contains('The first text')));
    controller.edit('$before\nThe second text');
    await controller.openVault(await vault('two'));
    expect(kept.listSync(), hasLength(2));
    slow.write.complete();
    await until(
      () => File('${first.path}/$today').existsSync(),
      'write of the first text',
    );
    await controller.openVault(first);
    expect(controller.source, contains('The first text'));
    final conflict = controller.syncConflicts.single;
    expect(
      File('${first.path}/${conflict.remoteSnapshot}').readAsStringSync(),
      contains('The second text'),
    );
    expect(kept.listSync(), isEmpty);
  });

  test('a page opened while its kept text comes back has that text', () async {
    final kept = await Directory.systemTemp.createTemp('anthorum-kept-');
    addTearDown(() => deleteTempDir(kept));
    final store = UnsavedTextStore(kept);
    controller.unsavedStore = store;
    final entry = await vault('one');
    await opened(entry);
    final page = File('${entry.path}/notes/a.typ');
    await page.create(recursive: true);
    await page.writeAsString('= A\n\nOld\n');
    store.keep('one', (
      path: 'notes/a.typ',
      text: '= A\n\nOld and the last words\n',
      known: ['= A\n\nOld\n'],
    ));
    final slow = _SlowStorage(Directory(entry.path))
      ..look.complete()
      ..read.complete();
    final opening = controller.openVault(entry, storage: slow);
    await until(() => slow.writing, 'write of the kept text');
    final read = controller.readNoteSnapshot('notes/a.typ');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    slow.write.complete();
    expect((await read).source, contains('the last words'));
    await opening;
    expect(page.readAsStringSync(), contains('the last words'));
  });

  test('a folder that does not answer does not hold back the next', () async {
    final kept = await Directory.systemTemp.createTemp('anthorum-kept-');
    addTearDown(() => deleteTempDir(kept));
    controller
      ..unsavedStore = UnsavedTextStore(kept)
      ..leavingSaveLimit = const Duration(milliseconds: 100);
    final first = await vault('one');
    final second = await vault('two');
    final slow = _SlowStorage(Directory(first.path))
      ..look.complete()
      ..read.complete();
    await controller.openVault(first, storage: slow);
    slow.holdDays = true;
    controller.edit('${controller.source}\nThe last words');
    await controller.openVault(second);
    expect(controller.entry!.id, 'two');
    expect(controller.source, isNot(contains('The last words')));
    expect(
      kept.listSync().whereType<File>().single.readAsStringSync(),
      contains('The last words'),
    );
    // Nor a page of the same name in it.
    // This folder answers; a busy machine may take longer than the limit above.
    controller.leavingSaveLimit = const Duration(seconds: 10);
    controller.edit('${controller.source}\nIn the second');
    expect(await controller.save(syncAfter: false), isTrue);
    expect(kept.listSync(), hasLength(1));
    // The write goes on, and ends before its folder is deleted here. It says
    // that another vault is open by then.
    slow.write.complete();
    await expectLater(controller.shutdown(), throwsStateError);
    expect(
      Directory(
        '${first.path}/daily',
      ).listSync(recursive: true).whereType<File>().single.readAsStringSync(),
      contains('The last words'),
    );
  });

  test('a save with nothing typed leaves what another program wrote', () async {
    final first = await vault('one');
    await opened(first);
    controller.edit('${controller.source}\nMine');
    expect(await controller.save(syncAfter: false), isTrue);
    final page = File('${first.path}/${controller.note!}');
    final theirs = '${page.readAsStringSync()}\nTheirs\n';
    page.writeAsStringSync(theirs);
    expect(await controller.save(syncAfter: false), isTrue);
    expect(page.readAsStringSync(), theirs);
    expect(controller.dirty, isFalse);
  });

  test('a vault opens while a sync of its last opening still writes', () async {
    final kept = await Directory.systemTemp.createTemp('anthorum-kept-');
    addTearDown(() => deleteTempDir(kept));
    controller.unsavedStore = UnsavedTextStore(kept);
    final first = await vault('one');
    await opened(first);
    controller.edit('${controller.source}\nStart');
    expect(await controller.save(syncAfter: false), isTrue);
    // Only from here: the save above may take longer on a busy machine.
    controller.leavingSaveLimit = const Duration(milliseconds: 100);
    final path = controller.note!;
    final page = File('${first.path}/$path');
    final before = page.readAsStringSync();
    UnsavedTextStore(
      kept,
    ).keep('one', (path: path, text: '$before\nKept\n', known: [before]));
    // A sync of this opening hangs in the folder.
    final folder = Completer<void>();
    final storage = controller.vault!.storage;
    final late = inWriteTurn(storage, path, () async {
      await folder.future;
      await storage.writeText(path, '$before\nFrom the sync\n');
    });
    await controller.openVault(await vault('two'));
    await controller.openVault(first).timeout(const Duration(seconds: 20));
    expect(controller.entry!.id, 'one');
    controller
      ..leavingSaveLimit = const Duration(seconds: 10)
      ..edit('${controller.source}\nTyped after');
    unawaited(controller.save(syncAfter: false));
    folder.complete();
    await late;
    await until(() => !controller.dirty, 'save');
    // Each text is in the page or beside it, as the other side of a conflict.
    final all = [
      page.readAsStringSync(),
      for (final item in Directory(
        '${first.path}/.anthorum/conflicts',
      ).listSync(recursive: true))
        if (item is File) item.readAsStringSync(),
    ].join();
    for (final line in ['From the sync', 'Kept', 'Typed after']) {
      expect(all, contains(line));
    }
  });

  test('a page that opens does not take a word the keyboard holds', () async {
    final first = await vault('one');
    await opened(first);
    final today = controller.note!;
    File('${first.path}/notes/a.typ')
      ..createSync(recursive: true)
      ..writeAsStringSync('Another page');
    final read = await controller.readNoteSnapshot('notes/a.typ');
    controller.flushEditor = () {
      controller.flushEditor = null;
      controller.edit('${controller.source}\nA held word');
    };
    expect(controller.adoptNoteRead('notes/a.typ', read), isFalse);
    expect(controller.note, today);
    expect(controller.source, contains('A held word'));
  });

  test('a save that adds the header keeps a word typed meanwhile', () async {
    final first = await vault('one');
    await opened(first);
    final today = controller.note!;
    controller
      ..replaceNote(today, '')
      ..edit('First words');
    final saving = controller.save(syncAfter: false);
    controller.flushEditor = () {
      controller.flushEditor = null;
      controller.edit('First words and more');
    };
    await saving;
    expect(controller.source, contains('and more'));
    expect(await controller.save(syncAfter: false), isTrue);
    expect(
      File('${first.path}/$today').readAsStringSync(),
      allOf(startsWith('#import'), contains('First words and more')),
    );
  });

  test('a second vault starts with nothing of the first', () async {
    controller.autoCluster = true;
    final first = await vault('one');
    final second = await vault('two');
    File snapshot(VaultEntry entry) =>
        File('${entry.path}/_system/clusters/snapshot.json');
    await opened(first);
    await until(snapshot(first).existsSync, 'clusters in the first vault');
    const old = CommunityMap(
      tagToCluster: {},
      noteToCluster: {},
      clusterOrder: [],
    );
    controller.communities = old;
    await opened(second);
    await until(snapshot(second).existsSync, 'clusters in the second vault');
    expect(controller.communities, isNot(same(old)));
  });
}

/// A folder that answers late: when it is looked at, and when it is read.
class _SlowStorage extends LocalVaultStorage {
  _SlowStorage(super.root);

  final look = Completer<void>();
  final read = Completer<void>();
  bool looking = false;
  bool reading = false;

  final write = Completer<void>();
  bool writing = false;
  bool holdDays = false;
  bool full = false;

  @override
  Future<void> writeText(String path, String text) async {
    if (full) throw FileSystemException('full', path);
    if (path == 'notes/a.typ' || holdDays && path.startsWith('daily/')) {
      writing = true;
      await write.future;
    }
    return super.writeText(path, text);
  }

  /// The folder went away.
  bool gone = false;

  @override
  Future<Uint8List> readBytes(String path) async {
    if (!looking) {
      looking = true;
      await look.future;
    }
    if (gone) throw FileSystemException('gone', path);
    return super.readBytes(path);
  }

  @override
  Future<String> readText(String path) async {
    if (path == Vault.helperPath && look.isCompleted) {
      reading = true;
      await read.future;
    }
    return super.readText(path);
  }
}
