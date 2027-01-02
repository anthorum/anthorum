import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/favorites.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show clusterNamesPath, clusterSnapshotPath, kClusterGrouping;
import 'package:flutter_test/flutter_test.dart';

import '../support/memory_vault.dart';
import '../support/scan_inspector.dart';
import 'support/workspace.dart';

class _RealHttp extends HttpOverrides {}

class _Box extends MemoryVault {
  /// Runs while a file is read.
  void Function(String path)? reading;

  @override
  Future<Uint8List> readBytes(String path) {
    reading?.call(path);
    return super.readBytes(path);
  }
}

/// What the app keeps of a file it read when the box opened follows a sync.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MemoryVault server;
  late _Box box;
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
      storage: box = _Box(),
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

  test('topic groups and their names are used at once', () async {
    await server.writeText(
      clusterSnapshotPath,
      '{"schema":1,"generated_at":"2026-12-01T00:00:00Z","grouping":"$kClusterGrouping","clusters":{"art":["art","paint"]}}',
    );
    await server.writeText(
      clusterNamesPath,
      '{"schema":1,"names":{"art":"Weekend"}}',
    );
    await controller.refreshDerived();
    expect(controller.communities, isNotNull);
    expect(await sync(), isTrue);
    expect(controller.clusterSnapshot, {
      'art': ['art', 'paint'],
    });
    expect(controller.clusterNames, {'art': 'Weekend'});
    // A drawing of the graph asks for this.
    await controller.refreshDerived();
    expect(controller.communities!.tagToCluster['paint'], 'art');
  });

  test('a package read while a theme comes in stays', () async {
    const theme = '_system/theme.typ';
    await server.writeText(theme, '${await server.readText(theme)}\n// New\n');
    // The box still opens: its packages are read one after another.
    var late = 0;
    box.reading = (path) {
      if (path != theme) return;
      controller.typstPackageFiles = {
        ...controller.typstPackageFiles,
        'late-${late++}.typ': Uint8List(1),
      };
    };
    expect(await sync(), isTrue);
    expect(late, greaterThan(0));
    for (var i = 0; i < late; i++) {
      expect(controller.typstPackageFiles, contains('late-$i.typ'));
    }
    expect(
      utf8.decode(controller.typstPackageFiles[theme]!),
      endsWith('// New\n'),
    );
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
