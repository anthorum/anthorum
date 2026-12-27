import 'dart:io';

import 'package:anthorum/sync_versions.dart';
import 'package:anthorum/vault.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anthorum_core/write_turns.dart';

import '../support/temp_dir.dart';

const _path = 'notes/garden.typ';

Future<Vault> _open() async {
  final root = await Directory.systemTemp.createTemp('sync-versions-');
  addTearDown(() => deleteTempDir(root));
  final vault = Vault(root);
  await vault.ensureCreated();
  return vault;
}

/// A copy as sync leaves it.
Future<void> _copy(
  Vault vault,
  int stamp,
  String text, [
  String path = _path,
]) => vault.storage.writeText('.anthorum/undo/sync-$stamp/$path', text);

void main() {
  test('copies are listed newest first, other snapshots left out', () async {
    final vault = await _open();
    expect(await listSyncVersions(vault.storage), isEmpty);
    await _copy(vault, 1000000, 'old');
    await _copy(vault, 2000000, 'newer', 'files/a/plan.txt');
    await vault.storage.writeText(
      '.anthorum/undo/2026-01-01T10-00-00Z/$_path',
      'maintenance',
    );

    final versions = await listSyncVersions(vault.storage);
    expect([for (final v in versions) v.path], ['files/a/plan.txt', _path]);
    expect(versions.first.at, DateTime.utc(1970, 1, 1, 0, 0, 2));
    expect(versions.first.size, 5);
  });

  test('restore keeps the present file and waits for sync', () async {
    final vault = await _open();
    await vault.storage.writeText(_path, 'present');
    await _copy(vault, 1000000, 'old');

    final version = (await listSyncVersions(vault.storage)).single;
    final done = await restoreSyncVersion(vault, version);

    expect(await vault.storage.readText(_path), 'old');
    expect(await vault.storage.readText(done.previousCopy!), 'present');
    expect(await listSyncVersions(vault.storage), hasLength(2));
    expect(vault.pendingSyncWrites, contains(_path));
  });

  test('a deleted file comes back, and undo deletes it again', () async {
    final vault = await _open();
    await _copy(vault, 1000000, 'old');

    final version = (await listSyncVersions(vault.storage)).single;
    final done = await restoreSyncVersion(vault, version);
    expect(done.previousCopy, isNull);
    expect(await vault.storage.readText(_path), 'old');

    expect(await undoSyncRestore(vault, done), isTrue);
    expect(await vault.storage.exists(_path), isFalse);
    expect(await listSyncVersions(vault.storage), hasLength(1));
  });

  test('undo puts the present file back', () async {
    final vault = await _open();
    await vault.storage.writeText(_path, 'present');
    await _copy(vault, 1000000, 'old');
    final version = (await listSyncVersions(vault.storage)).single;
    final done = await restoreSyncVersion(vault, version);

    expect(await undoSyncRestore(vault, done), isTrue);
    expect(await vault.storage.readText(_path), 'present');
  });

  test('undo waits for a save that is under way', () async {
    final vault = await _open();
    await _copy(vault, 1000000, 'old');
    final version = (await listSyncVersions(vault.storage)).single;
    final done = await restoreSyncVersion(vault, version);
    final saving = inWriteTurn(vault.storage, _path, () async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await vault.storage.writeText(_path, 'typed since');
    });
    expect(await undoSyncRestore(vault, done), isFalse);
    await saving;
    expect(await vault.storage.readText(_path), 'typed since');
  });

  test('undo leaves a file changed in between', () async {
    final vault = await _open();
    await vault.storage.writeText(_path, 'present');
    await _copy(vault, 1000000, 'old');
    final version = (await listSyncVersions(vault.storage)).single;
    final done = await restoreSyncVersion(vault, version);
    await vault.storage.writeText(_path, 'typed since');

    expect(await undoSyncRestore(vault, done), isFalse);
    expect(await vault.storage.readText(_path), 'typed since');
  });
}
