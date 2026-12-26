import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        Mount,
        MountSource,
        UnreadableSettings,
        encodeMounts,
        mountsSettingsPath;
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import '../support/temp_dir.dart';

class _Inspector implements TypstInspector {
  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async =>
      const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('renameCluster persists in the format the reload reads', () async {
    final root = await Directory.systemTemp.createTemp('tylog-cluster-names-');
    addTearDown(() => deleteTempDir(root));
    final storage = LocalVaultStorage(root);
    final database = AnthorumDatabase(NativeDatabase.memory());
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _Inspector(),
      reconcileTasks: (_) async {},
      database: Future.value(database),
    );
    addTearDown(database.close);
    addTearDown(controller.dispose);
    await controller.openVault(
      VaultEntry(id: 'cluster-names', name: 'Names', path: root.path),
      storage: storage,
    );

    await controller.renameCluster('tech-software', '  Tech & AI ');
    expect(controller.clusterNames, {'tech-software': 'Tech & AI'});
    final onDisk = jsonDecode(
      await storage.readText('_system/clusters/names.json'),
    );
    expect(onDisk, {
      'schema': 1,
      'names': {'tech-software': 'Tech & AI'},
    });

    // Survives a reload (what a restart does).
    await controller.reloadClusterSnapshot();
    expect(controller.clusterNames, {'tech-software': 'Tech & AI'});

    await controller.renameCluster('tech-software', ' ');
    await controller.reloadClusterSnapshot();
    expect(controller.clusterNames, isEmpty);
  });

  test('a damaged list stays as it is, and names from a sync stay', () async {
    final root = await Directory.systemTemp.createTemp('tylog-damaged-lists-');
    addTearDown(() => deleteTempDir(root));
    final storage = LocalVaultStorage(root);
    final database = AnthorumDatabase(NativeDatabase.memory());
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _Inspector(),
      reconcileTasks: (_) async {},
      database: Future.value(database),
    );
    addTearDown(database.close);
    addTearDown(controller.dispose);
    await controller.openVault(
      VaultEntry(id: 'lists', name: 'Lists', path: root.path),
      storage: storage,
    );
    Mount folder(String id) => Mount(
      id: id,
      name: id,
      source: MountSource(kind: 'folder', path: '${root.path}/none'),
      push: false,
    );

    const names = '_system/clusters/names.json';
    for (final (path, save) in <(String, Future<void> Function())>[
      (names, () => controller.renameCluster('one', 'One')),
      (mountsSettingsPath, () => controller.addMount(folder('new'))),
      (mountsSettingsPath, () => controller.removeMount('new')),
      (
        WorkspaceController.calendarsSyncPath,
        () => controller.configureCalendars({'feeds': const []}),
      ),
    ]) {
      await storage.writeText(path, '[{"id":"mine"');
      await expectLater(save(), throwsA(isA<UnreadableSettings>()));
      expect(await storage.readText(path), '[{"id":"mine"');
    }

    // Another device's changes reach the file before this one reloads it.
    await storage.writeText(names, '{"schema":1,"names":{"other":"Other"}}');
    await controller.renameCluster('one', 'One');
    expect(controller.clusterNames, {'other': 'Other', 'one': 'One'});
    await storage.writeText(
      mountsSettingsPath,
      encodeMounts([folder('other')]),
    );
    await controller.addMount(folder('new'));
    expect(controller.mounts.map((m) => m.id), ['other', 'new']);
  });
}
