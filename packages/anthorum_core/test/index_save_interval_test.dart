import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/maintenance.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/vault.dart';

const _donor = '${AnthorumVaultPaths.indexDonors}/me.json';

class _CountingStorage extends LocalVaultStorage {
  _CountingStorage(super.root);

  int indexWrites = 0;
  int donorWrites = 0;
  Duration indexDelay = Duration.zero;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (path == AnthorumVaultPaths.index) {
      indexWrites++;
      await Future<void>.delayed(indexDelay);
    }
    if (path == _donor) donorWrites++;
    return super.writeBytes(path, bytes);
  }
}

void main() {
  late Directory root;
  late _CountingStorage storage;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('anthorum-index-save-');
    storage = _CountingStorage(root);
    await storage.createDirectory(AnthorumVaultPaths.indexDonors);
  });

  tearDown(() => root.delete(recursive: true));

  VaultMaintenance app({
    Duration index = const Duration(hours: 1),
    Duration donor = const Duration(hours: 2),
    Duration? idle,
  }) => VaultMaintenance(
    storage,
    publishDonor: true,
    indexSaveEvery: index,
    donorSaveEvery: donor,
    indexSaveIdle: idle,
  );

  Future<void> note(String title) => storage.writeText(
    'notes/a.typ',
    '#import "/_system/tylog.typ" as tylog\n'
        '#show: tylog.note.with(id: "a", title: "$title")\n',
  );

  Future<String> pass(
    VaultMaintenance maintenance, {
    bool force = false,
  }) async {
    final index = await maintenance.buildIndex(deviceId: 'me', force: force);
    return index.notesByPath['notes/a.typ']!.title;
  }

  Future<String> saved() async =>
      (await loadVaultIndex(storage))!.notesByPath['notes/a.typ']!.title;

  Future<int> markers() async =>
      (await storage.list(path: indexDirtyPath)).length;

  test('passes that follow each other save once; a flush saves now', () async {
    final maintenance = app();
    addTearDown(maintenance.flushIndex);
    await note('One');
    await pass(maintenance);
    await note('Two');
    expect(await pass(maintenance), 'Two');
    await note('Six');
    expect(await pass(maintenance), 'Six');
    expect((storage.indexWrites, storage.donorWrites), (1, 1));
    expect(await saved(), 'One');
    expect(await markers(), 2);

    await maintenance.flushIndex();
    expect((storage.indexWrites, storage.donorWrites), (2, 2));
    expect(await saved(), 'Six');
    expect(await storage.readText(_donor), contains('Six'));
    expect(await markers(), 0);
    await maintenance.flushIndex();
    expect((storage.indexWrites, storage.donorWrites), (2, 2));
  });

  test('the shared copy waits longer than the local index', () async {
    final maintenance = app(index: Duration.zero);
    addTearDown(maintenance.flushIndex);
    await note('One');
    await pass(maintenance);
    await note('Two');
    await pass(maintenance);
    expect((storage.indexWrites, storage.donorWrites), (2, 1));
    expect(await markers(), 0);
  });

  test('a forced rebuild saves at once', () async {
    final maintenance = app();
    await note('One');
    await pass(maintenance);
    await note('Two');
    await pass(maintenance, force: true);
    expect((storage.indexWrites, storage.donorWrites), (2, 2));
    expect(await markers(), 0);
  });

  test('without an interval every changed pass saves', () async {
    final maintenance = VaultMaintenance(storage, publishDonor: true);
    await note('One');
    await pass(maintenance);
    await note('Two');
    await pass(maintenance);
    expect((storage.indexWrites, storage.donorWrites), (2, 2));
    expect(await markers(), 0);
  });

  test('a waiting index is saved without another pass', () async {
    const every = Duration(seconds: 2);
    final maintenance = app(index: every, donor: every);
    addTearDown(maintenance.flushIndex);
    await note('One');
    await pass(maintenance);
    await note('Two');
    await pass(maintenance);
    final clock = Stopwatch()..start();
    while ((await markers() > 0 || storage.donorWrites < 2) &&
        clock.elapsed < const Duration(seconds: 15)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(await saved(), 'Two');
    expect(storage.donorWrites, 2);
    expect(await markers(), 0);
  });

  test('a pause between passes saves the index, not the shared copy', () async {
    // Long enough that a busy machine reads the saved index before the timer.
    final maintenance = app(idle: const Duration(seconds: 2));
    addTearDown(maintenance.flushIndex);
    await note('One');
    await pass(maintenance);
    await note('Two');
    await pass(maintenance);
    expect(await saved(), 'One');
    final clock = Stopwatch()..start();
    while (await markers() > 0 && clock.elapsed < const Duration(seconds: 15)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(await saved(), 'Two');
    expect((storage.indexWrites, storage.donorWrites), (2, 1));
  });

  test('a close skips an index that is slow to save, markers stay', () async {
    storage.indexDelay = const Duration(milliseconds: 300);
    final closing = app();
    await note('One');
    await pass(closing);
    await note('Two');
    await pass(closing);
    await closing.flushIndex(within: const Duration(milliseconds: 100));
    expect(await saved(), 'One');
    expect(await markers(), 1);

    storage.indexDelay = Duration.zero;
    final next = app(index: Duration.zero);
    expect(await pass(next), 'Two');
    expect(await saved(), 'Two');
    expect(await markers(), 0);

    await note('Six');
    final quick = app();
    await pass(quick);
    await note('Ten');
    await pass(quick);
    await quick.flushIndex(within: const Duration(seconds: 30));
    expect(await saved(), 'Ten');
  });

  test(
    'after a kill between two saves the next start finds the change',
    () async {
      final killed = app();
      final file = File('${root.path}/notes/a.typ');
      final stamp = DateTime.utc(2026, 1, 1);
      await note('One');
      await file.setLastModified(stamp);
      await pass(killed);
      // Same size and time: only the dirty marker can tell.
      await note('Two');
      await file.setLastModified(stamp);
      await pass(killed);
      expect(await saved(), 'One');

      expect(await pass(app(index: Duration.zero)), 'Two');
      expect(await saved(), 'Two');
      expect(await markers(), 0);
      await killed.flushIndex();
    },
  );
}
