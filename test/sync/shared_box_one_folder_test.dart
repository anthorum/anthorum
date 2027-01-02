import 'dart:io';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/memory_vault.dart';
import 'support/webdav_server.dart';

/// Two people whose apps sync one shared box through one shared folder.
void main() {
  late HttpServer server;
  late Map<String, RemoteFile> remote;
  late List<Vault> devices;

  Future<void> sync(int device) async {
    await NextcloudSync(nextcloudConfig(server)).sync(devices[device]);
    expect(await loadSyncConflicts(devices[device]), isEmpty);
  }

  setUp(() async {
    server = await webDavServer(remote = {});
    addTearDown(() => server.close(force: true));
    devices = [for (var i = 0; i < 2; i++) Vault.withStorage(MemoryVault())];
    for (final device in devices) {
      await device.ensureCreated();
    }
    await createGroupSpace(
      devices[0].storage,
      const GroupSpace(
        id: 'trip',
        name: 'Trip',
        members: [
          GroupMember(id: 'ana', name: 'Ana', role: GroupRole.owner),
          GroupMember(id: 'rui', name: 'Rui'),
        ],
      ),
    );
    await writeGroupMe(devices[0].storage, 'ana');
  });

  test('each stays who they are', () async {
    await sync(0);
    await sync(1);
    final other = devices[1].storage;
    expect((await readGroupSpace(other))?.id, 'trip');
    expect(await readGroupMe(other), isNull);
    await writeGroupMe(other, 'rui');
    await sync(1);
    await sync(0);
    expect(await readGroupMe(devices[0].storage), 'ana');
    expect(await readGroupMe(other), 'rui');
    expect(remote.keys.where((path) => path.endsWith('/me.json')), isEmpty);
  });

  test('the last changes that each sent stay with them', () async {
    for (final (i, device) in devices.indexed) {
      await device.storage.writeBytes(groupLastSentPath, [i]);
    }
    await sync(0);
    await sync(1);
    await sync(0);
    for (final (i, device) in devices.indexed) {
      expect(await device.storage.readBytes(groupLastSentPath), [i]);
    }
  });

  test('what an older version sent is not deleted anywhere', () async {
    await sync(0);
    final file = RemoteFile(
      bytes: '{"id":"ana"}\n'.codeUnits,
      etag: '"old"',
      modified: DateTime.utc(2026, 12),
    );
    remote[groupMePath] = file;
    final here = NextcloudSync(nextcloudConfig(server));
    final state = await loadSyncStateForTesting(here, devices[0]);
    await saveSyncStateForTesting(here, devices[0], {
      ...state.cursors,
      groupMePath: const SyncCursor(remoteEtag: '"old"', localSha256: 'x'),
    });
    await sync(0);
    await sync(0);
    expect(remote[groupMePath], same(file));
    expect(await readGroupMe(devices[0].storage), 'ana');
    final after = await loadSyncStateForTesting(here, devices[0]);
    expect(after.cursors, isNot(contains(groupMePath)));
  });
}
