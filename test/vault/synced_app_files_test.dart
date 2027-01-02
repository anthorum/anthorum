import 'dart:convert';
import 'dart:io';

import 'package:anthorum/favorites.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/memory_vault.dart';
import '../support/scan_inspector.dart';
import 'support/workspace.dart';

class _RealHttp extends HttpOverrides {}

/// What the app keeps of a file it read when the box opened follows a sync.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MemoryVault server;
  late WorkspaceController controller;

  Future<bool> sync() => HttpOverrides.runWithHttpOverrides(
    () => controller.syncNow(),
    _RealHttp(),
  );

  setUp(() async {
    server = MemoryVault();
    final other = Vault.withStorage(server);
    await other.ensureCreated();
    final dav = VaultDavServer(
      storage: server,
      password: 'secret',
      generation: other.writeGeneration,
    );
    final port = await dav.start();
    addTearDown(dav.close);
    controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      fetchFeed: (_) async => throw const SocketException('offline'),
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
      storage: MemoryVault(),
    );
    await waitUntil(
      () => controller.index != null && controller.typstPackagesReady,
    );
    controller.cloud = NextcloudConfig(
      serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
      username: 'me',
      password: 'secret',
      remoteFolder: '',
      kind: 'webdav',
    );
    expect(await sync(), isTrue);
  });

  test('a new theme and new sources are used at once', () async {
    const theme = '_system/theme.typ';
    const package = '_system/packages/made-up/1.0.0/lib.typ';
    final text = '${await server.readText(theme)}\n// Other colours\n';
    await server.writeText(theme, text);
    await server.writeText(package, '#let a = 1\n');
    await server.writeText(Vault.zoteroBibPath, '@book{river, title={River}}');

    expect(await sync(), isTrue);
    String used(String path) =>
        utf8.decode(controller.typstPackageFiles[path]!);
    expect(used(theme), text);
    expect(used('/$theme'), text);
    expect(used(package), '#let a = 1\n');
    expect(controller.zoteroBibSource, contains('river'));
  });

  test('a star of another device is told to the screens', () async {
    final before = controller.favoritesRevision;
    await FavoritesStore(server).save(['a-id']);
    expect(await sync(), isTrue);
    expect(controller.favoritesRevision, greaterThan(before));
    final after = controller.favoritesRevision;
    expect(await sync(), isTrue);
    expect(controller.favoritesRevision, after);
  });
}
