import 'dart:convert';
import 'dart:io';

import 'package:anthorum/favorites.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/p2p_service.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/anthorum_core.dart' show readSettingsMap;
import 'package:flutter_test/flutter_test.dart';

import '../support/memory_vault.dart';
import 'support/webdav_server.dart';

/// Two devices that change one of the app's lists between two syncs.
void main() {
  late HttpServer server;
  late List<Vault> devices;

  Future<void> sync(int device) async {
    await NextcloudSync(nextcloudConfig(server)).sync(devices[device]);
    expect(await loadSyncConflicts(devices[device]), isEmpty);
  }

  setUp(() async {
    server = await webDavServer({});
    addTearDown(() => server.close(force: true));
    devices = [for (var i = 0; i < 2; i++) Vault.withStorage(MemoryVault())];
    for (final device in devices) {
      await device.ensureCreated();
    }
  });

  test('what one device removes stays removed', () async {
    FavoritesStore stars(int device) => FavoritesStore(devices[device].storage);
    await stars(0).save(['a', 'b']);
    await sync(0);
    await sync(1);
    await setStoredFavorite(stars(0), 'a', false);
    await setStoredFavorite(stars(1), 'c', true);
    await sync(0);
    await sync(1);
    await sync(0);
    for (final device in [0, 1]) {
      expect((await stars(device).load()).toSet(), {'b', 'c'});
    }
  });

  test('a list that is as it was before is no old list', () async {
    FavoritesStore stars(int device) => FavoritesStore(devices[device].storage);
    await stars(0).save(['a']);
    await sync(0);
    await sync(1);
    await setStoredFavorite(stars(1), 'b', true);
    await sync(1);
    await sync(0);
    await setStoredFavorite(stars(0), 'b', false);
    await setStoredFavorite(stars(1), 'c', true);
    await sync(0);
    await sync(1);
    await sync(0);
    for (final device in [0, 1]) {
      expect((await stars(device).load()).toSet(), {'a', 'c'});
    }
  });

  test('two devices that change two settings keep both', () async {
    const path = '_system/settings/made-up.json';
    Future<void> write(int device, Map<String, Object?> value) async {
      await devices[device].storage.writeText(path, jsonEncode(value));
      // The disk in memory gives every file one time.
      devices[device].restoreWriteMarkers(
        path,
        stale: false,
        pendingSync: true,
      );
    }

    await write(0, {'a': 1, 'b': 1});
    await sync(0);
    await sync(1);
    await write(0, {'a': 2, 'b': 1});
    await write(1, {'a': 1, 'b': 2});
    await sync(0);
    await sync(1);
    await sync(0);
    for (final device in devices) {
      expect(await readSettingsMap(device.storage, path), {'a': 2, 'b': 2});
    }
  });

  test(
    'a star that is set again after a removal that was sent first',
    () async {
      FavoritesStore stars(int device) =>
          FavoritesStore(devices[device].storage);
      Future<void> star(int device, bool on) async {
        await setStoredFavorite(stars(device), 'a', on);
        devices[device].restoreWriteMarkers(
          FavoritesStore.path,
          stale: false,
          pendingSync: true,
        );
      }

      await stars(0).save([]);
      await sync(0);
      await sync(1);
      await star(1, true);
      await sync(1);
      await sync(0);
      await star(0, false);
      await NextcloudSync(
        nextcloudConfig(server),
      ).sync(devices[0], pushOnly: true);
      await sync(1);
      expect(await stars(1).load(), isEmpty);
      await star(1, true);
      await sync(1);
      await sync(0);
      await sync(1);
      for (final device in [0, 1]) {
        expect(await stars(device).load(), contains('a'));
      }
    },
  );

  test('a device paired again with a new box takes nothing away', () async {
    final peer = 'b' * 32;
    Future<Vault> pairWith(List<String> stars) async {
      final other = Vault.withStorage(MemoryVault());
      await other.ensureCreated();
      await FavoritesStore(other.storage).save(stars);
      final dav = VaultDavServer(
        storage: other.storage,
        password: 'x',
        generation: other.writeGeneration,
      );
      final port = await dav.start();
      addTearDown(dav.close);
      await NextcloudSync(
        NextcloudConfig(
          serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
          username: 'peer',
          password: 'x',
          kind: 'peer',
          peerId: peer,
        ),
      ).sync(devices[0]);
      return other;
    }

    await pairWith(['a']);
    final mine = FavoritesStore(devices[0].storage);
    expect(await mine.load(), contains('a'));
    await P2pService.forgetSyncState(devices[0].storage, peer);
    final renewed = await pairWith(['b']);
    expect((await mine.load()).toSet(), {'a', 'b'});
    expect((await FavoritesStore(renewed.storage).load()).toSet(), {'a', 'b'});
  });

  test('a settings file that is no text still syncs', () async {
    const path = '_system/settings/broken.json';
    await devices[0].storage.writeBytes(path, [0x7b, 0xff, 0xfe]);
    await sync(0);
    await sync(1);
    expect(await devices[1].storage.readBytes(path), [0x7b, 0xff, 0xfe]);
    await sync(0);
  });
}
