import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import '../support/temp_dir.dart';

const _statePath = '.anthorum/sync_state.json';
const _config = NextcloudConfig(
  serverUrl: 'https://example.com',
  username: 'test',
  password: 'test',
);

void main() {
  late _CountingStorage storage;
  late Vault vault;
  late NextcloudSync sync;

  setUp(() async {
    final root = await Directory.systemTemp.createTemp('sync-state-cache-');
    addTearDown(() => deleteTempDir(root));
    storage = _CountingStorage(LocalVaultStorage(root));
    vault = Vault.withStorage(storage);
    sync = NextcloudSync(_config);
    await storage.writeText(
      _statePath,
      jsonEncode({
        'rootEtag': 'root-1',
        'folders': {'': 'folder-1', 'cafe\u0301': 'folder-2'},
        'cursors': {
          'notes/a.typ': const SyncCursor(remoteEtag: 'a').toJson(),
          'notes/b.typ': const SyncCursor(remoteEtag: 'b').toJson(),
          'notes/cafe\u0301.typ': const SyncCursor(remoteEtag: 'c').toJson(),
        },
      }),
    );
  });

  test(
    'a state file caught in the middle of its replacing is put back',
    () async {
      final state = await storage.readText(_statePath);
      await storage.delete(_statePath);
      // The stop left the old file aside and the new one complete.
      await storage.writeText(
        '.anthorum/.sync_state.json.tylog-1.backup',
        '{"cursors":{}}',
      );
      await storage.writeText('.anthorum/.sync_state.json.tylog-2.tmp', state);

      final loaded = await loadSyncStateForTesting(sync, vault);
      expect(loaded.cursors, hasLength(3));
      expect(await storage.readText(_statePath), state);
      expect(
        (await storage.list(path: '.anthorum')).map((entry) => entry.path),
        isNot(contains(contains('.tylog-'))),
      );
    },
  );

  test(
    'caches reads, isolates maps, reloads changes and keeps saves',
    () async {
      final first = await loadSyncStateForTesting(sync, vault);
      expect(first.cursors, hasLength(3));
      expect(first.cursors['notes/café.typ']!.remoteEtag, 'c');
      expect(first.folders['café'], 'folder-2');
      first.cursors.clear();
      first.folders.clear();

      // Poll ticks may create a new engine, but retain the same Vault.
      final second = await loadSyncStateForTesting(
        NextcloudSync(_config),
        vault,
      );
      expect(storage.stateReads, 1);
      expect(second.cursors, hasLength(3));
      expect(second.folders[''], 'folder-1');
      second.cursors.clear();
      second.folders.clear();
      final third = await loadSyncStateForTesting(sync, vault);
      expect(storage.stateReads, 1);
      expect(third.cursors, hasLength(3));
      expect(third.folders[''], 'folder-1');

      final previousSize = (await storage.stat(_statePath))!.size;
      await storage.writeText(
        _statePath,
        jsonEncode({
          'rootEtag': 'changed-root',
          'folders': {'': 'changed-folder'},
          'cursors': {
            'notes/new.typ': const SyncCursor(remoteEtag: 'new').toJson(),
          },
        }),
      );
      expect((await storage.stat(_statePath))!.size, isNot(previousSize));
      final changed = await loadSyncStateForTesting(sync, vault);
      expect(storage.stateReads, 2);
      expect(changed.cursors.keys, ['notes/new.typ']);
      expect(changed.cursors['notes/new.typ']!.remoteEtag, 'new');
      expect(changed.rootEtag, 'changed-root');
      expect(changed.folders[''], 'changed-folder');

      // Constant metadata: only the save itself can replace the cached state.
      storage.fixedStat = await storage.stat(_statePath);
      await saveSyncStateForTesting(
        sync,
        vault,
        changed.cursors,
        rootEtag: 'saved-root',
        folders: {'': 'saved-folder'},
      );
      final saved = await loadSyncStateForTesting(sync, vault);
      expect(storage.stateReads, 2);
      expect(saved.rootEtag, 'saved-root');
      expect(saved.folders[''], 'saved-folder');
      expect(saved.legacy, isFalse);
      await loadSyncStateForTesting(sync, vault);
      expect(storage.stateReads, 2);
    },
  );

  test(
    'reloads modified timestamps, remote configurations and vault instances',
    () async {
      await loadSyncStateForTesting(sync, vault);
      final stat = (await storage.stat(_statePath))!;
      storage.fixedStat = VaultStorageEntry(
        path: stat.path,
        isDirectory: false,
        size: stat.size,
        modified: stat.modified!.add(const Duration(seconds: 1)),
      );
      await loadSyncStateForTesting(sync, vault);
      expect(storage.stateReads, 2);
      await loadSyncStateForTesting(
        NextcloudSync(
          const NextcloudConfig(
            serverUrl: 'https://other.example.com',
            username: 'test',
            password: 'test',
          ),
        ),
        vault,
      );
      expect(storage.stateReads, 3);
      await loadSyncStateForTesting(sync, Vault.withStorage(storage));
      expect(storage.stateReads, 4);
    },
  );

  test('a save of an unchanged state writes nothing', () async {
    const cursor = SyncCursor(localSha256: 'h', remoteEtag: 'e');
    Future<void> save(String etag) => saveSyncStateForTesting(
      sync,
      vault,
      {'notes/a.typ': cursor},
      rootEtag: 'root',
      folders: {'': etag},
    );
    // The file from setUp has no schema, so the first save must rewrite it.
    await loadSyncStateForTesting(sync, vault);
    storage.stateWrites = 0;
    await save('f1');
    await save('f1');
    expect(storage.stateWrites, 1);
    await save('f2');
    expect(storage.stateWrites, 2);

    // The cached cursor equals what a fresh read gives.
    final cached = await loadSyncStateForTesting(sync, vault);
    final fresh = await loadSyncStateForTesting(
      sync,
      Vault.withStorage(storage),
    );
    expect(cached.cursors, fresh.cursors);
    expect(cached.folders, fresh.folders);

    // Changed behind the cache: the save must not trust it.
    await storage.writeText(_statePath, '{"cursors":{}}');
    storage.stateWrites = 0;
    await save('f2');
    expect(storage.stateWrites, 1);
  });

  test('Nextcloud and a paired device keep separate cached states', () async {
    final peer = NextcloudSync(
      const NextcloudConfig(
        serverUrl: 'http://127.0.0.1:1',
        username: 'peer',
        password: 'peer',
        kind: 'peer',
        peerId: 'device-b',
      ),
    );
    await loadSyncStateForTesting(sync, vault);
    await saveSyncStateForTesting(peer, vault, {
      'notes/p.typ': const SyncCursor(remoteEtag: 'p'),
    });
    for (var i = 0; i < 3; i++) {
      final own = await loadSyncStateForTesting(sync, vault);
      final other = await loadSyncStateForTesting(peer, vault);
      expect(own.cursors, hasLength(3));
      expect(other.cursors.keys, ['notes/p.typ']);
    }
    expect(storage.stateReads, 1);
  });

  for (final missing in ['size', 'modified', 'stat']) {
    test('does not cache when $missing is unavailable', () async {
      storage.missingMetadata = missing;
      await loadSyncStateForTesting(sync, vault);
      await loadSyncStateForTesting(sync, vault);
      expect(storage.stateReads, 2);
    });
  }

  for (final source in ['{', '{"cursors":{},"remoteKey":"other"}']) {
    test(
      'does not cache recovered or remote mismatch state: $source',
      () async {
        await storage.writeText(_statePath, source);
        final first = await loadSyncStateForTesting(sync, vault);
        final second = await loadSyncStateForTesting(sync, vault);
        expect(storage.stateReads, 2);
        expect(first.recovered, source == '{');
        expect(second.remoteMismatch, source != '{');
      },
    );
  }

  test('does not cache a missing file', () async {
    await storage.delete(_statePath);
    expect((await loadSyncStateForTesting(sync, vault)).cursors, isEmpty);
    expect(storage.stateReads, 0);
    await storage.writeText(_statePath, '{"cursors":{"new":{}}}');
    expect((await loadSyncStateForTesting(sync, vault)).cursors.keys, ['new']);
    expect(storage.stateReads, 1);
  });
}

class _CountingStorage extends VaultStorage {
  _CountingStorage(this.delegate);

  final LocalVaultStorage delegate;
  int stateReads = 0;
  int stateWrites = 0;
  VaultStorageEntry? fixedStat;
  String? missingMetadata;

  @override
  Future<String> readText(String path) {
    if (path == _statePath) stateReads++;
    return delegate.readText(path);
  }

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final stat = fixedStat ?? await delegate.stat(path);
    if (stat == null || missingMetadata == 'stat') return null;
    return VaultStorageEntry(
      path: stat.path,
      isDirectory: stat.isDirectory,
      size: missingMetadata == 'size' ? null : stat.size,
      modified: missingMetadata == 'modified' ? null : stat.modified,
    );
  }

  @override
  Future<bool> exists(String path) => delegate.exists(path);

  @override
  Future<void> createDirectory(String path) => delegate.createDirectory(path);

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) => delegate.list(path: path, recursive: recursive);

  @override
  Future<Uint8List> readBytes(String path) => delegate.readBytes(path);

  @override
  Future<void> writeBytes(String path, List<int> bytes) {
    if (path == _statePath) stateWrites++;
    return delegate.writeBytes(path, bytes);
  }

  @override
  Future<void> delete(String path) => delegate.delete(path);

  @override
  Future<String> hash(String path) => delegate.hash(path);
}
