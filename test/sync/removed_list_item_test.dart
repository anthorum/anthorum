import 'dart:convert';
import 'dart:io';

import 'package:anthorum/favorites.dart';
import 'package:anthorum/nextcloud_sync.dart';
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
    final result = await NextcloudSync(
      nextcloudConfig(server),
    ).sync(devices[device]);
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
}
