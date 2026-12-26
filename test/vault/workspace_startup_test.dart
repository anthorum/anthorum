import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:drift/native.dart';
import 'package:anthorum_core/vault.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_ui/kind_registry.dart';
import 'package:anthorum_ui/ds/constants.dart';
import '../support/memory_vault.dart';
import '../support/scan_inspector.dart';
import '../support/temp_dir.dart';
import 'support/workspace.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final defaultRetryDelays = NextcloudSync.connectionRetryDelays;
  final defaultBusyRetryDelays = NextcloudSync.busyRetryDelays;
  setUp(() {
    NextcloudSync.connectionRetryDelays = const [Duration.zero];
    NextcloudSync.busyRetryDelays = const [Duration.zero];
  });
  tearDown(() => NextcloudSync.busyRetryDelays = defaultBusyRetryDelays);
  tearDown(() => NextcloudSync.connectionRetryDelays = defaultRetryDelays);

  test(
    'vault ontology documents reach kindOntology until the vault closes',
    () async {
      final root = await Directory.systemTemp.createTemp('ontology-open');
      addTearDown(() => deleteTempDir(root));
      final storage = LocalVaultStorage(Directory('${root.path}/vault'));
      final entry = VaultEntry(
        id: 'onto',
        name: 'Onto',
        path: '${root.path}/vault',
      );
      // An empty folder becomes a vault on first open; the document comes after.
      final setup = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(setup.dispose);
      await setup.openVault(entry, storage: storage);
      setup.close('Closed');
      await storage.writeText(
        '_system/settings/ontology/user.json',
        jsonEncode({
          'schema': 1,
          'id': 'user',
          'classes': {
            'person': {
              'fields': ['email', 'organization'],
            },
          },
          'slots': {
            'organization': {
              'type': 'entity',
              'label': 'Organization',
              'range': 'organization',
              'domain': ['person'],
            },
          },
        }),
      );
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      addTearDown(() {
        kindRegistry.value = const {};
        ontologyDomains.value = const [];
      });
      await controller.openVault(entry, storage: storage);
      expect(kindOntology.slotFor('person', 'organization')?['type'], 'entity');
      controller.close('Closed');
      expect(kindOntology.slotFor('person', 'organization'), isNull);
    },
  );

  test('vault publishes before mount settings become readable', () async {
    final storage = _GatedMountStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    final published = Completer<void>();
    controller.addListener(() {
      if (controller.note != null && !published.isCompleted) {
        published.complete();
      }
    });
    final opening = controller.openVault(
      const VaultEntry(id: 'gate', name: 'Gate', path: '/unused'),
      storage: storage,
    );
    await storage.started.future;
    try {
      await published.future.timeout(const Duration(seconds: 2));
    } finally {
      storage.gate.complete();
      await opening;
    }
  });

  test('opening a vault with a mount scans once, and a warm reopen shows '
      'no rebuild banner', () async {
    final root = await Directory.systemTemp.createTemp('mount-startup');
    addTearDown(() => deleteTempDir(root));
    final external = Directory('${root.path}/external');
    await external.create();
    await File('${external.path}/ref.typ').writeAsString('= Ref');
    final vaultDir = Directory('${root.path}/vault');
    final storage = LocalVaultStorage(vaultDir);
    final entry = VaultEntry(id: 'local', name: 'Local', path: vaultDir.path);
    Future<WorkspaceController> open(List<String> statuses) async {
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      controller.addListener(() => statuses.add(controller.status));
      await controller.openVault(entry, storage: storage);
      await waitUntil(
        () =>
            !controller.indexing &&
            (controller.index?.notesByPath.containsKey('ext/ref/ref.typ') ??
                false),
        timeout: const Duration(seconds: 10),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return controller;
    }

    // An empty folder becomes a vault on first open; the mount comes after.
    final setup = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(setup.dispose);
    await setup.openVault(entry, storage: storage);
    await storage.writeText('notes/a.typ', '= A');
    await storage.writeText(
      '_system/settings/mounts.json',
      jsonEncode([
        {
          'id': 'ref',
          'name': 'Reference',
          'source': {'kind': 'folder', 'path': external.path},
          'push': false,
        },
      ]),
    );
    await setup.refreshIndex(always: true);
    setup.close('Closed');

    final statuses = <String>[];
    final warm = await open(statuses);
    expect(warm.scanPasses, 1);
    expect(statuses.where((s) => s.startsWith('Rebuilding index')), isEmpty);
  });

  test('mounts load, index and disappear after removal and reopen', () async {
    final root = await Directory.systemTemp.createTemp('mount-controller');
    addTearDown(() => deleteTempDir(root));
    final external = Directory('${root.path}/external');
    final vaultDir = Directory('${root.path}/vault');
    await external.create();
    await File(
      '${external.path}/reference.typ',
    ).writeAsString('= External reference');
    final storage = LocalVaultStorage(vaultDir);
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    final entry = VaultEntry(id: 'local', name: 'Local', path: vaultDir.path);
    await controller.openVault(entry, storage: storage);
    await controller.refreshIndex(always: true);
    await storage.writeText(
      '_system/settings/mounts.json',
      jsonEncode([
        {
          'id': 'ref',
          'name': 'Reference',
          'source': {'kind': 'folder', 'path': external.path},
          'push': false,
        },
        {
          'id': 'missing',
          'name': 'Missing',
          'source': {'kind': 'folder', 'path': '${root.path}/missing'},
          'push': false,
        },
      ]),
    );
    await controller.reloadMounts();
    expect(controller.mounts.length, 2);
    expect(controller.index!.notesByPath, contains('ext/ref/reference.typ'));
    expect(
      await controller.vault!.storage.readText('ext/ref/reference.typ'),
      contains('External reference'),
    );
    controller.replaceNote('ext/ref/reference.typ', '= External reference');
    expect(controller.noteIsExtension, isTrue);
    controller.edit('changed');
    expect(controller.dirty, isFalse);
    expect(await controller.save(), isTrue);
    expect(
      await File('${external.path}/reference.typ').readAsString(),
      '= External reference',
    );
    expect(await storage.exists('ext/ref/reference.typ'), isFalse);
    controller.close('Closed');
    await controller.openVault(entry, storage: storage);
    await controller.refreshIndex(always: true);
    expect(controller.mounts.length, 2);
    expect(controller.index!.notesByPath, contains('ext/ref/reference.typ'));
    await storage.writeText('_system/settings/mounts.local.json', '[]');
    await controller.reloadMounts();
    expect(
      controller.index!.notesByPath,
      isNot(contains('ext/ref/reference.typ')),
    );
    controller.close('Closed');
    await controller.openVault(entry, storage: storage);
    await controller.refreshIndex(always: true);
    expect(controller.mounts, isEmpty);
    expect(
      controller.index!.notesByPath,
      isNot(contains('ext/ref/reference.typ')),
    );
  });

  test('manual index rebuild rechecks bot vault compatibility', () async {
    final root = await Directory.systemTemp.createTemp('bot-rebuild');
    addTearDown(() => deleteTempDir(root));
    final bot = await Directory('${root.path}/bot').create();
    final manifest = File('${bot.path}/bot-vault.json');
    await manifest.writeAsString('{"schema":1}');
    await File('${bot.path}/item.typ').writeAsString('= Bot item');
    final vaultDir = Directory('${root.path}/vault');
    final storage = LocalVaultStorage(vaultDir);
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      VaultEntry(id: 'local', name: 'Local', path: vaultDir.path),
      storage: storage,
    );
    await storage.writeText(
      '_system/settings/mounts.json',
      jsonEncode([
        {
          'id': 'bot',
          'name': 'Bot',
          'source': {'kind': 'folder', 'path': bot.path, 'botVault': true},
          'push': false,
        },
      ]),
    );
    await controller.reloadMounts();
    expect(controller.index!.notesByPath, contains('ext/bot/item.typ'));
    await manifest.writeAsString('{"schema":2}');
    await controller.rebuildIndex();
    expect(controller.index!.notesByPath, isNot(contains('ext/bot/item.typ')));
    expect(controller.status, contains('needs newer Anthorum'));
    await manifest.writeAsString('{"schema":1}');
    await controller.rebuildIndex();
    expect(controller.index!.notesByPath, contains('ext/bot/item.typ'));
  });

  test('routine index refresh rechecks bot vault compatibility', () async {
    final root = await Directory.systemTemp.createTemp('bot-refresh');
    addTearDown(() => deleteTempDir(root));
    final bot = await Directory('${root.path}/bot').create();
    final manifest = File('${bot.path}/bot-vault.json');
    await manifest.writeAsString('{"schema":1}');
    await File('${bot.path}/item.typ').writeAsString('= Bot item');
    final vaultDir = Directory('${root.path}/vault');
    final storage = LocalVaultStorage(vaultDir);
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      VaultEntry(id: 'local', name: 'Local', path: vaultDir.path),
      storage: storage,
    );
    await storage.writeText(
      '_system/settings/mounts.json',
      jsonEncode([
        {
          'id': 'bot',
          'name': 'Bot',
          'source': {'kind': 'folder', 'path': bot.path, 'botVault': true},
          'push': false,
        },
      ]),
    );
    await controller.reloadMounts();
    expect(controller.index!.notesByPath, contains('ext/bot/item.typ'));
    await manifest.writeAsString('{"schema":2}');
    await controller.refreshIndex(always: true);
    expect(controller.index!.notesByPath, isNot(contains('ext/bot/item.typ')));
    expect(controller.status, contains('needs newer Anthorum'));
    await manifest.writeAsString('{"schema":1}');
    await controller.refreshIndex(always: true);
    expect(controller.index!.notesByPath, contains('ext/bot/item.typ'));
  });

  test('sync download rechecks bot vault compatibility', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final server = await GatedWebDavServer.start();
    addTearDown(() => server.server.close(force: true));
    final root = await Directory.systemTemp.createTemp('bot-sync');
    addTearDown(() => deleteTempDir(root));
    final bot = await Directory('${root.path}/bot').create();
    final manifest = File('${bot.path}/bot-vault.json');
    await manifest.writeAsString('{"schema":1}');
    await File('${bot.path}/item.typ').writeAsString('= Bot item');
    final vaultDir = Directory('${root.path}/vault');
    final storage = LocalVaultStorage(vaultDir);
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    controller.deviceId = 'test-device';
    await controller.openVault(
      VaultEntry(id: 'local', name: 'Local', path: vaultDir.path),
      storage: storage,
    );
    await storage.writeText(
      '_system/settings/mounts.json',
      jsonEncode([
        {
          'id': 'bot',
          'name': 'Bot',
          'source': {'kind': 'folder', 'path': bot.path, 'botVault': true},
          'push': false,
        },
      ]),
    );
    await controller.reloadMounts();
    expect(controller.index!.notesByPath, contains('ext/bot/item.typ'));
    controller.cloud = server.config;
    await manifest.writeAsString('{"schema":2}');
    server.files['notes/download.typ'] = utf8.encode('= Download');
    server.etags['notes/download.typ'] = '"download"';
    expect(await controller.syncNow(), isTrue);
    expect(controller.index!.notesByPath, isNot(contains('ext/bot/item.typ')));
    await manifest.writeAsString('{"schema":1}');
    server.files['notes/second.typ'] = utf8.encode('= Second');
    server.etags['notes/second.typ'] = '"second"';
    expect(await controller.syncNow(), isTrue);
    expect(controller.index!.notesByPath, contains('ext/bot/item.typ'));
  });

  test(
    'kind registry loads on open, reloads peer edits, and clears on close',
    () async {
      final previous = kindRegistry.value;
      addTearDown(() => kindRegistry.value = previous);
      final storage = MemoryVault();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      const entry = VaultEntry(id: 'local', name: 'Local', path: '/not-used');
      // A folder holding only kinds.json is not a vault; create one first,
      // then reopen it so the registry is read by openVault itself.
      await controller.openVault(entry, storage: storage);
      await storage.writeText(
        kindsSyncPath,
        '{"lab":{"icon":"science","label":"Lab"}}',
      );
      controller.close('Closed');
      await controller.openVault(entry, storage: storage);
      expect(controller.vault, isNotNull);
      expect(labelForKind('lab'), 'Lab');
      await controller.configureKind(
        'lab',
        icon: 'biotech',
        label: 'Laboratory',
      );
      expect((await readKindRegistry(storage))['lab']['icon'], 'biotech');
      expect(controller.vault!.pendingSyncWrites, contains(kindsSyncPath));
      await storage.writeText(
        kindsSyncPath,
        '{"lab":{"icon":"school","label":"Peer lab"}}',
      );
      await controller.reloadKindRegistry();
      expect(labelForKind('lab'), 'Peer lab');
      controller.close('Closed');
      expect(kindRegistry.value, isEmpty);
    },
  );

  test(
    'late open success and failure cannot replace the newer vault',
    () async {
      final oldStorage = _GatedOpenStorage();
      final newStorage = MemoryVault();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);

      oldStorage.arm();
      final oldOpen = controller.openVault(
        const VaultEntry(id: 'old', name: 'Old', path: '/old'),
        storage: oldStorage,
      );
      await oldStorage.reached.future;
      await controller.openVault(
        const VaultEntry(id: 'new', name: 'New', path: '/new'),
        storage: newStorage,
      );
      oldStorage.release();
      await oldOpen;
      expect(controller.entry?.id, 'new');

      final failingStorage = _GatedOpenStorage()..failAfterGate = true;
      failingStorage.arm();
      final failedOpen = controller.openVault(
        const VaultEntry(id: 'failed', name: 'Failed', path: '/failed'),
        storage: failingStorage,
      );
      await failingStorage.reached.future;
      await controller.openVault(
        const VaultEntry(id: 'newer', name: 'Newer', path: '/newer'),
        storage: MemoryVault(),
      );
      failingStorage.release();
      await failedOpen;
      expect(controller.entry?.id, 'newer');
    },
  );

  test(
    'late scan settles after close without publishing old index state',
    () async {
      final storage = GatedScanStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'scan', name: 'Scan', path: '/scan'),
        storage: storage,
      );
      await waitUntil(
        () => controller.index != null && !controller.rebuilding,
      );
      storage.armGate();
      final oldScan = controller.refreshIndex(always: true);
      await storage.gateReached.future;
      controller.close('closed');
      storage.release();
      await oldScan.timeout(const Duration(seconds: 1));
      expect(controller.vault, isNull);
      expect(controller.index, isNull);
      expect(controller.searchReady, isFalse);
      expect(controller.searchRevision, 0);
      expect(controller.status, 'closed');
    },
  );

  test(
    'controller owns open, source, save, and index with fake boundaries',
    () async {
      final storage = MemoryVault();
      final inspector = ScanInspector();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: inspector,
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      const entry = VaultEntry(
        id: 'fake',
        name: 'Fake vault',
        path: '/not-used',
      );

      await controller.openVault(entry, storage: storage);

      // The fast path is already usable before the background index build
      // finishes.
      expect(controller.vault, isNotNull);
      expect(controller.note, startsWith('daily/'));
      expect(controller.source, contains('#import "/_system/anthorum.typ"'));

      await waitUntil(() => controller.index != null);
      expect(controller.index?.notes, isEmpty);
      expect(await storage.exists(controller.note!), isFalse);
      expect(inspector.calls, 0);
      expect(controller.searchReady, isTrue);
      expect(controller.searchRevision, greaterThan(0));

      controller.edit('${controller.source}\nController edit.\n');
      expect(controller.dirty, isTrue);
      expect(await controller.save(syncAfter: false), isTrue);
      expect(controller.dirty, isFalse);
      expect(
        await storage.readText(controller.note!),
        contains('Controller edit.'),
      );

      await controller.refreshIndex(always: true);
      expect(controller.index?.notes.single.metadataSource, 'typst-query');
      expect(inspector.calls, 1);
    },
  );

  test(
    'editor opens before packages and old vault cannot publish them',
    () async {
      final slow = _PackageGatedStorage();
      final other = MemoryVault();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      addTearDown(() {
        if (!slow.release.isCompleted) slow.release.complete();
      });
      const first = VaultEntry(id: 'first', name: 'First', path: '/first');
      const second = VaultEntry(id: 'second', name: 'Second', path: '/second');
      await controller.openVault(first, storage: slow);
      expect(controller.status, isNot(startsWith('Open failed')));
      await slow.writeBytes('_system/packages/foo/1/lib.typ', [1, 2, 3]);
      controller.close('closed');
      slow.armed = true;
      final opening = controller.openVault(first, storage: slow);
      await slow.reached.future.timeout(const Duration(seconds: 2));
      expect(controller.note, isNotNull);
      expect(controller.entry?.id, 'first');
      await controller.openVault(second, storage: other);
      slow.release.complete();
      await opening;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(controller.entry?.id, 'second');
      expect(
        controller.typstPackageFiles,
        isNot(contains('_system/packages/foo/1/lib.typ')),
      );
    },
  );

  test(
    'openVault loads user-vendored packages from _system/packages',
    () async {
      final storage = MemoryVault();
      final bytes = Uint8List.fromList(utf8.encode('#let hi() = "hello"\n'));
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      const entry = VaultEntry(
        id: 'vendored',
        name: 'Vendored vault',
        path: '/not-used',
      );

      // Establish the vault first (creates the settings marker + managed
      // files), then drop a user-vendored package in and reopen — this
      // mirrors a user copying a package into an existing vault.
      await controller.openVault(entry, storage: storage);
      await waitUntil(
        () => controller.index != null && !controller.rebuilding,
      );
      await storage.writeBytes('_system/packages/foo/1.0.0/lib.typ', bytes);
      await controller.openVault(entry, storage: storage);
      await waitUntil(
        () => controller.index != null && !controller.rebuilding,
      );

      await waitUntil(() => controller.typstPackagesReady);
      expect(
        controller.typstPackageFiles['_system/packages/foo/1.0.0/lib.typ'],
        bytes,
      );
      expect(
        controller.typstPackageFiles['/_system/packages/foo/1.0.0/lib.typ'],
        bytes,
      );
    },
  );

  test(
    'openVault unblocks the UI before the background index finishes',
    () async {
      final storage = _GatedStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      const entry = VaultEntry(
        id: 'gated',
        name: 'Gated vault',
        path: '/not-used',
      );

      var notifyCount = 0;
      Object? vaultAtFirstNotify;
      Object? indexAtFirstNotify;
      bool? indexingAtFirstNotify;
      controller.addListener(() {
        notifyCount++;
        if (notifyCount == 1) {
          vaultAtFirstNotify = controller.vault;
          indexAtFirstNotify = controller.index;
          indexingAtFirstNotify = controller.indexing;
        }
      });

      await controller.openVault(entry, storage: storage);

      // openVault returns as soon as the fast reads are done: the
      // recursive scan the background rebuild needs is blocked on the
      // gate, so at the very first notification (and still once
      // openVault's own await completes) vault/note/source are already
      // populated but index is not.
      expect(vaultAtFirstNotify, isNotNull);
      expect(indexAtFirstNotify, isNull);
      expect(indexingAtFirstNotify, isTrue);
      expect(controller.vault, isNotNull);
      expect(controller.note, isNotNull);
      expect(controller.source, isNotEmpty);
      expect(controller.index, isNull);

      storage.gate.complete();
      await waitUntil(() => controller.index != null);
      expect(controller.index?.notes, isEmpty);
      expect(await storage.exists(controller.note!), isFalse);
    },
  );

  test(
    'worker startup does not decode the cached index on the root isolate',
    () async {
      final storage = _IndexReadGatedStorage();
      await storage.writeText(AnthorumVaultPaths.settings, '{"version":5}');
      await storage.writeText(AnthorumVaultPaths.index, '{}');
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);

      await controller.openVault(
        const VaultEntry(id: 'worker-cache', name: 'Worker cache', path: '/db'),
        storage: storage,
      );

      expect(storage.indexReadStarted, isFalse);
      expect(controller.vault, isNotNull);
      expect(controller.note, isNotNull);
      expect(controller.index, isNull);

      storage.gate.complete();
      await waitUntil(() => controller.index != null);
    },
  );

  test(
    'a cold index waits for the first sync, which carries peer donors',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);

      // Stall the sync's remote listing so "sync still running" is a state we
      // can observe rather than a wall-clock race.
      server.armGate();
      await controller.openVault(
        VaultEntry(
          id: 'cold',
          name: 'Cold vault',
          path: '/not-used',
          cloud: server.config,
        ),
        storage: MemoryVault(),
        trigger: 'setup',
      );
      await server.gateReached.future;

      // Long enough that a rebuild started in parallel would have finished
      // against this in-memory vault. It has not started: with no usable
      // index on disk, the expensive pass is chained behind the sync that
      // would deliver another device's donor. The UI is already usable.
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(controller.vault, isNotNull);
      expect(controller.source, isNotEmpty);
      expect(
        controller.index,
        isNull,
        reason: 'the cold rebuild must not race the donor-carrying sync',
      );

      server.releaseGate.complete();
      await waitUntil(() => controller.index != null);
    },
  );

  for (final succeeded in [false, true]) {
    test(
      'cold startup sync $succeeded does not cancel a save-triggered scan',
      () async {
        final storage = GatedScanStorage();
        final controller = _GatedStartupSyncController();
        addTearDown(controller.dispose);
        addTearDown(storage.release);
        await controller.openVault(
          const VaultEntry(
            id: 'cold-race',
            name: 'Cold race',
            path: '/not-used',
            cloud: NextcloudConfig(
              serverUrl: 'https://example.invalid/vault',
              username: 'alice',
              password: 'secret',
            ),
          ),
          storage: storage,
          trigger: 'startup',
        );
        expect(controller.index, isNull);
        expect(controller.indexing, isTrue);
        controller.edit('${controller.source}\nEarly edit');
        expect(await controller.save(syncAfter: false), isTrue);
        storage.armGate();
        final scan = controller.refreshIndex();
        await storage.gateReached.future;
        controller.syncResult.complete(succeeded);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        // ponytail: mirror worker cancellation in-process until a worker fixture exists.
        if (controller.cancelRebuild) {
          storage.scanError = const IndexBuildCancelled();
        }
        storage.release();
        await scan;
        await waitUntil(
          () => controller.index != null && !controller.indexing,
        );
        expect(controller.index!.notesByPath, contains(controller.note));
        expect(controller.indexing, isFalse);
        expect(controller.cancelRebuild, isFalse);
        expect(controller.rebuildProgress, isNull);
      },
    );
  }

  test(
    'a cold vault stays indexing after cancellation until a reported error',
    () async {
      final storage = GatedScanStorage();
      final controller = _GatedStartupSyncController();
      addTearDown(controller.dispose);
      addTearDown(storage.release);
      await controller.openVault(
        const VaultEntry(
          id: 'cold-ui',
          name: 'Cold UI',
          path: '/not-used',
          cloud: NextcloudConfig(
            serverUrl: 'https://example.invalid/vault',
            username: 'alice',
            password: 'secret',
          ),
        ),
        storage: storage,
        trigger: 'startup',
      );
      controller.edit('${controller.source}\nSaved note');
      await controller.save(syncAfter: false);
      storage.armGate();
      final rebuild = controller.rebuildIndex();
      await storage.gateReached.future;
      await controller.rebuildIndex(); // Manual second tap still cancels.
      expect(controller.cancelRebuild, isTrue);
      storage.release();
      await rebuild;
      await Future<void>.delayed(Duration.zero);
      expect(controller.index, isNull);
      expect(controller.indexing, isTrue);
      expect(controller.cancelRebuild, isFalse);

      storage.scanError = StateError('unreadable vault');
      await controller.refreshIndex(always: true);
      expect(controller.status, startsWith('Index refresh failed:'));
      expect(controller.indexing, isFalse);

      storage.scanError = null;
      await controller.refreshIndex(always: true);
      expect(controller.index, isNotNull);
      expect(controller.indexing, isFalse);
      expect(controller.cancelRebuild, isFalse);
      controller.syncResult.complete(false);
    },
  );

  test(
    'worker warm startup scans while sync is pending and stops awaiting index',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final storage = MemoryVault();

      // First open with no cloud: leaves a current index.json behind.
      final warmup = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      await warmup.openVault(
        const VaultEntry(id: 'warm', name: 'Warm vault', path: '/not-used'),
        storage: storage,
      );
      await waitUntil(() => warmup.index != null);
      warmup.dispose();

      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);

      server.armGate();
      var awaitedIndex = false;
      controller.addListener(() {
        if (controller.awaitingIndex) awaitedIndex = true;
      });
      await controller.openVault(
        VaultEntry(
          id: 'warm',
          name: 'Warm vault',
          path: '/not-used',
          cloud: server.config,
        ),
        storage: storage,
        trigger: 'resume',
      );
      await server.gateReached.future;

      // The cache is current, so there is nothing a donor could add — the
      // rebuild runs concurrently with the sync exactly as it always did.
      await waitUntil(() => controller.index != null);
      expect(awaitedIndex, isTrue);
      expect(controller.syncing, isTrue);
      expect(controller.awaitingIndex, isFalse);
      expect(server.releaseGate.isCompleted, isFalse);
      server.releaseGate.complete();
    },
  );

  test(
    'startup foreground service has one owner and stops on success/failure',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      const channel = MethodChannel('org.anthorum.app/saf');
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final server = await GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      server.armGate();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        useForegroundService: true,
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        VaultEntry(
          id: 'foreground-success',
          name: 'Foreground success',
          path: '/not-used',
          cloud: server.config,
        ),
        storage: MemoryVault(),
        trigger: 'startup',
      );
      await server.gateReached.future;
      expect(
        calls.where((method) => method == 'startSyncForeground'),
        hasLength(1),
      );
      expect(await controller.syncNow(trigger: 'resume'), isFalse);
      expect(
        calls.where((method) => method == 'startSyncForeground'),
        hasLength(1),
      );
      server.releaseGate.complete();
      await waitUntil(() => !controller.syncing && !controller.rebuilding);
      expect(
        calls.where((method) => method == 'stopSyncForeground'),
        hasLength(1),
      );

      final failedServer = await GatedWebDavServer.start();
      addTearDown(() => failedServer.server.close(force: true));
      failedServer.propfindStatus = HttpStatus.internalServerError;
      final failed = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        useForegroundService: true,
      );
      addTearDown(failed.dispose);
      await failed.openVault(
        VaultEntry(
          id: 'foreground-failure',
          name: 'Foreground failure',
          path: '/not-used',
          cloud: failedServer.config,
        ),
        storage: MemoryVault(),
        trigger: 'startup',
      );
      await waitUntil(() => failed.index != null && !failed.syncing);
      expect(
        calls.where((method) => method == 'startSyncForeground'),
        hasLength(2),
      );
      expect(
        calls.where((method) => method == 'stopSyncForeground'),
        hasLength(2),
      );
    },
  );

  test(
    'cold startup publishes one index for transfer, unchanged, or failure',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);

      Future<int> openAndCount({
        required int status,
        Map<String, List<int>> files = const {},
      }) async {
        final server = await GatedWebDavServer.start();
        addTearDown(() => server.server.close(force: true));
        server.propfindStatus = status;
        for (final entry in files.entries) {
          server.files[entry.key] = entry.value;
          server.etags[entry.key] = '"${entry.key}-etag"';
        }
        final inspector = ScanInspector();
        var publications = 0;
        final controller = WorkspaceController(
          taskScheduler: TaskScheduler(),
          inspector: inspector,
          reconcileTasks: (_) async {
            publications++;
          },
        );
        addTearDown(controller.dispose);
        await controller.openVault(
          VaultEntry(
            id: 'cold-$status-${files.length}',
            name: 'Cold vault',
            path: '/not-used',
            cloud: server.config,
          ),
          storage: MemoryVault(),
          trigger: 'startup',
        );
        await waitUntil(
          () =>
              controller.index != null &&
              !controller.syncing &&
              !controller.rebuilding,
        );
        return publications;
      }

      expect(
        await openAndCount(
          status: 207,
          files: {'notes/remote.typ': utf8.encode('#let remote = true\n')},
        ),
        1,
        reason: 'transferred content is indexed by sync exactly once',
      );
      expect(
        await openAndCount(status: 207),
        1,
        reason: 'unchanged remote still gets one usable startup index',
      );
      expect(
        await openAndCount(status: HttpStatus.internalServerError),
        1,
        reason: 'pre-transfer failure still gets one usable startup index',
      );
    },
  );

  test(
    'registered Android vault is never recreated when access is empty',
    () async {
      final storage = MemoryVault();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);

      await controller.openVault(
        const VaultEntry(
          id: 'android',
          name: 'Android vault',
          path: '',
          storageKind: 'android-tree',
          treeUri: 'content://test/tree',
        ),
        storage: storage,
      );

      expect(controller.vault, isNull);
      expect(controller.status, startsWith('Open failed:'));
      expect(storage.directories, {''});
      expect(storage.files, isEmpty);
    },
  );

  test('startup daily does not need a database write', () async {
    final storage = MemoryVault();
    final database = AnthorumDatabase(NativeDatabase.memory());
    await database.customStatement('''
      CREATE TRIGGER reject_startup_note
      BEFORE INSERT ON nodes
      BEGIN SELECT RAISE(ABORT, 'forced database failure'); END
    ''');
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      database: Future.value(database),
      now: () => DateTime(2026, 7, 4, 12),
    );
    addTearDown(controller.dispose);
    addTearDown(database.close);

    await controller.openVault(
      const VaultEntry(id: 'startup-failure', name: 'Database', path: '/db'),
      storage: storage,
    );

    expect(controller.vault, isNotNull);
    expect(await storage.exists('daily/2026/07/2026-07-04.typ'), isFalse);
    expect(await database.select(database.nodes).get(), isEmpty);
  });
}

class _GatedStartupSyncController extends WorkspaceController {
  _GatedStartupSyncController()
    : super(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );

  final syncResult = Completer<bool>();

  @override
  Future<bool> syncNow({
    String trigger = 'manual',
    NextcloudConfig? configOverride,
    InitialSyncMode? initialMode,
    bool remoteChanged = false,
  }) => syncResult.future;

  @override
  void startCloudPolling() {}
}

class _GatedOpenStorage extends MemoryVault {
  Completer<void> reached = Completer<void>();
  Completer<void> _release = Completer<void>();
  bool _armed = false;
  bool failAfterGate = false;

  void arm() {
    reached = Completer<void>();
    _release = Completer<void>();
    _armed = true;
  }

  void release() {
    _armed = false;
    _release.complete();
  }

  @override
  Future<bool> exists(String path) async {
    if (_armed && path.endsWith('.typ')) {
      _armed = false;
      reached.complete();
      await _release.future;
      if (failAfterGate) throw const FileSystemException('old open failed');
    }
    return super.exists(path);
  }
}

/// A storage double whose recursive listing blocks until [gate] completes,
/// simulating a slow full-vault scan (e.g. Android SAF) so tests can observe
/// state while the background index rebuild is still in flight. Non-recursive
/// listing (used by the fast open path, e.g. sync-conflict lookup) is left
/// unblocked so `openVault` itself does not hang.
class _GatedStorage extends MemoryVault {
  final gate = Completer<void>();

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    if (recursive) await gate.future;
    return super.list(path: path, recursive: recursive);
  }
}

class _IndexReadGatedStorage extends _GatedStorage {
  bool indexReadStarted = false;

  @override
  Future<Uint8List> readBytes(String path) async {
    if (path == AnthorumVaultPaths.index) {
      indexReadStarted = true;
      await gate.future;
    }
    return super.readBytes(path);
  }
}

class _GatedMountStorage extends MemoryVault {
  final started = Completer<void>();
  final gate = Completer<void>();
  @override
  Future<bool> existsNow(String path) async {
    if (path.endsWith('mounts.json') || path.endsWith('mounts.local.json')) {
      if (!started.isCompleted) started.complete();
      await gate.future;
    }
    return super.existsNow(path);
  }
}

class _PackageGatedStorage extends MemoryVault {
  final reached = Completer<void>();
  final release = Completer<void>();
  bool armed = false;

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    if (armed && path == '_system/packages') {
      if (!reached.isCompleted) reached.complete();
      await release.future;
    }
    return super.list(path: path, recursive: recursive);
  }
}
