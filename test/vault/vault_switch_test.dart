import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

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
