import 'dart:io';

import 'package:anthorum/sync_review.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/memory_vault.dart';
import '../support/scan_inspector.dart';
import '../sync/support/webdav_server.dart';

void main() {
  test('a big sync waits without an error and goes on after the yes', () async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote);
    addTearDown(() => server.close(force: true));
    final storage = MemoryVault();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
      storage: storage,
    );
    controller.cloud = nextcloudConfig(server);
    String name(int i) => 'notes/n$i.typ';
    for (var i = 0; i < 20; i++) {
      await storage.writeText(name(i), 'Made-up note $i');
    }
    expect(await controller.syncNow(), isTrue);
    expect(await controller.syncNow(), isTrue);
    final lastSync = controller.lastSyncAt;

    for (var i = 0; i < 12; i++) {
      await storage.delete(name(i));
    }
    expect(await controller.syncNow(), isFalse);
    expect(controller.syncError, isNull);
    expect(controller.lastSyncAt, lastSync);
    expect(controller.syncing, isFalse);
    expect(remote.containsKey(name(0)), isTrue);

    final list = controller.syncReviews.single;
    expect(await controller.answerBigSync(list, SyncReviewAnswer.sync), isTrue);
    expect(controller.syncReviews, isEmpty);
    expect(await controller.syncNow(), isTrue);
    expect(remote.containsKey(name(0)), isFalse);
    expect(remote.containsKey(name(15)), isTrue);
  });
}
