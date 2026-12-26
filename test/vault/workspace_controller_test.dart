import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:archive/archive.dart';
import 'package:anthorum_ui/github_client.dart';
import 'package:anthorum/github/mount_fetcher.dart';
import 'package:anthorum_core/anthorum_core.dart' show Mount, MountSource;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:drift/native.dart';
import 'package:anthorum_core/vault.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/database/revision_publisher.dart';
import 'package:anthorum/pdf/pdf_reader_store.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/sync_versions.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_lock.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_ui/kind_registry.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/vault.dart' show Vault, emptyDailyTemplate;
import '../support/awake_calls.dart';
import '../support/temp_dir.dart';

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('condition was not met in time');
    }
    await Future.delayed(const Duration(milliseconds: 5));
  }
}

const _classesUrl = 'https://example.org/classes.json';
const _labUrl = 'https://example.org/lab.ics';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('GitHub paths isolate vaults and repository refs', () async {
    final root = await Directory.systemTemp.createTemp('mount-paths');
    addTearDown(() => deleteTempDir(root));
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
      mountCacheDirectory: Directory('${root.path}/mounts'),
    );
    addTearDown(controller.dispose);
    Mount mount(String ref) => Mount(
      id: 'repo',
      name: 'Repo',
      source: MountSource(kind: 'github', repo: 'a/b', ref: ref),
      push: false,
    );
    Future<void> open(String id) async {
      final dir = Directory('${root.path}/$id');
      await controller.openVault(
        VaultEntry(id: id, name: id, path: dir.path),
        storage: LocalVaultStorage(dir),
      );
    }

    await open('one');
    final cacheOne = await controller.mountCache;
    final outboxOne = await controller.githubOutbox;
    final firstFetcher = await controller.mountFetcher;
    expect(cacheOne.path, '${root.path}/mounts/fe05bcdcdc49');
    expect(outboxOne.dir.path, '${root.path}/github-outbox/fe05bcdcdc49');
    await outboxOne.enqueue(
      mountId: 'repo',
      path: 'note.typ',
      baseSha: null,
      message: 'edit',
      device: 'test',
    );
    expect(mountCacheName(mount('main')), 'repo-3c48e66eac');
    expect(
      mountCacheName(mount('other')),
      isNot(mountCacheName(mount('main'))),
    );
    await open('two');
    expect((await controller.mountCache).path, isNot(cacheOne.path));
    final outboxTwo = await controller.githubOutbox;
    expect(outboxTwo.dir.path, isNot(outboxOne.dir.path));
    expect(await outboxTwo.entriesFor('repo'), isEmpty);
    expect(
      (await controller.mountFetcher).cache.path,
      isNot(firstFetcher.cache.path),
    );
  });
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
        inspector: _FakeInspector(),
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
        inspector: _FakeInspector(),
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
      inspector: _FakeInspector(),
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
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      controller.addListener(() => statuses.add(controller.status));
      await controller.openVault(entry, storage: storage);
      await _waitUntil(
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
      inspector: _FakeInspector(),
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
      inspector: _FakeInspector(),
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
      inspector: _FakeInspector(),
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
      inspector: _FakeInspector(),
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
  test('an index scan and a sync run keep the computer at work', () async {
    final directory = await Directory.systemTemp.createTemp('awake-');
    addTearDown(() => deleteTempDir(directory));
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
      databaseForVault: (_) async => null,
      useForegroundService: false,
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      VaultEntry(id: 'local', name: 'Local', path: directory.path),
      storage: LocalVaultStorage(directory),
    );
    await controller.refreshIndex(always: true);
    final calls = recordAwakeCalls();

    await controller.refreshIndex(always: true);
    await pumpEventQueue();
    expect(calls, ['begin Indexing', 'end']);

    calls.clear();
    controller.cloud = const NextcloudConfig(
      serverUrl: 'https://example.invalid/remote.php/dav/files/alice/Vault',
      username: 'alice',
      password: 'secret',
    );
    await controller.syncNow();
    await pumpEventQueue();
    expect(calls.first, 'begin Syncing');
    expect(calls.last, 'end');
    expect(
      calls.where((c) => c.startsWith('begin')).length,
      calls.where((c) => c == 'end').length,
    );
  });

  test('sync download rechecks bot vault compatibility', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final server = await _GatedWebDavServer.start();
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
      inspector: _FakeInspector(),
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
    server._files['notes/download.typ'] = utf8.encode('= Download');
    server._etags['notes/download.typ'] = '"download"';
    expect(await controller.syncNow(), isTrue);
    expect(controller.index!.notesByPath, isNot(contains('ext/bot/item.typ')));
    await manifest.writeAsString('{"schema":1}');
    server._files['notes/second.typ'] = utf8.encode('= Second');
    server._etags['notes/second.typ'] = '"second"';
    expect(await controller.syncNow(), isTrue);
    expect(controller.index!.notesByPath, contains('ext/bot/item.typ'));
  });
  test('save during refresh waits and keeps the edit', () async {
    final root = await Directory.systemTemp.createTemp('mount-race');
    addTearDown(() => deleteTempDir(root));
    final cache = Directory('${root.path}/mounts');
    final mountDir = Directory('${cache.path}/939bb46a04c3/repo-3c48e66eac');
    await mountDir.create(recursive: true);
    await File('${mountDir.path}/note.typ').writeAsString('original');
    await File('${mountDir.path}/.tylog-mount.json').writeAsString(
      jsonEncode({
        'sha': 'old',
        'blobs': {'note.typ': 'old-blob'},
      }),
    );
    final storage = LocalVaultStorage(Directory('${root.path}/vault'));
    final client = _GatedGitHub();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
      mountCacheDirectory: cache,
      githubClientFactory: (_) => client,
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      VaultEntry(id: 'local', name: 'Local', path: '${root.path}/vault'),
      storage: storage,
    );
    await storage.writeText(
      '_system/settings/mounts.json',
      jsonEncode([
        {
          'id': 'repo',
          'name': 'Repo',
          'source': {'kind': 'github', 'repo': 'a/b', 'ref': 'main'},
          'push': true,
        },
      ]),
    );
    await controller.reloadMounts(rescan: false);
    controller.replaceNote('ext/repo/note.typ', 'original');
    controller.edit('edited');
    final refresh = controller.refreshMount(controller.mounts.single);
    await client.started.future;
    var saved = false;
    final save = controller.save(syncAfter: false).then((result) {
      saved = true;
      return result;
    });
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(saved, isFalse);
    client.release.complete();
    await refresh;
    expect(await save, isTrue);
    expect(await File('${mountDir.path}/note.typ').readAsString(), 'edited');
    expect(
      await (await controller.githubOutbox).entriesFor('repo'),
      hasLength(1),
    );
  });
  test('push mount saves to cache and queues the cached blob sha', () async {
    final root = await Directory.systemTemp.createTemp('mount-push');
    addTearDown(() => deleteTempDir(root));
    final cache = Directory('${root.path}/mounts');
    final mountDir = Directory('${cache.path}/939bb46a04c3/repo-17a31e6abc');
    await mountDir.create(recursive: true);
    await File('${mountDir.path}/note.typ').writeAsString('original');
    await File('${mountDir.path}/.tylog-mount.json').writeAsString(
      jsonEncode({
        'blobs': {'note.typ': 'cached-sha'},
      }),
    );
    final vaultDir = Directory('${root.path}/vault');
    final storage = LocalVaultStorage(vaultDir);
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
      mountCacheDirectory: cache,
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
          'id': 'repo',
          'name': 'Repo',
          'source': {'kind': 'github', 'repo': 'a/b'},
          'push': true,
        },
      ]),
    );
    await controller.reloadMounts(rescan: false);
    controller.replaceNote('ext/repo/note.typ', 'original');
    expect(controller.noteIsExtension, isFalse);
    controller.edit('edited');
    expect(await controller.save(syncAfter: false), isTrue);
    expect(await File('${mountDir.path}/note.typ').readAsString(), 'edited');
    final entries = await (await controller.githubOutbox).entriesFor('repo');
    expect(entries, hasLength(1));
    expect(entries.single.path, 'note.typ');
    expect(entries.single.baseSha, 'cached-sha');
  });
  test(
    'kind registry loads on open, reloads peer edits, and clears on close',
    () async {
      final previous = kindRegistry.value;
      addTearDown(() => kindRegistry.value = previous);
      final storage = _MemoryStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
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

  test('scanned issues survive index publication and later refreshes', () async {
    final dir = await Directory.systemTemp.createTemp('issue-publication');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      VaultEntry(id: 'local', name: 'Local', path: dir.path),
      storage: storage,
    );
    await controller.refreshIndex(always: true);
    await storage.writeText(
      '_system/settings/ai.json',
      '{"tasks":{"enrich":{"markers":["fixit"]}}}',
    );
    await storage.writeText(
      'notes/project.typ',
      '#show: tylog.note.with(id: "project", title: "Project", kind: "project")',
    );
    await storage.writeText(
      'notes/log.typ',
      '- fixit #tylog.ref-note("project")[Project] bug',
    );
    await controller.refreshIndex(always: true);
    expect(controller.index!.issues.map((i) => i.marker), ['fixit']);
    expect(controller.index!.issueLines['notes/log.typ'], isNotEmpty);
    await controller.refreshIndex(always: true);
    expect(controller.index!.issues.map((i) => i.marker), ['fixit']);
  });

  test('worker publishes newly scanned issues to the controller', () async {
    final dir = await Directory.systemTemp.createTemp('worker-issues');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    await Vault(dir).ensureCreated();
    await storage.writeText(
      '_system/settings/ai.json',
      '{"tasks":{"enrich":{"markers":["fixit"]}}}',
    );
    await storage.writeText(
      'notes/project.typ',
      '#show: tylog.note.with(id: "project", title: "Project", kind: "project")',
    );
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    );
    addTearDown(() async {
      await controller.shutdown();
      controller.dispose();
    });
    await controller.openVault(
      VaultEntry(id: 'local', name: 'Local', path: dir.path),
    );
    expect(controller.vault, isNotNull, reason: controller.status);
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while ((controller.index == null || controller.indexing) &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(controller.index, isNotNull, reason: controller.status);
    await storage.writeText(
      'notes/log.typ',
      '- fixit #tylog.ref-note("project")[Project] bug',
    );
    await controller.refreshIndex(always: true);
    expect(controller.index!.issues.map((issue) => issue.marker), ['fixit']);
    expect(controller.index!.issueLines['notes/log.typ'], isNotEmpty);
  });

  test('autosave sync keeps the engine running offscreen', () async {
    final storage = _MemoryStorage();
    final calls = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
      call,
    ) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        AndroidTreeVaultStorage.channel,
        null,
      ),
    );
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
      useForegroundService: true,
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
      storage: storage,
    );
    await controller.refreshIndex(always: true);
    controller.cloud = const NextcloudConfig(
      serverUrl: 'https://example.invalid/remote.php/dav/files/alice/Vault',
      username: 'alice',
      password: 'secret',
    );
    await HttpOverrides.runZoned(() async {
      expect(await controller.syncNow(trigger: 'autosave'), isTrue);
    }, createHttpClient: (_) => _ResolveHttpClient());
    expect(
      calls.where((method) => method == 'startSyncForeground'),
      hasLength(1),
    );
    expect(
      calls.where((method) => method == 'stopSyncForeground'),
      hasLength(1),
    );
  });

  test(
    'background sync never requests a foreground service and saves edits',
    () async {
      final storage = _MemoryStorage();
      final calls = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
        call,
      ) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          AndroidTreeVaultStorage.channel,
          null,
        ),
      );
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
        useForegroundService: true,
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
        storage: storage,
      );
      await controller.refreshIndex(always: true);
      controller.edit('${controller.source}\nLast edit');
      controller.cloud = const NextcloudConfig(
        serverUrl: 'https://example.invalid/remote.php/dav/files/alice/Vault',
        username: 'alice',
        password: 'secret',
      );
      await HttpOverrides.runZoned(() async {
        expect(await controller.syncNow(trigger: 'background'), isTrue);
      }, createHttpClient: (_) => _ResolveHttpClient());
      expect(calls, isNot(contains('startSyncForeground')));
      expect(await storage.readText(controller.note!), contains('Last edit'));
      expect(controller.dirty, isFalse);
    },
  );

  test('no ETag older remote timestamp downloads changed bytes', () async {
    const path = 'notes/restored.typ';
    const before =
        '#show: tylog.note.with(id: "restored", title: "Restored")\nBefore';
    const after =
        '#show: tylog.note.with(id: "restored", title: "Restored")\nAfter';
    final storage = _MemoryStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
      storage: storage,
    );
    await controller.refreshIndex(always: true);
    await storage.writeText(path, before);
    await storage.writeText(
      '.anthorum/sync_state.json',
      jsonEncode({
        'cursors': {
          path: {
            'localSha256': sha256.convert(utf8.encode(before)).toString(),
            'remoteMillis': DateTime.utc(2030).millisecondsSinceEpoch,
          },
        },
      }),
    );
    controller.cloud = const NextcloudConfig(
      serverUrl: 'https://example.invalid/remote.php/dav/files/alice/Vault',
      username: 'alice',
      password: 'secret',
    );
    await HttpOverrides.runZoned(() async {
      expect(await controller.syncNow(), isTrue);
    }, createHttpClient: (_) => _ResolveHttpClient(remoteBody: after));
    expect(await storage.readText(path), after);
  });

  test('divergent annotation sync reports its entity for attention', () async {
    final db = AnthorumDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final pdf = await persistPdfReaderExtraction(
      database: db,
      path: 'papers/a.pdf',
      bytes: const [37, 80, 68, 70, 45, 49],
      pageTexts: const ['Alpha'],
    );
    await savePdfReaderSelection(
      database: db,
      extraction: pdf,
      page: 0,
      localStart: 0,
      localEnd: 5,
    );
    late List<int> bytes;
    await RevisionPublisher(
      db,
    ).materialize(write: (_, value) async => bytes = value);
    final json = jsonDecode(utf8.decode(bytes)) as Map;
    (json['revision'] as Map)['id'] = 'divergent-annotation';
    final storage = _MemoryStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
      databaseForVault: (_) async => db,
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
      storage: storage,
    );
    await controller.refreshIndex(always: true);
    const path = '_system/revisions/divergent.json';
    await storage.writeBytes(path, utf8.encode(jsonEncode(json)));
    controller.cloud = const NextcloudConfig(
      serverUrl: 'https://example.invalid/remote.php/dav/files/alice/Vault',
      username: 'alice',
      password: 'secret',
    );
    await HttpOverrides.runZoned(() async {
      expect(await controller.syncNow(), isTrue);
    }, createHttpClient: (_) => _ResolveHttpClient());
    expect(controller.status, 'Needs attention');
    // A forked revision history is reported via status only; it is not a failed sync.
    expect(controller.syncError, isNull);
    expect(await storage.exists(path), isTrue);
  });

  test(
    'calendar bodies cache offline, refresh after six hours, and materialize once',
    () async {
      final storage = _MemoryStorage();
      var now = DateTime(2026, 10, 8);
      var calls = 0;
      var offline = false;
      var course = 'Ética';
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
        now: () => now,
        fetchFeed: (url) async {
          calls++;
          if (offline) throw const SocketException('offline');
          if (url == _labUrl) return 'BEGIN:VCALENDAR\nEND:VCALENDAR';
          return jsonEncode([
            {
              'date': '2026-10-08',
              'start': '19:00',
              'end': '21:00',
              'course': course,
              'groups': ['MCIA003N01'],
              'teachers': ['Ana'],
              'rooms': ['020'],
            },
          ]);
        },
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'events', name: 'Events', path: '/events'),
        storage: storage,
      );
      await storage.writeText(
        Vault.settingsPath,
        jsonEncode({
          'calendars': {
            'classesUrl': _classesUrl,
            'group': 'MCIA003N01',
            'labUrl': _labUrl,
          },
        }),
      );
      await controller.refreshCalendarFeeds();
      expect(calls, 2);
      final event = controller.feedEvents.single;
      expect(
        controller.calendar.any((item) => item.notePath == event.path),
        isTrue,
      );
      expect(controller.calendarDayMarks.refs, contains('2026-10-08'));
      expect(await storage.exists(event.path), isFalse);
      await Future.wait([
        controller.materializeEvent(event.path),
        controller.materializeEvent(event.path),
      ]);
      await storage.writeText(
        event.path,
        '${await storage.readText(event.path)}\nMy class notes',
      );
      await controller.materializeEvent(event.path);
      expect(await storage.readText(event.path), contains('My class notes'));
      await controller.refreshCalendarFeeds();
      expect(calls, 2);
      offline = true;
      now = now.add(const Duration(hours: 6));
      await controller.refreshCalendarFeeds();
      expect(calls, 4);
      expect(controller.feedEvents.single.id, event.id);
      offline = false;
      course = 'Another course';
      await controller.refreshCalendarFeeds(force: true);
      final source = await storage.readText(event.path);
      expect(source, contains('cancelled'));
      expect(source, contains('My class notes'));
      await controller.shutdown();
    },
  );

  test('migrates legacy calendar keys without changing event ids', () async {
    final storage = _MemoryStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
      fetchFeed: (url) async => url == _labUrl
          ? 'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:lab-1\nDTSTART:20261008T190000\nSUMMARY:Lab\nEND:VEVENT\nEND:VCALENDAR'
          : jsonEncode([
              {
                'date': '2026-10-08',
                'start': '19:00',
                'end': '21:00',
                'course': 'Class',
                'groups': ['G1'],
              },
            ]),
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'migration', name: 'Migration', path: '/migration'),
      storage: storage,
    );
    await storage.writeText(
      Vault.settingsPath,
      jsonEncode({
        'calendars': {
          'classesUrl': _classesUrl,
          'group': 'G1',
          'labUrl': _labUrl,
        },
      }),
    );
    await controller.refreshCalendarFeeds(force: true);
    final ids = {for (final event in controller.feedEvents) event.id};
    expect(controller.calendarSettings['feeds'], hasLength(2));
    expect(controller.calendarSettings['feeds'][0]['id'], 'classes');
    expect(controller.calendarSettings['feeds'][1]['id'], 'lab');
    expect(
      ids,
      contains(
        sha1
            .convert(utf8.encode('2026-10-08|19:00|Class|G1'))
            .toString()
            .substring(0, 16),
      ),
    );
    expect(ids, contains('lab-1'));
  });

  test('two ICS feeds and one IADE feed are fetched and merged', () async {
    final storage = _MemoryStorage();
    final urls = <String>[];
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
      fetchFeed: (url) async {
        urls.add(url);
        if (url.endsWith('one.ics')) {
          return 'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:one\nDTSTART:20261008T190000\nSUMMARY:One\nEND:VEVENT\nEND:VCALENDAR';
        }
        if (url.endsWith('two.ics')) {
          return 'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:two\nDTSTART:20261009T190000\nSUMMARY:Two\nEND:VEVENT\nEND:VCALENDAR';
        }
        return jsonEncode([
          {
            'date': '2026-10-10',
            'start': '19:00',
            'end': '20:00',
            'course': 'Class',
            'groups': ['G1'],
          },
        ]);
      },
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'three', name: 'Three', path: '/three'),
      storage: storage,
    );
    await storage.writeText(
      Vault.settingsPath,
      jsonEncode({
        'calendars': {
          'feeds': [
            {
              'id': 'one',
              'kind': 'ics',
              'name': 'One',
              'url': 'https://example.org/one.ics',
              'hours': 6,
            },
            {
              'id': 'two',
              'kind': 'ics',
              'name': 'Two',
              'url': 'https://example.org/two.ics',
              'hours': 6,
            },
            {
              'id': 'classes',
              'kind': 'iade-timetable',
              'name': 'Classes',
              'url': _classesUrl,
              'hours': 6,
              'group': 'G1',
            },
          ],
        },
      }),
    );
    await controller.refreshCalendarFeeds(force: true);
    expect(urls, [
      'https://example.org/one.ics',
      'https://example.org/two.ics',
      _classesUrl,
    ]);
    expect(
      controller.feedEvents.map((event) => event.title),
      containsAll(['One', 'Two', 'Class']),
    );
  });

  test('deleting a feed drops its cached events', () async {
    final storage = _MemoryStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
      fetchFeed: (url) async =>
          'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:${url.endsWith('one.ics') ? 'one' : 'two'}\nDTSTART:20261008T190000\nSUMMARY:${url.endsWith('one.ics') ? 'One' : 'Two'}\nEND:VEVENT\nEND:VCALENDAR',
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'delete', name: 'Delete', path: '/delete'),
      storage: storage,
    );
    await storage.writeText(
      Vault.settingsPath,
      jsonEncode({
        'calendars': {
          'feeds': [
            {
              'id': 'one',
              'kind': 'ics',
              'name': 'One',
              'url': 'https://example.org/one.ics',
              'hours': 6,
            },
            {
              'id': 'two',
              'kind': 'ics',
              'name': 'Two',
              'url': 'https://example.org/two.ics',
              'hours': 6,
            },
          ],
        },
      }),
    );
    await controller.refreshCalendarFeeds(force: true);
    expect(controller.feedEvents, hasLength(2));
    await controller.configureCalendars({
      'feeds': [
        {
          'id': 'one',
          'kind': 'ics',
          'name': 'One',
          'url': 'https://example.org/one.ics',
          'hours': 6,
        },
      ],
    });
    expect(controller.feedEvents.map((event) => event.id), ['one:one']);
  });

  for (final legacy in [false, true]) {
    test(
      legacy
          ? 'calendar feeds keep URLs saved in the feed cache (upgrade)'
          : 'fresh vault fetches no calendar feeds',
      () async {
        final storage = _MemoryStorage();
        final urls = <String>[];
        final controller = WorkspaceController(
          taskScheduler: TaskScheduler(),
          inspector: _FakeInspector(),
          reconcileTasks: (_) async {},
          fetchFeed: (url) async {
            urls.add(url);
            return url == _labUrl ? 'BEGIN:VCALENDAR\nEND:VCALENDAR' : '[]';
          },
        );
        addTearDown(controller.dispose);
        await controller.openVault(
          const VaultEntry(id: 'feeds', name: 'Feeds', path: '/feeds'),
          storage: storage,
        );
        if (legacy) {
          await storage.writeText(
            Vault.settingsPath,
            jsonEncode({
              'calendars': {
                'cache': {
                  'classes': {'url': _classesUrl, 'body': '[]'},
                  'lab': {'url': _labUrl, 'body': ''},
                },
              },
            }),
          );
        }
        await controller.refreshCalendarFeeds(force: true);
        expect(urls, legacy ? [_classesUrl, _labUrl] : isEmpty);
        await controller.shutdown();
      },
    );
  }

  test('a legacy feed whose URL was cleared stays off', () async {
    final storage = _MemoryStorage();
    final urls = <String>[];
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
      now: () => DateTime(2026, 10, 8),
      fetchFeed: (url) async {
        urls.add(url);
        return '[]';
      },
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'off', name: 'Off', path: '/off'),
      storage: storage,
    );
    await storage.writeText(
      Vault.settingsPath,
      jsonEncode({
        'calendars': {
          'classesUrl': '',
          'labUrl': '',
          'group': 'G1',
          'cache': {
            'classes': {
              'url': _classesUrl,
              'fetched': '2026-10-08T00:00:00.000',
              'body': jsonEncode([
                {
                  'date': '2026-10-08',
                  'start': '19:00',
                  'end': '21:00',
                  'course': 'Old class',
                  'groups': ['G1'],
                },
              ]),
            },
          },
        },
      }),
    );
    await controller.refreshCalendarFeeds(force: true);
    expect(urls, isEmpty);
    expect(controller.feedEvents, isEmpty);
    await controller.shutdown();
  });

  test('calendar settings prefer local files', () async {
    final storage = _MemoryStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
      now: () => DateTime(2026, 10, 8),
      fetchFeed: (url) async => jsonEncode([
        for (final group in ['G1', 'G2'])
          {
            'date': '2026-10-08',
            'start': '19:00',
            'end': '21:00',
            'course': 'Class $group',
            'groups': [group],
          },
      ]),
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'shared', name: 'Shared', path: '/shared'),
      storage: storage,
    );
    // This device only has an old cache (no group saved): on its own it
    // would migrate an unfiltered feed. The synced list must win.
    await storage.writeText(
      Vault.settingsPath,
      jsonEncode({
        'calendars': {
          'cache': {
            'classes': {'url': _classesUrl, 'body': '[]'},
          },
        },
      }),
    );
    await storage.writeText(
      '_system/settings/calendars.json',
      jsonEncode({
        'feeds': [
          {
            'id': 'classes',
            'kind': 'iade-timetable',
            'name': 'IADE classes',
            'url': _classesUrl,
            'group': 'G1',
          },
        ],
      }),
    );
    await controller.refreshCalendarFeeds(force: true);
    expect(controller.feedEvents.map((e) => e.title), ['Class G1']);

    final original = await storage.readText('_system/settings/calendars.json');
    await storage.writeText(
      '_system/settings/calendars.local.json',
      '{"feeds":[]}',
    );
    await controller.refreshCalendarFeeds(force: true);
    expect(controller.feedEvents, isEmpty);
    await controller.configureCalendars({'feeds': const []});
    expect(await storage.readText('_system/settings/calendars.json'), original);
    expect(
      jsonDecode(
        await storage.readText('_system/settings/calendars.local.json'),
      )['feeds'],
      isEmpty,
    );
    await storage.delete('_system/settings/calendars.local.json');
    await controller.refreshCalendarFeeds(force: true);
    expect(controller.feedEvents.map((e) => e.title), ['Class G1']);

    await controller.configureCalendars({'feeds': const []});
    final shared = jsonDecode(
      await storage.readText('_system/settings/calendars.json'),
    );
    expect(shared['feeds'], isEmpty);
    expect(controller.feedEvents, isEmpty);
    await controller.shutdown();
  });

  final defaultRetryDelays = NextcloudSync.connectionRetryDelays;
  final defaultBusyRetryDelays = NextcloudSync.busyRetryDelays;
  setUp(() {
    NextcloudSync.connectionRetryDelays = const [Duration.zero];
    NextcloudSync.busyRetryDelays = const [Duration.zero];
  });
  tearDown(() => NextcloudSync.busyRetryDelays = defaultBusyRetryDelays);
  tearDown(() => NextcloudSync.connectionRetryDelays = defaultRetryDelays);

  test(
    'late open success and failure cannot replace the newer vault',
    () async {
      final oldStorage = _GatedOpenStorage();
      final newStorage = _MemoryStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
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
        storage: _MemoryStorage(),
      );
      failingStorage.release();
      await failedOpen;
      expect(controller.entry?.id, 'newer');
    },
  );

  test(
    'late sync success and failure cannot clear newer vault state',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      Future<void> run({required bool fail}) async {
        final server = await _GatedWebDavServer.start();
        addTearDown(() => server.server.close(force: true));
        server.propfindStatus = 207;
        final controller = WorkspaceController(
          taskScheduler: TaskScheduler(),
          inspector: _FakeInspector(),
          reconcileTasks: (_) async {},
        );
        addTearDown(controller.dispose);
        await controller.openVault(
          const VaultEntry(id: 'old-sync', name: 'Old', path: '/old'),
          storage: _MemoryStorage(),
        );
        await _waitUntil(
          () => controller.index != null && !controller.rebuilding,
        );
        controller.cloud = server.config;
        expect(await controller.syncNow(trigger: 'setup'), isTrue);
        server.propfindStatus = fail ? HttpStatus.internalServerError : 207;
        server.armGate();
        final oldSync = controller.syncNow(trigger: 'manual');
        await server.gateReached.future;
        await controller.openVault(
          const VaultEntry(id: 'new-sync', name: 'New', path: '/new'),
          storage: _MemoryStorage(),
        );
        server.releaseGate.complete();
        await oldSync.timeout(const Duration(seconds: 1));
        expect(controller.entry?.id, 'new-sync');
        expect(controller.syncing, isFalse);
        expect(controller.syncError, isNull);
      }

      await run(fail: false);
      await run(fail: true);
    },
  );

  test(
    'late scan settles after close without publishing old index state',
    () async {
      final storage = _GatedScanStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'scan', name: 'Scan', path: '/scan'),
        storage: storage,
      );
      await _waitUntil(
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
      final storage = _MemoryStorage();
      final inspector = _FakeInspector();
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

      await _waitUntil(() => controller.index != null);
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
    'mutateNote preserves a newer open edit during its gated save',
    () async {
      final storage = _GatedWriteStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'mutate-open', name: 'Mutate', path: '/mutate'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      final path = controller.note!;
      storage.armWrite();
      final mutation = controller.mutateNote(
        path,
        (value) => '$value\nmutated',
      );
      await storage.gateReached.future;
      controller.edit('${controller.source}\nnewer');
      storage.releaseWrite();
      expect(await mutation, isFalse);
      expect(controller.dirty, isTrue);
      expect(controller.source, endsWith('newer'));
      await controller.save(syncAfter: false);
      expect(await storage.readText(path), endsWith('newer'));
    },
  );

  test('mutateNote serializes delayed closed-note read-modify-write', () async {
    final storage = _MemoryStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'mutate-closed', name: 'Mutate', path: '/mutate'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);
    final path = 'notes/closed.typ';
    await storage.writeText(path, 'base');
    final first = controller.mutateNote(path, (value) => '$value\nfirst');
    final second = controller.mutateNote(path, (value) => '$value\nsecond');
    expect(await Future.wait([first, second]), [true, true]);
    expect(await storage.readText(path), 'base\nfirst\nsecond');
  });

  // W55.T63: a writer that decides to change nothing (a refused row, a
  // no-op) must not touch the file: no new file time, no sync.
  test('mutateNote with an unchanged result writes nothing', () async {
    final storage = _MemoryStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'mutate-noop', name: 'Noop', path: '/noop'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);
    const path = 'notes/closed.typ';
    await storage.writeText(path, 'base');
    storage.writes.clear();

    expect(await controller.mutateNote(path, (value) => value), isTrue);
    expect(storage.writes.where((written) => written == path), isEmpty);

    expect(await controller.mutateNote(path, (value) => '$value!'), isTrue);
    expect(storage.writes.where((written) => written == path), hasLength(1));
    expect(await storage.readText(path), 'base!');
  });

  test(
    'queued old-vault mutation cannot write the replacement vault',
    () async {
      final oldStorage = _GatedWriteStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'mutation-old', name: 'Old', path: '/old'),
        storage: oldStorage,
      );
      await _waitUntil(() => controller.index != null);
      final path = controller.note!;
      oldStorage.armWrite();
      final first = controller.mutateNote(path, (value) => '$value\nfirst');
      await oldStorage.gateReached.future;
      final queued = controller.mutateNote(path, (value) => '$value\nqueued');
      final newStorage = _MemoryStorage();
      final replacement = controller.openVault(
        const VaultEntry(id: 'mutation-new', name: 'New', path: '/new'),
        storage: newStorage,
      );
      oldStorage.releaseWrite();
      await Future.wait([first, queued, replacement]);
      expect(controller.entry?.id, 'mutation-new');
      expect(await newStorage.exists(path), isFalse);
      expect(controller.source, isNot(contains('queued')));
    },
  );

  test(
    'task mutations preserve recurring behavior and surface bad IDs',
    () async {
      final storage = _MemoryStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'task-mutate', name: 'Tasks', path: '/tasks'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      const path = 'notes/tasks.typ';
      await storage.writeText(
        path,
        '#tylog.task(id: "once", text: "One", status: "todo")\n'
        '#tylog.task(id: "repeat", text: "Repeat", recurrence: "weekly", '
        'status: "todo")\n',
      );
      expect(
        await controller.mutateNote(
          path,
          (source) => replaceTaskStatus(source, 'once', 'done'),
        ),
        isTrue,
      );
      expect(
        await controller.mutateNote(
          path,
          (source) =>
              completeTaskOccurrence(source, 'repeat', '2026-09-09T00:00:00Z'),
        ),
        isTrue,
      );
      final updated = await storage.readText(path);
      expect(updated, contains('status: "done"'));
      expect(updated, contains('2026-09-09T00:00:00Z'));
      expect(
        () => controller.mutateNote(
          path,
          (source) => replaceTaskStatus(source, 'missing', 'done'),
        ),
        throwsStateError,
      );
      await controller.mutateNote(
        path,
        (source) =>
            '$source'
            '#tylog.task(id: "duplicate", text: "Two", status: "todo")\n'
            '#tylog.task(id: "duplicate", text: "Three", status: "todo")\n',
      );
      expect(
        () => controller.mutateNote(
          path,
          (source) => replaceTaskStatus(source, 'duplicate', 'done'),
        ),
        throwsStateError,
      );
    },
  );

  test('mutateNote propagates a storage write failure', () async {
    final storage = _FailingWriteStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'task-failure', name: 'Tasks', path: '/tasks'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);
    const path = 'notes/fail.typ';
    await storage.writeText(path, 'base');
    storage.failWrites = true;
    expect(
      () => controller.mutateNote(path, (source) => '$source\nchanged'),
      throwsA(isA<FileSystemException>()),
    );
  });

  test(
    'editor opens before packages and old vault cannot publish them',
    () async {
      final slow = _PackageGatedStorage();
      final other = _MemoryStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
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
      final storage = _MemoryStorage();
      final bytes = Uint8List.fromList(utf8.encode('#let hi() = "hello"\n'));
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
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
      await _waitUntil(
        () => controller.index != null && !controller.rebuilding,
      );
      await storage.writeBytes('_system/packages/foo/1.0.0/lib.typ', bytes);
      await controller.openVault(entry, storage: storage);
      await _waitUntil(
        () => controller.index != null && !controller.rebuilding,
      );

      await _waitUntil(() => controller.typstPackagesReady);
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
        inspector: _FakeInspector(),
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
      await _waitUntil(() => controller.index != null);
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
      await _waitUntil(() => controller.index != null);
    },
  );

  test(
    'a cold index waits for the first sync, which carries peer donors',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await _GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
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
        storage: _MemoryStorage(),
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
      await _waitUntil(() => controller.index != null);
    },
  );

  for (final succeeded in [false, true]) {
    test(
      'cold startup sync $succeeded does not cancel a save-triggered scan',
      () async {
        final storage = _GatedScanStorage();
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
        await _waitUntil(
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
      final storage = _GatedScanStorage();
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
      final server = await _GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final storage = _MemoryStorage();

      // First open with no cloud: leaves a current index.json behind.
      final warmup = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      await warmup.openVault(
        const VaultEntry(id: 'warm', name: 'Warm vault', path: '/not-used'),
        storage: storage,
      );
      await _waitUntil(() => warmup.index != null);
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
      await _waitUntil(() => controller.index != null);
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

      final server = await _GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      server.armGate();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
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
        storage: _MemoryStorage(),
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
      await _waitUntil(() => !controller.syncing && !controller.rebuilding);
      expect(
        calls.where((method) => method == 'stopSyncForeground'),
        hasLength(1),
      );

      final failedServer = await _GatedWebDavServer.start();
      addTearDown(() => failedServer.server.close(force: true));
      failedServer.propfindStatus = HttpStatus.internalServerError;
      final failed = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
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
        storage: _MemoryStorage(),
        trigger: 'startup',
      );
      await _waitUntil(() => failed.index != null && !failed.syncing);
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
        final server = await _GatedWebDavServer.start();
        addTearDown(() => server.server.close(force: true));
        server.propfindStatus = status;
        for (final entry in files.entries) {
          server._files[entry.key] = entry.value;
          server._etags[entry.key] = '"${entry.key}-etag"';
        }
        final inspector = _FakeInspector();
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
          storage: _MemoryStorage(),
          trigger: 'startup',
        );
        await _waitUntil(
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

  test('the link resolver exists as soon as the index does, at open', () async {
    // The mention-chip icon path (_resolveKind) resolves links on every span
    // rebuild. It used to build a whole-vault LinkResolver per chip; it now reads
    // the retained one, so that one must exist the moment `index` does — not
    // after the first scan lands. openVault's fast path assigns index from
    // index.json and does not go through _retainIndex, so it is the gap that
    // mattered: the editor renders chips during exactly that window.
    final storage = _MemoryStorage();

    // First open leaves a current index.json behind.
    final warmup = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    await warmup.openVault(
      const VaultEntry(id: 'warm', name: 'Warm vault', path: '/not-used'),
      storage: storage,
    );
    await _waitUntil(() => warmup.index != null);
    warmup.dispose();

    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'warm', name: 'Warm vault', path: '/not-used'),
      storage: storage,
    );

    // Deliberately no _waitUntil on the scan: this asserts the state right after
    // the fast path, which is the whole point.
    expect(controller.index, isNotNull);
    expect(controller.linkResolver, isNotNull);

    controller.close('done');
    expect(
      controller.linkResolver,
      isNull,
      reason: 'a closed vault must not leave a resolver answering for it',
    );
  });

  test(
    'index-derived state is computed once per index, not per build',
    () async {
      final storage = _MemoryStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);

      await controller.openVault(
        const VaultEntry(id: 'derived', name: 'Derived', path: '/not-used'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      await controller.rebuildIndex();
      expect(
        controller.communities,
        isNull,
        reason: 'indexing alone should not compute communities',
      );
      await controller.refreshDerived();
      expect(controller.communities, isNotNull);

      final revisionAfterOpen = controller.indexRevision;
      expect(revisionAfterOpen, greaterThan(0));
      expect(controller.linkResolver, isNotNull);
      final derived = controller.communities;

      // Re-deriving at the same revision is a no-op: the object is reused, not
      // recomputed. This is what stops the shell paying for it on every notify.
      await controller.refreshDerived();
      expect(identical(controller.communities, derived), isTrue);

      // A real rebuild bumps the revision even though _retainIndex hands back
      // the *same* VaultIndex object — the reason the cache cannot key on
      // index identity.
      final indexBefore = controller.index;
      await controller.rebuildIndex();
      await _waitUntil(() => controller.indexRevision > revisionAfterOpen);
      expect(
        identical(controller.index, indexBefore),
        isTrue,
        reason: 'the index is retained in place, so identity never changes',
      );
      await controller.refreshDerived();
      expect(controller.communities, isNotNull);
      expect(identical(controller.communities, derived), isFalse);
    },
  );

  // `calendar` walks every note twice and sorts; `calendarDayMarks` walks the
  // result again. Both used to run inside the shell's `build()` — guarded only
  // by "a daily note is open", i.e. how the app launches — so they re-ran on
  // every autosave, sync tick and tab tap.
  test('calendar is derived once per index, not per build', () async {
    final storage = _MemoryStorage();
    // Lazy daily creation requires an explicit persisted note fixture.
    await Vault.withStorage(storage).ensureCreated();
    const daily = 'daily/2026/10/2026-10-05.typ';
    await storage.writeText(daily, '${emptyDailyTemplate(daily)}Fixture body');
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);

    await controller.openVault(
      const VaultEntry(id: 'cal', name: 'Cal', path: '/not-used'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);

    final calendar = controller.calendar;
    final marks = controller.calendarDayMarks;
    // Non-empty first: `calendar` is non-nullable and defaults to `const []`,
    // so `isNotNull` was dead and identity between two `const []`s is trivially
    // true — the assertions below only mean something once there is something
    // to reuse.
    expect(calendar, isNotEmpty);
    expect(marks.daily, isNotEmpty);
    expect(
      identical(controller.calendar, calendar),
      isTrue,
      reason:
          'reading it again must not recompute — that was the per-frame bug',
    );
    expect(identical(controller.calendarDayMarks, marks), isTrue);
    // This identity is the whole contract. VaultIndex.calendar walks every
    // note twice, allocates per daily, per date ref and per due task, and
    // sorts the result — 20-40 ms on a 6,200-note vault — and it used to run
    // inside the shell build(), so every autosave, sync tick and tab tap paid
    // it. Caching it here is what fixed that, and reusing the same instance is
    // how you can tell it is still cached.

    // A rebuild republishes it, even though the index object is retained.
    final revision = controller.indexRevision;
    await controller.rebuildIndex();
    await _waitUntil(() => controller.indexRevision > revision);
    expect(
      identical(controller.calendar, calendar),
      isFalse,
      reason: 'a new index revision must republish the derived calendar',
    );

    // Closing a vault must not leave the previous vault's calendar behind.
    controller.close('closed');
    expect(controller.calendar, isEmpty);
    expect(controller.communities, isNull);
  });

  test('a derivation landing after dispose does not throw', () async {
    final storage = _MemoryStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    await controller.openVault(
      const VaultEntry(id: 'disposed', name: 'Disposed', path: '/not-used'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);

    // Kick off a derivation and tear the controller down underneath it, the
    // way closing a vault or a hot restart does.
    final pending = controller.refreshDerived();
    controller.dispose();
    await expectLater(pending, completes);
  });

  test(
    'registered Android vault is never recreated when access is empty',
    () async {
      final storage = _MemoryStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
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
      expect(storage._directories, {''});
      expect(storage._files, isEmpty);
    },
  );

  test(
    'a scan that changes nothing does not rewrite the search index',
    () async {
      // The search index is ~43 MB of JSON encoded to ~12 MB of gzip.
      // buildStorage returns the *same instance* when every note hit the cache,
      // so identity is an exact "nothing to write" test. The worker path has
      // always had that guard; this in-process path - the one the suite
      // overwhelmingly exercises - and the Android background service did not,
      // so every no-op scan rewrote the whole file.
      final storage = _MemoryStorage();
      // Lazy daily creation requires an explicit persisted note fixture.
      await Vault.withStorage(storage).ensureCreated();
      const daily = 'daily/2026/10/2026-10-05.typ';
      await storage.writeText(
        daily,
        '${emptyDailyTemplate(daily)}Fixture body',
      );
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      await controller.refreshIndex(always: true);

      // Positive control first: without it this test passes vacuously if the
      // search index is never written at all, or if the filename changes.
      expect(
        storage.writes.where((path) => path.contains('search-index')),
        isNotEmpty,
        reason: 'the first build must actually write one',
      );

      storage.writes.clear();
      await controller.refreshIndex(always: true);

      expect(
        storage.writes.where((path) => path.contains('search-index')),
        isEmpty,
        reason: 'nothing changed, so there is nothing to write',
      );
    },
  );

  test('a bulk resolve clears every record it covers', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);

    final server = await _GatedWebDavServer.start();
    addTearDown(() => server.server.close(force: true));
    final storage = _MemoryStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);
    await controller
        .refreshIndex(always: true)
        .timeout(const Duration(seconds: 5));
    controller.cloud = server.config;

    for (final name in ['a', 'b', 'c']) {
      await storage.writeText('notes/$name.typ', 'local $name');
      await createSyncConflict(
        controller.vault!,
        'notes/$name.typ',
        localBytes: utf8.encode('local $name'),
        // Nextcloud deleted, this device changed - a real conflict shape, and
        // the one this fake server can represent without a prior upload.
        remoteBytes: null,
      );
    }
    await controller.refreshSyncConflicts();
    expect(controller.syncConflicts, hasLength(3));

    final resolved = await controller.resolveAllConflicts(
      SyncConflictResolution.keepLocal,
    );

    expect(resolved, 3);
    expect(controller.syncConflicts, isEmpty);
    expect(controller.syncError, isNull);
    // Every local copy won, and each was uploaded once.
    for (final name in ['a', 'b', 'c']) {
      expect(server.uploaded, contains('notes/$name.typ'));
      expect(await storage.readText('notes/$name.typ'), 'local $name');
    }
  });

  test('a failed save is reported even if the user kept typing', () async {
    // The revision guard was on the failure branch too, so a save that failed
    // while the user typed one more character was discarded: no status, no
    // notify, and the autosave timer already cancelled. The edit was gone with
    // the UI still showing a save as pending.
    final storage = _FailingWriteStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);

    controller.edit('#import "/_system/tylog.typ" as tylog\n// first\n');
    storage.failWrites = true;
    final saving = controller.save();
    // The user types again while the write is in flight, moving the revision.
    controller.edit('#import "/_system/tylog.typ" as tylog\n// second\n');
    expect(await saving, isFalse);

    expect(
      controller.status,
      contains('Save failed'),
      reason: 'a write that never landed must say so',
    );
    expect(
      controller.dirty,
      isTrue,
      reason: 'still unsaved, so idle maintenance retries it',
    );
  });

  test('a failed save is tried again without another edit', () async {
    final storage = _FailingWriteStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    )..saveRetry = const Duration(milliseconds: 50);
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);

    controller.edit('#import "/_system/tylog.typ" as tylog\n// kept\n');
    storage.failWrites = true;
    expect(await controller.save(), isFalse);
    // It fails a second time too, and still goes on.
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(controller.dirty, isTrue);

    storage.failWrites = false;
    await _waitUntil(() => !controller.dirty);
    expect(await storage.readText(controller.note!), contains('// kept'));
  });

  test(
    'opening a headerless daily preserves text, snapshots and revisions',
    () async {
      final storage = _MemoryStorage();
      final database = AnthorumDatabase(NativeDatabase.memory());
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
        now: () => DateTime(2026, 10, 8, 8, 6),
      );
      addTearDown(controller.dispose);
      addTearDown(database.close);
      const path = 'daily/2026/10/2026-10-08.typ';
      const body =
          r'\- 08:06 '
          '\n';
      expect(utf8.encode(body), hasLength(10));
      await Vault.withStorage(storage).ensureCreated();
      await storage.writeText(path, body);
      await controller.openVault(
        const VaultEntry(id: 'repair-daily', name: 'Daily', path: '/db'),
        storage: storage,
      );
      expect(
        controller.source,
        '${emptyDailyTemplate(path)}$body',
        reason: controller.status,
      );
      expect(await storage.readText(path), controller.source);
      final snapshots = (await storage.list(recursive: true)).where(
        (file) =>
            file.path.startsWith('.anthorum/undo/') && file.path.endsWith(path),
      );
      expect(snapshots, hasLength(1));
      expect(await storage.readText(snapshots.single.path), body);
      expect(controller.vault!.isPendingSyncWrite(path), isTrue);
      expect(await database.select(database.revisions).get(), hasLength(1));
      expect(await database.select(database.outboxEntries).get(), hasLength(1));
      expect(await controller.readNote(path), controller.source);
      expect(await database.select(database.revisions).get(), hasLength(1));
      controller.edit('${controller.source}typed after open');
      expect(await controller.save(), isTrue);
      expect(await storage.readText(snapshots.single.path), body);
      expect(await storage.readText(path), endsWith('typed after open'));
      expect(
        (await storage.list(recursive: true)).where(
          (file) =>
              file.path.startsWith('.anthorum/undo/') &&
              file.path.endsWith(path),
        ),
        hasLength(1),
      );
    },
  );

  test(
    'SAF editor open repairs a headerless daily with an undo copy',
    () async {
      final backing = _MemoryStorage();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
        call,
      ) async {
        final args = (call.arguments as Map).cast<String, Object?>();
        final path = args['path'] as String? ?? '';
        switch (call.method) {
          case 'exists' || 'existsNow':
            return backing.exists(path);
          case 'createDirectory':
            await backing.createDirectory(path);
            return null;
          case 'read':
            return backing.readBytes(path);
          case 'write':
            await backing.writeBytes(path, (args['bytes'] as Uint8List));
            return null;
          case 'hash':
            return backing.hash(path);
          case 'delete':
            await backing.delete(path);
            return null;
          case 'stat':
            final entry = await backing.stat(path);
            return entry == null
                ? null
                : {
                    'path': entry.path,
                    'isDirectory': entry.isDirectory,
                    'size': entry.size,
                    'modified': entry.modified?.millisecondsSinceEpoch,
                  };
          case 'list':
            return (await backing.list(
                  path: path,
                  recursive: args['recursive'] == true,
                ))
                .map(
                  (entry) => {
                    'path': entry.path,
                    'isDirectory': entry.isDirectory,
                    'size': entry.size,
                    'modified': entry.modified?.millisecondsSinceEpoch,
                  },
                )
                .toList();
          default:
            throw StateError('Unexpected SAF call: ${call.method}');
        }
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          AndroidTreeVaultStorage.channel,
          null,
        ),
      );
      final storage = AndroidTreeVaultStorage(
        uri: 'content://test/tree',
        name: 'Test',
      );
      final database = AnthorumDatabase(NativeDatabase.memory());
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
        now: () => DateTime(2026, 10, 8, 8, 6),
      );
      addTearDown(controller.dispose);
      addTearDown(database.close);
      const path = 'daily/2026/10/2026-10-08.typ';
      const body =
          r'\- 08:06 '
          '\n';
      expect(utf8.encode(body), hasLength(10));
      await Vault.withStorage(storage).ensureCreated();
      await storage.writeText(path, body);
      await controller.openVault(
        const VaultEntry(id: 'repair-daily', name: 'Daily', path: '/db'),
        storage: storage,
      );
      expect(
        controller.source,
        '${emptyDailyTemplate(path)}$body',
        reason: controller.status,
      );
      expect(await storage.readText(path), controller.source);
      final snapshots = (await storage.list(recursive: true)).where(
        (file) =>
            file.path.startsWith('.anthorum/undo/') && file.path.endsWith(path),
      );
      expect(snapshots, hasLength(1));
      expect(await backing.exists('.anthorum/undo'), isTrue);
      expect(await storage.readText(snapshots.single.path), body);
      expect(controller.vault!.isPendingSyncWrite(path), isTrue);
      expect(await database.select(database.revisions).get(), hasLength(1));
      expect(await database.select(database.outboxEntries).get(), hasLength(1));
      expect(await controller.readNote(path), controller.source);
      expect(await database.select(database.revisions).get(), hasLength(1));
      controller.edit('${controller.source}typed after open');
      expect(await controller.save(), isTrue);
      expect(await storage.readText(snapshots.single.path), body);
      expect(await storage.readText(path), endsWith('typed after open'));
      expect(
        (await storage.list(recursive: true)).where(
          (file) =>
              file.path.startsWith('.anthorum/undo/') &&
              file.path.endsWith(path),
        ),
        hasLength(1),
      );
    },
  );

  test(
    'failed daily repair preserves repaired bytes and its undo snapshot',
    () async {
      final storage = _MemoryStorage();
      await Vault.withStorage(storage).ensureCreated();
      const path = 'daily/2026/10/2026-10-08.typ';
      const body =
          r'\- 08:06 '
          '\n';
      await storage.writeText(path, body);
      final database = AnthorumDatabase(NativeDatabase.memory());
      await database.customStatement("""
      CREATE TRIGGER reject_daily_repair BEFORE INSERT ON nodes
      BEGIN SELECT RAISE(ABORT, 'forced database failure'); END
    """);
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
        now: () => DateTime(2026, 10, 8),
      );
      addTearDown(controller.dispose);
      addTearDown(database.close);
      await controller.openVault(
        const VaultEntry(id: 'repair-failure', name: 'Daily', path: '/db'),
        storage: storage,
      );
      expect(controller.status, contains('Open failed'));
      expect(await storage.readText(path), '${emptyDailyTemplate(path)}$body');
      final snapshot = (await storage.list(recursive: true)).singleWhere(
        (file) =>
            file.path.startsWith('.anthorum/undo/') && file.path.endsWith(path),
      );
      expect(await storage.readText(snapshot.path), body);
      expect(await database.select(database.revisions).get(), isEmpty);
    },
  );

  test('sync of a missing daily keeps its in-memory template', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final server = await _GatedWebDavServer.start();
    addTearDown(() => server.server.close(force: true));
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'missing-daily', name: 'Daily', path: '/db'),
      storage: _MemoryStorage(),
    );
    final template = controller.source;
    controller.cloud = server.config;
    expect(await controller.syncNow(trigger: 'startup'), isTrue);
    expect(controller.source, template);
    expect(await controller.vault!.exists(controller.note!), isFalse);
  });

  test('editor save commits the note and durable database queues', () async {
    final storage = _MemoryStorage();
    final database = AnthorumDatabase(NativeDatabase.memory());
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
      database: Future.value(database),
      now: () => DateTime.fromMillisecondsSinceEpoch(100),
    );
    addTearDown(controller.dispose);
    addTearDown(database.close);
    await controller.openVault(
      const VaultEntry(id: 'database-save', name: 'Database', path: '/db'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);

    const capture =
        r'\- 08:06 '
        '\n';
    controller.edit(capture);
    expect(await controller.save(syncAfter: false), isTrue);

    expect(
      controller.source,
      '${emptyDailyTemplate(controller.note!)}$capture',
    );
    expect(await storage.readText(controller.note!), controller.source);
    expect(controller.vault!.isPendingSyncWrite(controller.note!), isTrue);
    expect(await database.select(database.nodes).get(), hasLength(1));
    expect(await database.select(database.revisions).get(), hasLength(1));
    expect(await database.select(database.outboxEntries).get(), hasLength(1));
    expect(
      await database.select(database.derivedInvalidations).get(),
      hasLength(1),
    );
  });

  test(
    'saving a legacy auto-entities note heals disk without changing editor',
    () async {
      final storage = _MemoryStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'legacy-entities', name: 'Legacy', path: '/db'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      const legacy =
          '#import "/_system/tylog.typ" as tylog\n\n'
          '#show: tylog.note.with(id: "2026-10-22", title: "Day", kind: "daily")\n'
          '= Day\n\nBody\n\n// tylog:auto-entities\n== Mentions\n'
          '- #tylog.ref-note("alice")[Alice]\n#tylog.tag("design")\n';
      controller.edit(legacy);
      expect(await controller.save(syncAfter: false), isTrue);
      expect(
        await storage.readText(controller.note!),
        contains('tags: ("design",)'),
      );
      expect(
        await storage.readText(controller.note!),
        contains('#tylog.ref-note("alice")[Alice]'),
      );
      expect(
        await storage.readText(controller.note!),
        isNot(contains('tylog:auto-entities')),
      );
      expect(controller.source, legacy);
    },
  );

  test('page creation persists; daily stays in memory until edited', () async {
    final storage = _MemoryStorage();
    final database = AnthorumDatabase(NativeDatabase.memory());
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
      database: Future.value(database),
      now: () => DateTime(2026, 7, 2, 12),
    );
    addTearDown(controller.dispose);
    addTearDown(database.close);
    await controller.openVault(
      const VaultEntry(id: 'database-create', name: 'Database', path: '/db'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);

    const template = '_system/templates/project.typ';
    await storage.writeText(
      template,
      '#show: tylog.note.with(id: "template", title: "Template", kind: "note")\n'
      'Template body\n',
    );
    final page = await controller.createPage(
      'Project',
      kind: 'project',
      template: template,
      knownIds: <String>{},
      now: DateTime(2026, 7, 2, 12),
    );
    final daily = await controller.ensureTodayNote(DateTime(2026, 7, 3));

    expect(page, 'notes/Project.typ');
    expect(daily, 'daily/2026/07/2026-07-03.typ');
    final nodes = await database.select(database.nodes).get();
    expect(nodes, hasLength(1));
    final project = nodes.singleWhere((node) => node.type == 'project');
    expect(project.title, 'Project');
    expect(project.content, contains('Template body'));
    expect(
      nodes.any((node) => jsonDecode(node.attributesJson)['path'] == daily),
      isFalse,
    );
    expect(await storage.exists(daily), isFalse);
    expect(await database.select(database.revisions).get(), hasLength(1));
    expect(await storage.exists(controller.note!), isFalse);
    expect(await controller.save(syncAfter: false), isTrue);
    expect(await storage.exists(controller.note!), isFalse);
    controller.edit('${controller.source}First edit');
    expect(await controller.save(syncAfter: false), isTrue);
    expect(await storage.exists(controller.note!), isTrue);
    expect(await database.select(database.revisions).get(), hasLength(2));
  });

  test('startup daily does not need a database write', () async {
    final storage = _MemoryStorage();
    final database = AnthorumDatabase(NativeDatabase.memory());
    await database.customStatement('''
      CREATE TRIGGER reject_startup_note
      BEFORE INSERT ON nodes
      BEGIN SELECT RAISE(ABORT, 'forced database failure'); END
    ''');
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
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

  test(
    'database save failure preserves typed bytes and marks reindex pending',
    () async {
      final storage = _MemoryStorage();
      final database = AnthorumDatabase(NativeDatabase.memory());
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
      );
      addTearDown(controller.dispose);
      addTearDown(database.close);
      await controller.openVault(
        const VaultEntry(id: 'database-failure', name: 'Database', path: '/db'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      final path = controller.note!;
      controller.edit('${controller.source}Existing content');
      expect(await controller.save(syncAfter: false), isTrue);
      await controller.refreshIndex(always: true);

      await database.customStatement('''
      CREATE TRIGGER reject_note_insert
      BEFORE INSERT ON nodes
      BEGIN SELECT RAISE(ABORT, 'forced database failure'); END
    ''');
      await database.customStatement('''
        CREATE TRIGGER reject_note_outbox
        BEFORE INSERT ON outbox_entries
        BEGIN SELECT RAISE(ABORT, 'forced database failure'); END
      ''');

      controller.edit('${controller.source}\nMust survive\n');
      final saved = await controller.save(syncAfter: false);
      expect(saved, isFalse);

      expect(controller.dirty, isTrue);
      expect(controller.status, contains('Save failed'));
      expect(await storage.readText(path), controller.source);
      expect(controller.vault!.isStaleNote(path), isTrue);
      expect(controller.vault!.isPendingSyncWrite(path), isTrue);
    },
  );

  test(
    'first save database failure preserves new note bytes and retry markers',
    () async {
      final storage = _MemoryStorage();
      final database = AnthorumDatabase(NativeDatabase.memory());
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
      );
      addTearDown(controller.dispose);
      addTearDown(database.close);
      await controller.openVault(
        const VaultEntry(id: 'database-failure', name: 'Database', path: '/db'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      final path = controller.note!;
      controller.edit('${controller.source}Existing content');
      expect(await storage.exists(path), isFalse);

      await database.customStatement('''
      CREATE TRIGGER reject_note_insert
      BEFORE INSERT ON nodes
      BEGIN SELECT RAISE(ABORT, 'forced database failure'); END
    ''');
      await database.customStatement('''
        CREATE TRIGGER reject_note_outbox
        BEFORE INSERT ON outbox_entries
        BEGIN SELECT RAISE(ABORT, 'forced database failure'); END
      ''');

      controller.edit('${controller.source}\nMust survive\n');
      final saved = await controller.save(syncAfter: false);
      expect(saved, isFalse);

      expect(controller.dirty, isTrue);
      expect(controller.status, contains('Save failed'));
      expect(await storage.readText(path), controller.source);
      expect(controller.vault!.isStaleNote(path), isTrue);
      expect(controller.vault!.isPendingSyncWrite(path), isTrue);
    },
  );

  test(
    'created-note database failure preserves the file and retry markers',
    () async {
      final storage = _MemoryStorage();
      final database = AnthorumDatabase(NativeDatabase.memory());
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
      );
      addTearDown(controller.dispose);
      addTearDown(database.close);
      await controller.openVault(
        const VaultEntry(
          id: 'database-create-failure',
          name: 'Database',
          path: '/db',
        ),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      final initialNodes = await database.select(database.nodes).get();
      final initialRevisions = await database.select(database.revisions).get();
      await database.customStatement('''
      CREATE TRIGGER reject_created_note
      BEFORE INSERT ON nodes
      BEGIN SELECT RAISE(ABORT, 'forced database failure'); END
    ''');

      await expectLater(
        controller.createPage('No Phantom'),
        throwsA(isA<Exception>()),
      );
      expect(await storage.exists('notes/No Phantom.typ'), isTrue);
      expect(controller.vault!.isStaleNote('notes/No Phantom.typ'), isTrue);
      expect(
        controller.vault!.isPendingSyncWrite('notes/No Phantom.typ'),
        isTrue,
      );
      expect(controller.status, contains('Save failed'));
      expect(await database.select(database.nodes).get(), initialNodes);
      expect(await database.select(database.revisions).get(), initialRevisions);

      await storage.writeText(
        'notes/Existing.typ',
        '#show: tylog.note.with(id: "existing", title: "Existing")\n',
      );
      expect(await controller.createPage('Existing'), 'notes/Existing.typ');
      expect(await storage.exists('notes/Existing.typ'), isTrue);
    },
  );

  test(
    'persistCreatedNote preserves an externally materialized file',
    () async {
      final storage = _MemoryStorage();
      final database = AnthorumDatabase(NativeDatabase.memory());
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
      );
      addTearDown(controller.dispose);
      addTearDown(database.close);
      await controller.openVault(
        const VaultEntry(
          id: 'database-import-failure',
          name: 'Database',
          path: '/db',
        ),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      final initialNodes = await database.select(database.nodes).get();
      await database.customStatement('''
      CREATE TRIGGER reject_imported_note
      BEFORE INSERT ON nodes
      BEGIN SELECT RAISE(ABORT, 'forced database failure'); END
    ''');
      const path = 'articles/Imported.typ';
      await storage.writeText(
        path,
        '#show: tylog.note.with(id: "imported", title: "Imported")\n',
      );

      await expectLater(
        controller.persistCreatedNote(path),
        throwsA(isA<Exception>()),
      );
      expect(await storage.exists(path), isTrue);
      expect(controller.vault!.isStaleNote(path), isTrue);
      expect(controller.status, contains('Save failed'));
      expect(await database.select(database.nodes).get(), initialNodes);
    },
  );

  test('closed-note mutation uses the same durable persistence path', () async {
    final storage = _MemoryStorage();
    final database = AnthorumDatabase(NativeDatabase.memory());
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
      database: Future.value(database),
    );
    addTearDown(controller.dispose);
    addTearDown(database.close);
    await controller.openVault(
      const VaultEntry(id: 'database-mutation', name: 'Database', path: '/db'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);
    const path = 'notes/closed.typ';
    await storage.writeText(
      path,
      '#show: tylog.note.with(id: "closed", title: "Closed")\nBody',
    );

    expect(
      await controller.mutateNote(path, (source) => '$source\nChanged'),
      isTrue,
    );

    final closed = await (database.select(
      database.nodes,
    )..where((node) => node.id.equals('closed'))).getSingle();
    expect(closed.id, 'closed');
    expect(await database.select(database.revisions).get(), hasLength(1));
  });

  test('deleting an untouched starter records a durable tombstone', () async {
    final storage = _MemoryStorage();
    final database = AnthorumDatabase(NativeDatabase.memory());
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
      database: Future.value(database),
    );
    addTearDown(controller.dispose);
    addTearDown(database.close);
    await controller.openVault(
      const VaultEntry(id: 'database-delete', name: 'Database', path: '/db'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);
    final path = controller.note!;
    controller.edit(controller.source);
    expect(await controller.save(syncAfter: false), isTrue);

    controller.edit('');
    expect(await controller.save(syncAfter: false), isTrue);

    expect(await storage.exists(path), isFalse);
    final node = (await database.select(database.nodes).get()).singleWhere(
      (value) => jsonDecode(value.attributesJson)['path'] == path,
    );
    expect(node.content, isEmpty);
    expect(jsonDecode(node.attributesJson), contains('deletedAtMs'));
    expect(await database.select(database.revisions).get(), hasLength(2));
  });

  test(
    'explicit note deletion removes the file and records a tombstone',
    () async {
      final storage = _MemoryStorage();
      final database = AnthorumDatabase(NativeDatabase.memory());
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
      );
      addTearDown(controller.dispose);
      addTearDown(database.close);
      await controller.openVault(
        const VaultEntry(id: 'database-delete', name: 'Database', path: '/db'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      const path = 'articles/paper.typ';
      await storage.writeText(
        path,
        '#show: tylog.note.with(id: "paper", title: "Paper")\nBody',
      );
      // A real change: an unchanged result writes nothing since W55.T63,
      // and this setup needs the note recorded in the database.
      expect(
        await controller.mutateNote(path, (source) => '$source\n'),
        isTrue,
      );
      await storage.delete(path);

      expect(await controller.deleteNote(path), isTrue);

      expect(await storage.exists(path), isFalse);
      final node = await (database.select(
        database.nodes,
      )..where((table) => table.id.equals('paper'))).getSingle();
      expect(node.content, isEmpty);
      expect(jsonDecode(node.attributesJson), contains('deletedAtMs'));
      expect(await database.select(database.revisions).get(), hasLength(2));
    },
  );

  test(
    'a note read requested before an edit cannot replace even a saved edit',
    () async {
      final storage = _SnapshotReadStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(
          id: 'read-edit',
          name: 'Read edit',
          path: '/read-edit',
        ),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      final path = controller.note!;
      await storage.writeText(path, controller.source);
      storage.arm(path);
      final reading = controller.readNoteSnapshot(path);
      await storage.reached.future;
      final edited = '${controller.source}\nzzprobe\n';
      controller.edit(edited);
      await controller.save(syncAfter: false);
      storage.release();
      final snapshot = await reading;
      expect(controller.adoptNoteRead(path, snapshot), isFalse);
      expect(controller.source, edited);
    },
  );

  test('note reads retry when a closed-note mutation overlaps', () async {
    final storage = _SnapshotReadStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'stable-read', name: 'Stable', path: '/stable'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);
    const path = 'notes/closed.typ';
    await storage.writeText(path, 'before');
    storage.arm(path);

    final reading = controller.readNote(path);
    await storage.reached.future;
    expect(await controller.mutateNote(path, (_) => 'after'), isTrue);
    storage.release();

    expect(await reading, contains('after'));
  });

  test(
    'a save of an older snapshot reports false and keeps the newer edit',
    () async {
      final storage = _GatedWriteStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);

      controller.edit('#import "/_system/tylog.typ" as tylog\n// first\n');
      storage.armWrite();
      final saving = controller.save(syncAfter: false);
      await storage.gateReached.future;
      controller.edit('#import "/_system/tylog.typ" as tylog\n// second\n');
      controller.cancelPendingWork();
      storage.releaseWrite();

      expect(await saving, isFalse);
      expect(controller.dirty, isTrue);
      expect(controller.source, contains('// second'));
      expect(await storage.readText(controller.note!), contains('// first'));
    },
  );

  test('a batch skips records that vanished under it', () async {
    // Every iteration reloads syncConflicts from disk, and that reload
    // self-heals - so a record captured in the snapshot can already be gone.
    // Resolving it anyway uploads the live local file for a path that no
    // longer disagrees, and counts work that did not happen.
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);

    final server = await _GatedWebDavServer.start();
    addTearDown(() => server.server.close(force: true));
    final storage = _MemoryStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);
    await controller
        .refreshIndex(always: true)
        .timeout(const Duration(seconds: 5));
    controller.cloud = server.config;

    for (final name in ['gone', 'real']) {
      await storage.writeText('notes/$name.typ', 'local $name');
    }
    // Only 'real' has a record on disk; 'gone' is the shape a self-heal leaves
    // behind — still in the in-memory snapshot, already absent from the vault.
    await createSyncConflict(
      controller.vault!,
      'notes/real.typ',
      localBytes: utf8.encode('local real'),
      remoteBytes: null,
    );
    await controller.refreshSyncConflicts();
    // Ordered second on purpose: resolving the first record reloads the list
    // from disk, and that reload is what drops this one.
    controller.syncConflicts = [
      ...controller.syncConflicts,
      SyncConflict(
        id: 'gone',
        path: 'notes/gone.typ',
        recordPath: '.anthorum/conflicts/gone.json',
        createdAt: DateTime.utc(2026),
        localExists: true,
        remoteExists: false,
      ),
    ];

    final resolved = await controller.resolveAllConflicts(
      SyncConflictResolution.keepLocal,
    );

    expect(resolved, 1, reason: 'only the record that still existed');
    expect(server.uploaded, contains('notes/real.typ'));
    expect(
      server.uploaded,
      isNot(contains('notes/gone.typ')),
      reason: 'a vanished record must not push its local file',
    );
  });

  test('a half-failed batch reports what actually resolved', () async {
    // Nothing half-succeeded in the original version of this test: every
    // request failed, so it asserted 0 of 3 and never exercised the partial
    // case - which is the risky one, because the count is incremented after
    // the break check and a resolve could return early without erroring.
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);

    final server = await _GatedWebDavServer.start();
    addTearDown(() => server.server.close(force: true));
    final storage = _MemoryStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);
    controller.cloud = server.config;

    for (final name in ['a', 'b', 'c']) {
      await storage.writeText('notes/$name.typ', 'local $name');
      await createSyncConflict(
        controller.vault!,
        'notes/$name.typ',
        localBytes: utf8.encode('local $name'),
        remoteBytes: null,
      );
    }
    await controller.refreshSyncConflicts();
    // The second upload fails; the first has already landed.
    server.failUploadsAfter = 1;

    final resolved = await controller.resolveAllConflicts(
      SyncConflictResolution.keepLocal,
    );

    expect(resolved, 1, reason: 'exactly what actually landed');
    expect(
      controller.syncConflicts,
      hasLength(2),
      reason: 'the untouched records must still be there',
    );
    expect(controller.syncError, isNotNull);
  });

  test(
    'a server that is off is said within seconds and ends a batch',
    () async {
      NextcloudSync.connectionRetryDelays = const [
        Duration(milliseconds: 10),
        Duration(seconds: 30),
      ];
      final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = closed.port;
      await closed.close();
      final storage = _MemoryStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      controller.cloud = NextcloudConfig(
        serverUrl: 'http://127.0.0.1:$port',
        username: 'me',
        password: 'secret',
        remoteFolder: '',
        kind: 'webdav',
      );
      for (final name in ['a', 'b', 'c']) {
        await storage.writeText('notes/$name.typ', 'local $name');
        await createSyncConflict(
          controller.vault!,
          'notes/$name.typ',
          localBytes: utf8.encode('local $name'),
          remoteBytes: null,
        );
      }
      await controller.refreshSyncConflicts();
      final watch = Stopwatch()..start();
      expect(
        await HttpOverrides.runWithHttpOverrides(
          () =>
              controller.resolveAllConflicts(SyncConflictResolution.keepLocal),
          _RealHttp(),
        ),
        0,
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
      expect(controller.syncError, contains("Nextcloud can't be reached"));
      expect(controller.syncConflicts, hasLength(3));
    },
  );

  test(
    'a batch over a disconnected vault refuses instead of claiming success',
    () async {
      // resolveConflict used to return silently when the config was not ready,
      // so the batch counted every no-op as a success and the snackbar said
      // "Resolved 3" over a vault where nothing had happened.
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: _MemoryStorage(),
      );
      await _waitUntil(() => controller.index != null);
      controller.cloud = null;
      controller.syncConflicts = [
        for (final name in ['a', 'b', 'c'])
          SyncConflict(
            id: name,
            path: 'notes/$name.typ',
            recordPath: '.anthorum/conflicts/$name.json',
            createdAt: DateTime.utc(2026),
            localExists: true,
            remoteExists: true,
          ),
      ];

      expect(
        await controller.resolveAllConflicts(SyncConflictResolution.keepLocal),
        0,
      );
      expect(controller.syncError, isNotNull, reason: 'it must say why');
      expect(controller.syncConflicts, hasLength(3));
    },
  );

  test(
    'keep remote adopts resolved source before the next keystroke',
    () async {
      final storage = _MemoryStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      const path = 'notes/a.typ';
      await storage.writeText(path, 'Losing local prose');
      controller.replaceNote(path, 'Losing local prose');
      controller.cloud = const NextcloudConfig(
        serverUrl: 'https://unused.invalid',
        username: 'alice',
        password: 'secret',
      );
      await createSyncConflict(
        controller.vault!,
        path,
        localBytes: utf8.encode(controller.source),
        remoteBytes: utf8.encode('Accepted remote prose'),
      );
      final conflict = (await loadSyncConflicts(controller.vault!)).single;
      final resolved = await HttpOverrides.runZoned(
        () => controller.resolveConflict(
          conflict,
          SyncConflictResolution.keepRemote,
          reindex: false,
        ),
        createHttpClient: (_) => _ResolveHttpClient(),
      );
      expect(resolved, isTrue);
      expect(await storage.readText(path), 'Accepted remote prose');
      controller.edit('${controller.source}!');
      await controller.save(syncAfter: false);
      expect(await storage.readText(path), 'Accepted remote prose!');
    },
  );

  for (final local in [true, false]) {
    test('a resolved ${local ? 'local' : 'synced'} conflict keeps what the '
        'choice drops', () async {
      final storage = _MemoryStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      const path = 'notes/a.typ';
      await storage.writeText(path, 'My line');
      controller.replaceNote(path, 'My line');
      controller.cloud = const NextcloudConfig(
        serverUrl: 'https://unused.invalid',
        username: 'alice',
        password: 'secret',
      );
      await createSyncConflict(
        controller.vault!,
        path,
        localBytes: utf8.encode('My line'),
        remoteBytes: utf8.encode('Their line'),
        local: local,
      );
      final conflict = (await loadSyncConflicts(controller.vault!)).single;
      await HttpOverrides.runZoned(
        () => controller.resolveConflict(
          conflict,
          SyncConflictResolution.keepRemote,
          reindex: false,
        ),
        createHttpClient: (_) => _ResolveHttpClient(),
      );
      expect(await storage.readText(path), 'Their line');
      Future<List<String>> copies() async => [
        for (final version in await listSyncVersions(storage))
          if (version.path == path) await storage.readText(version.copyPath),
      ];
      expect(await copies(), ['My line']);

      if (!local) return;
      // The other way round: what is here stays, the other side is kept.
      await createSyncConflict(
        controller.vault!,
        path,
        localBytes: utf8.encode('Their line'),
        remoteBytes: utf8.encode('Third line'),
        local: true,
      );
      await controller.resolveConflict(
        (await loadSyncConflicts(controller.vault!)).single,
        SyncConflictResolution.keepLocal,
        reindex: false,
      );
      expect(await storage.readText(path), 'Their line');
      expect(await copies(), ['Third line', 'My line']);
    });
  }

  test(
    'resolve preserves typing autosaved while waiting for the lock',
    () async {
      final storage = _MemoryStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      const path = 'notes/a.typ';
      await storage.writeText(path, 'Losing local prose');
      controller.replaceNote(path, 'Losing local prose');
      controller.cloud = const NextcloudConfig(
        serverUrl: 'https://unused.invalid',
        username: 'alice',
        password: 'secret',
      );
      await createSyncConflict(
        controller.vault!,
        path,
        localBytes: utf8.encode(controller.source),
        remoteBytes: utf8.encode('Accepted remote prose'),
      );
      final conflict = (await loadSyncConflicts(controller.vault!)).single;
      await VaultLock.acquire(storage, 'service');
      await HttpOverrides.runZoned(() async {
        final resolving = controller.resolveConflict(
          conflict,
          SyncConflictResolution.keepRemote,
          reindex: false,
        );
        await _waitUntil(
          () => controller.status == 'Waiting for the running sync…',
        );
        controller.edit('New typing while resolving');
        await controller.save(syncAfter: false);
        await VaultLock.release(storage, 'service');
        expect(await resolving, isFalse);
      }, createHttpClient: (_) => _ResolveHttpClient());
      expect(await storage.readText(path), 'New typing while resolving');
      expect(controller.source, 'New typing while resolving');
      expect(await loadSyncConflicts(controller.vault!), hasLength(1));
    },
  );

  test('a conflict with a paired device resolves without Nextcloud', () async {
    // A vault that syncs only with paired devices recorded conflicts it then
    // could not resolve: the resolve needed a Nextcloud config, so tapping
    // one did nothing. The record now names the device, and the resolve
    // goes to that device.
    final root = await Directory.systemTemp.createTemp('peer-resolve-');
    addTearDown(() => deleteTempDir(root));
    final peer = Vault(await Directory('${root.path}/peer').create());
    await peer.ensureCreated();
    const path = 'notes/a.typ';
    await peer.storage.writeText(path, 'Remote prose\n');
    final server = VaultDavServer(
      storage: peer.storage,
      password: 'secret',
      generation: peer.writeGeneration,
    );
    final port = await server.start();
    addTearDown(server.close);
    const peerId = 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6';
    final config = NextcloudConfig(
      serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
      username: 'me',
      password: 'secret',
      kind: 'peer',
      peerId: peerId,
    );

    final storage = _MemoryStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);
    await storage.writeText(path, 'Local prose\n');
    // The test binding answers every HttpClient with a 400; this test talks
    // to a real loopback server.
    Future<T> real<T>(Future<T> Function() body) =>
        HttpOverrides.runWithHttpOverrides(body, _RealHttp());
    await real(() => NextcloudSync(config).sync(controller.vault!));
    final conflict = (await loadSyncConflicts(controller.vault!)).single;
    expect(conflict.peerId, peerId);
    expect(controller.cloud, isNull);

    // P2P off (or the device unreachable): it says why instead of nothing.
    expect(
      await controller.resolveConflict(
        conflict,
        SyncConflictResolution.keepLocal,
        reindex: false,
      ),
      isFalse,
    );
    expect(controller.syncError, contains('other device is not reachable'));

    String? asked;
    controller.peerConfigFor = (id) async {
      asked = id;
      return id == peerId ? config : null;
    };
    expect(
      await real(
        () => controller.resolveConflict(
          conflict,
          SyncConflictResolution.keepLocal,
          reindex: false,
        ),
      ),
      isTrue,
      reason: controller.syncError,
    );
    expect(asked, peerId);
    expect(await peer.storage.readText(path), 'Local prose\n');
    expect(await loadSyncConflicts(controller.vault!), isEmpty);
  });

  group('a conflict with a device that is off', () {
    const path = 'notes/a.typ';
    const local = 'Local prose\n';
    const theirs = 'Remote prose\n';

    Future<T> real<T>(Future<T> Function() body) =>
        HttpOverrides.runWithHttpOverrides(body, _RealHttp());

    /// This device and a paired one disagree about [path], and the paired one
    /// is off. Nextcloud holds [onServer] there, or nothing.
    Future<
      (
        WorkspaceController controller,
        VaultStorage storage,
        VaultStorage server,
        VaultStorage peer,
        NextcloudConfig cloud,
        NextcloudConfig peerConfig,
      )
    >
    setUpConflict(String? onServer, {bool cloudFirst = false}) async {
      final root = await Directory.systemTemp.createTemp('peer-off-');
      addTearDown(() => deleteTempDir(root));
      Future<(VaultStorage, int)> served(String name, String? text) async {
        final vault = Vault(await Directory('${root.path}/$name').create());
        await vault.ensureCreated();
        if (text != null) await vault.storage.writeText(path, text);
        final server = VaultDavServer(
          storage: vault.storage,
          password: 'secret',
          generation: vault.writeGeneration,
        );
        final port = await server.start();
        addTearDown(server.close);
        return (vault.storage, port);
      }

      final (peer, peerPort) = await served('peer', theirs);
      final (server, serverPort) = await served('server', onServer);
      NextcloudConfig at(int port, {String? peerId}) => NextcloudConfig(
        serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
        username: 'me',
        password: 'secret',
        remoteFolder: '',
        kind: peerId == null ? 'webdav' : 'peer',
        peerId: peerId,
      );

      final storage = _MemoryStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      if (cloudFirst) {
        if (onServer == null) await storage.writeText(path, local);
        await real(() => NextcloudSync(at(serverPort)).sync(controller.vault!));
      }
      await storage.writeText(path, local);
      const peerId = 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6';
      await real(
        () =>
            NextcloudSync(at(peerPort, peerId: peerId)).sync(controller.vault!),
      );
      final cloud = at(serverPort);
      controller.cloud = cloud;
      controller.peerConfigFor = (_) async => null;
      return (
        controller,
        storage,
        server,
        peer,
        cloud,
        at(peerPort, peerId: peerId),
      );
    }

    Future<bool> settle(
      WorkspaceController controller,
      SyncConflictResolution resolution,
    ) async {
      final vault = controller.vault!;
      final conflict = (await loadSyncConflicts(vault)).single;
      final shown = await vault.storage.readText(conflict.remoteSnapshot!);
      return real(
        () => controller.resolveConflict(
          conflict,
          resolution,
          mergedText: resolution == SyncConflictResolution.merge
              ? '$local$shown'
              : null,
          shown: utf8.encode(shown),
          reindex: false,
        ),
      );
    }

    for (final sameText in [true, false]) {
      test('is settled through Nextcloud'
          '${sameText ? '' : ', after showing its other text'}', () async {
        final serverText = sameText ? theirs : 'Newer prose\n';
        final (controller, storage, server, peer, _, _) = await setUpConflict(
          serverText,
        );
        if (!sameText) {
          // Nobody has seen the server's text yet: nothing is written.
          expect(
            await settle(controller, SyncConflictResolution.merge),
            isFalse,
          );
          expect(await server.readText(path), serverText);
          expect(await storage.readText(path), local);
        }
        expect(
          await settle(controller, SyncConflictResolution.merge),
          isTrue,
          reason: controller.syncError,
        );
        expect(await server.readText(path), '$local$serverText');
        expect(await storage.readText(path), '$local$serverText');
        expect(await loadSyncConflicts(controller.vault!), isEmpty);
        expect(await peer.readText(path), theirs);
        // The device's text left the question, not this device.
        final copies = [
          for (final entry in await storage.list(recursive: true))
            if (!entry.isDirectory && entry.path.endsWith('.typ'))
              await storage.readText(entry.path),
        ];
        expect(copies, contains(theirs));
      });
    }

    for (final (resolution, kept) in [
      (SyncConflictResolution.merge, '$local$theirs'),
      (SyncConflictResolution.keepLocal, local),
      (SyncConflictResolution.keepRemote, theirs),
    ]) {
      for (final synced in [false, true]) {
        test('carries out ${resolution.name} when Nextcloud has this '
            "device's text${synced ? ', synced before' : ''}", () async {
          final (controller, storage, server, peer, cloud, peerConfig) =
              await setUpConflict(synced ? null : local);
          final vault = controller.vault!;
          Future<List<String>> copies() async => [
            for (final entry in await storage.list(recursive: true))
              if (!entry.isDirectory &&
                  entry.path != path &&
                  entry.path.endsWith('.typ'))
                await storage.readText(entry.path),
          ];
          if (synced) {
            final records = <String, List<int>>{};
            for (final entry in await storage.list(
              path: '.anthorum/conflicts',
            )) {
              if (entry.isDirectory) continue;
              records[entry.path] = await storage.readBytes(entry.path);
              await storage.delete(entry.path);
            }
            await real(() => NextcloudSync(cloud).sync(vault));
            for (final MapEntry(:key, :value) in records.entries) {
              await storage.writeBytes(key, value);
            }
          }
          // A pass with Nextcloud leaves the question alone.
          await real(() => NextcloudSync(cloud).sync(vault));
          expect(await server.readText(path), local);
          expect(await loadSyncConflicts(vault), hasLength(1));

          expect(
            await settle(controller, resolution),
            isTrue,
            reason: controller.syncError,
          );
          expect(await storage.readText(path), kept);
          expect(await server.readText(path), kept);
          for (var pass = 0; pass < 2; pass++) {
            await real(() => NextcloudSync(cloud).sync(vault));
            expect(await storage.readText(path), kept);
            expect(await server.readText(path), kept);
          }
          expect(await loadSyncConflicts(vault), isEmpty);
          expect(await peer.readText(path), theirs);
          if (resolution != SyncConflictResolution.keepRemote) {
            expect(await copies(), contains(theirs));
          }
          if (resolution != SyncConflictResolution.keepLocal) {
            expect(await copies(), contains(local));
          }

          // The device is back on: this one keeps what was chosen, and the
          // device's text is either there still or replaced by the choice.
          await real(() => NextcloudSync(peerConfig).sync(vault));
          expect(await storage.readText(path), kept);
          final asked = await loadSyncConflicts(vault);
          expect(await peer.readText(path), asked.isEmpty ? kept : theirs);
          // Keeping this device's text doesn't answer for the device: asked once
          // more. In the other cases nothing is left to ask.
          expect(
            asked,
            hasLength(resolution == SyncConflictResolution.keepLocal ? 1 : 0),
          );
        });
      }
    }

    for (final editedHere in [true, false]) {
      test('ended by ${editedHere ? 'an edit here' : 'a newer server text'} '
          "keeps the device's text", () async {
        final (controller, storage, server, _, cloud, _) = await setUpConflict(
          editedHere ? null : local,
          cloudFirst: true,
        );
        final vault = controller.vault!;
        expect(await loadSyncConflicts(vault), hasLength(1));
        const newer = 'A newer text\n';
        await (editedHere ? storage : server).writeText(path, newer);
        await real(() => NextcloudSync(cloud).sync(vault));
        // The question is over here until the device is back.
        expect(await loadSyncConflicts(vault), isEmpty);
        expect(await storage.readText(path), newer);
        expect(await server.readText(path), newer);
        final copies = [
          for (final entry in await storage.list(recursive: true))
            if (!entry.isDirectory && entry.path.endsWith('.typ'))
              await storage.readText(entry.path),
        ];
        expect(copies, contains(theirs));
      });
    }

    test('one that needs a look does not stop "Resolve all"', () async {
      // The server has a text nobody has seen.
      final (controller, storage, server, _, _, _) = await setUpConflict(
        'Newer prose\n',
      );
      final vault = controller.vault!;
      for (final name in ['b', 'c']) {
        await storage.writeText('notes/$name.typ', 'local $name');
        await createSyncConflict(
          vault,
          'notes/$name.typ',
          localBytes: utf8.encode('local $name'),
          remoteBytes: null,
        );
      }
      await controller.refreshSyncConflicts();
      // The one that can't be settled comes first.
      controller.syncConflicts = [...controller.syncConflicts]
        ..sort((a, b) => a.path.compareTo(b.path));
      expect(controller.syncConflicts.first.path, path);

      expect(
        await real(
          () =>
              controller.resolveAllConflicts(SyncConflictResolution.keepLocal),
        ),
        2,
      );
      expect(controller.syncConflicts.single.path, path);
      expect(
        controller.syncError,
        contains('while you were deciding'),
        reason: 'the later ones that worked must not hide it',
      );
      expect(await server.readText('notes/c.typ'), 'local c');
      expect(await server.readText(path), 'Newer prose\n');
    });

    test('that stops answering is named, not Nextcloud', () async {
      final (controller, storage, _, _, _, peerConfig) = await setUpConflict(
        local,
      );
      controller.peerConfigFor = (_) async => NextcloudConfig(
        serverUrl: peerConfig.serverUrl,
        username: 'me',
        password: 'no longer valid',
        remoteFolder: '',
        kind: 'peer',
        peerId: peerConfig.peerId,
      );
      expect(
        await settle(controller, SyncConflictResolution.keepLocal),
        isFalse,
      );
      expect(controller.syncError, contains('The other device'));
      expect(await storage.readText(path), local);
      expect(await loadSyncConflicts(controller.vault!), hasLength(1));
    });

    test('deletes the note everywhere when the device deleted it and that '
        'is chosen', () async {
      final (controller, storage, server, _, cloud, _) = await setUpConflict(
        local,
      );
      final vault = controller.vault!;
      final record = (await loadSyncConflicts(vault)).single;
      final json = jsonDecode(await storage.readText(record.recordPath)) as Map
        ..['remoteExists'] = false
        ..remove('remoteSnapshot');
      await storage.writeText(record.recordPath, jsonEncode(json));
      expect(
        await real(
          () async => controller.resolveConflict(
            (await loadSyncConflicts(vault)).single,
            SyncConflictResolution.keepRemote,
            reindex: false,
          ),
        ),
        isTrue,
        reason: controller.syncError,
      );
      await real(() => NextcloudSync(cloud).sync(vault));
      expect(await storage.exists(path), isFalse);
      expect(await server.exists(path), isFalse);
      final copies = [
        for (final entry in await storage.list(recursive: true))
          if (!entry.isDirectory && entry.path.endsWith('.typ'))
            await storage.readText(entry.path),
      ];
      expect(copies, contains(local));
    });

    for (final deletedThere in [false, true]) {
      for (final (resolution, kept) in [
        (SyncConflictResolution.merge, '$local$theirs'),
        (SyncConflictResolution.keepLocal, local),
        (SyncConflictResolution.keepRemote, theirs),
      ]) {
        test('settles with ${resolution.name} when Nextcloud '
            '${deletedThere ? 'deleted the note' : 'never had the note'}, '
            'and the note stays', () async {
          final (controller, storage, server, peer, cloud, _) =
              await setUpConflict(deletedThere ? local : null);
          final vault = controller.vault!;
          if (deletedThere) {
            // Synced there once, so a cursor remembers it; then it is gone.
            final records = <String, String>{};
            for (final entry in await storage.list(
              path: '.anthorum/conflicts',
            )) {
              if (entry.isDirectory) continue;
              records[entry.path] = await storage.readText(entry.path);
              await storage.delete(entry.path);
            }
            await real(() => NextcloudSync(cloud).sync(vault));
            for (final MapEntry(:key, :value) in records.entries) {
              await storage.writeText(key, value);
            }
            await server.delete(path);
          }
          expect(
            await settle(controller, resolution),
            isTrue,
            reason: controller.syncError,
          );
          expect(await storage.readText(path), kept);
          expect(await loadSyncConflicts(vault), isEmpty);

          // The next passes must not read "not on the server" as a deletion.
          for (var pass = 0; pass < 2; pass++) {
            await real(() => NextcloudSync(cloud).sync(vault));
            expect(await storage.readText(path), kept);
            expect(await server.readText(path), kept);
          }
          expect(await loadSyncConflicts(vault), isEmpty);
          expect(await peer.readText(path), theirs);

          // The side that was not chosen is kept as a copy.
          final copies = [
            for (final entry in await storage.list(recursive: true))
              if (!entry.isDirectory &&
                  entry.path != path &&
                  entry.path.endsWith('.typ'))
                await storage.readText(entry.path),
          ];
          if (resolution != SyncConflictResolution.keepRemote) {
            expect(copies, contains(theirs));
          }
          if (resolution != SyncConflictResolution.keepLocal) {
            expect(copies, contains(local));
          }
        });
      }
    }
  });

  test('a resolve refuses while another owner holds the vault lock', () async {
    // The resolve is the one operation that deliberately overwrites a side of a
    // disagreement, and it was the only vault write that took no lock at all.
    // A background pass mid-flight would be reconciling against a listing taken
    // before this write landed.
    final storage = _MemoryStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);
    controller.cloud = const NextcloudConfig(
      serverUrl: 'http://127.0.0.1:1/remote.php/dav/files/alice/V',
      username: 'alice',
      password: 'secret',
    );
    controller.resolveLockWait = Duration.zero;

    expect(await VaultLock.acquire(storage, 'service'), isTrue);

    final resolved = await controller.resolveConflict(
      SyncConflict(
        id: 'c',
        path: 'notes/a.typ',
        recordPath: '.anthorum/conflicts/c.json',
        createdAt: DateTime.utc(2026),
        localExists: true,
        remoteExists: true,
      ),
      SyncConflictResolution.keepLocal,
    );

    expect(resolved, isFalse);
    expect(controller.syncError, contains('sync is running'));
    // And it left the other owner's lock alone.
    expect(await VaultLock.heldByOther(storage, 'ui-resolve'), isTrue);
  });

  test('a resolve does not hand the vault away mid-sync', () async {
    // The lock is re-entrant by owner and release() deletes the file, so a
    // resolve taken under syncNow's own 'ui' name would have released the
    // running sync's lock the moment it finished - inviting the background
    // service in mid-pass, from the same process.
    final storage = _MemoryStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);
    controller.cloud = const NextcloudConfig(
      serverUrl: 'http://127.0.0.1:1/remote.php/dav/files/alice/V',
      username: 'alice',
      password: 'secret',
    );
    controller.resolveLockWait = Duration.zero;

    // A sync in flight, holding the lock as the UI does.
    expect(await VaultLock.acquire(storage, 'ui'), isTrue);

    await controller.resolveConflict(
      SyncConflict(
        id: 'c',
        path: 'notes/a.typ',
        recordPath: '.anthorum/conflicts/c.json',
        createdAt: DateTime.utc(2026),
        localExists: true,
        remoteExists: true,
      ),
      SyncConflictResolution.keepLocal,
    );

    expect(
      await VaultLock.heldByOther(storage, 'service'),
      isTrue,
      reason: "the running sync's lock must survive the resolve",
    );
  });

  test('a resolve waits for a running sync to release the lock', () async {
    // A resolve holding while a sync runs would overwrite one side of a
    // disagreement the other process is still reconciling. The resolve must
    // wait for the running sync to release the vault lock before going.
    final storage = _MemoryStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);
    controller.cloud = const NextcloudConfig(
      serverUrl: 'http://127.0.0.1:1/remote.php/dav/files/alice/V',
      username: 'alice',
      password: 'secret',
    );
    controller.resolveLockWait = const Duration(seconds: 5);

    // The service takes the lock and plans to release it shortly (as it would
    // mid-sync from another engine).
    expect(await VaultLock.acquire(storage, 'service'), isTrue);
    Future<void>.delayed(const Duration(milliseconds: 300), () {
      VaultLock.release(storage, 'service');
    });

    final resolved = await controller.resolveConflict(
      SyncConflict(
        id: 'c',
        path: 'notes/a.typ',
        recordPath: '.anthorum/conflicts/c.json',
        createdAt: DateTime.utc(2026),
        localExists: true,
        remoteExists: true,
      ),
      SyncConflictResolution.keepLocal,
    );

    // It had to wait ~300ms for the lock to free up, so it did not bail with
    // the immediate-refusal error. The server is unreachable, so any other
    // error is fine.
    expect(resolved, isFalse);
    expect(controller.syncError ?? '', isNot(contains('sync is running')));
  });

  test('a resolve announces itself before the reindex it triggers', () async {
    // resolveConflict used to notify exactly once, at the very end, and the
    // end was gated on refreshIndex(always: true) - a full scan plus one
    // queued repeat. Ten minutes of a row that looked untapped. The
    // resolution is complete when the remote write and record cleanup land;
    // reindexing follows from it and must not gate the report.
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);

    // A server that never answers, so the resolve stays in flight.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final stalled = Completer<void>();
    server.listen((request) async {
      await stalled.future;
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    });
    addTearDown(() {
      if (!stalled.isCompleted) stalled.complete();
      return server.close(force: true);
    });

    final storage = _MemoryStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
      storage: storage,
    );
    await _waitUntil(() => controller.index != null);
    controller.cloud = NextcloudConfig(
      serverUrl:
          'http://${server.address.address}:${server.port}'
          '/remote.php/dav/files/alice/TyLogVault',
      username: 'alice',
      password: 'secret',
    );

    var notifications = 0;
    controller.addListener(() => notifications++);

    final resolving = controller.resolveConflict(
      SyncConflict(
        id: 'stuck',
        path: 'notes/a.typ',
        recordPath: '.anthorum/conflicts/stuck.json',
        createdAt: DateTime.utc(2026),
        localExists: true,
        remoteExists: true,
      ),
      SyncConflictResolution.keepLocal,
    );
    await Future<void>.delayed(Duration.zero);

    expect(
      notifications,
      greaterThan(0),
      reason: 'the attempt must be observable while it is still running',
    );
    expect(controller.status, 'Resolving conflict…');

    stalled.complete();
    await resolving;
  });

  test('failed initial sync does not activate draft cloud config', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.statusCode = HttpStatus.internalServerError;
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
      storage: _MemoryStorage(),
    );
    final draft = NextcloudConfig(
      serverUrl:
          'http://${server.address.address}:${server.port}/remote.php/dav/files/alice/TyLogVault',
      username: 'alice',
      password: 'secret',
    );

    expect(
      await controller.syncNow(
        trigger: 'setup',
        configOverride: draft,
        initialMode: InitialSyncMode.safeMerge,
      ),
      isFalse,
    );
    expect(controller.cloud, isNull);
    expect(controller.syncing, isFalse);
  });

  test(
    'autosave landing mid-sync does not spuriously flag a conflict',
    () async {
      // TestWidgetsFlutterBinding installs a global HttpOverrides that fakes
      // every HttpClient with 400 responses (to keep other widget tests off
      // the network); this test needs a real WebDAV round-trip, so lift it
      // for the duration of this test only.
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await _GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: _MemoryStorage(),
      );
      await _waitUntil(() => controller.index != null);
      final path = controller.note!;
      final original = controller.source;
      controller.cloud = server.config;

      // Baseline sync uploads the vault's starter content and clears the
      // slate for the sync under test.
      expect(await controller.syncNow(trigger: 'setup'), isTrue);
      expect(controller.syncConflicts, isEmpty);

      // Arm the gate so the *next* sync's remote listing stalls at a known
      // point, giving a deterministic (non-wall-clock) window to land an
      // autosave mid-sync, after sourceBeforeSync has already been captured.
      server.armGate();
      final syncFuture = controller.syncNow(trigger: 'manual');
      await server.gateReached.future;

      // The user typed during the sync; the 400ms autosave timer landed the
      // new content on disk before the sync finished.
      controller.edit('$original\nEdited during sync.\n');
      await controller.save(syncAfter: false);

      server.releaseGate.complete();
      expect(await syncFuture, isTrue);

      // Disk holds exactly what the editor shows (our own autosave) --
      // nothing diverged, so no conflict should have been filed. Checking
      // syncConflicts alone would not distinguish "never created" from
      // "created, then self-healed": either way `status` must never have
      // flashed the alarming "Needs attention" a genuine conflict would
      // cause, since concurrentConflict is set at creation time regardless
      // of any later self-heal.
      expect(controller.syncConflicts, isEmpty);
      expect(controller.status, isNot(contains('attention')));
      expect(
        await controller.vault!.storage.readText(path),
        contains('Edited during sync.'),
      );
    },
  );

  test(
    'typing after a mid-sync autosave does not spuriously flag a conflict',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await _GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final database = AnthorumDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final controller = WorkspaceController(
        database: Future.value(database),
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: _MemoryStorage(),
      );
      await _waitUntil(() => controller.index != null);
      final path = controller.note!;
      final original = controller.source;
      controller.cloud = server.config;

      expect(await controller.syncNow(trigger: 'setup'), isTrue);
      expect(controller.syncConflicts, isEmpty);

      server.armGate();
      final syncFuture = controller.syncNow(trigger: 'manual');
      await server.gateReached.future;

      // The 400ms autosave lands mid-sync, then the user keeps typing: the
      // editor buffer is now *ahead* of its own autosave on disk. Both
      // versions are this session's own writes — pausing to think must not
      // produce a "before the pause vs after the pause" conflict.
      controller.edit('$original\nEdited during sync.\n');
      await controller.save(syncAfter: false);
      controller.edit('$original\nEdited during sync.\nKept typing.\n');

      server.releaseGate.complete();
      expect(await syncFuture, isTrue);

      final revisions = await database.select(database.revisions).get();
      expect(revisions, hasLength(1));
      expect(revisions.single.payloadJson, contains('Kept typing.'));
      expect(controller.vault!.isPendingSyncWrite(path), isTrue);
      expect(controller.syncConflicts, isEmpty);
      expect(controller.status, isNot(contains('attention')));
      expect(
        await controller.vault!.storage.readText(path),
        contains('Kept typing.'),
      );
    },
  );

  test(
    'typing into a never-saved daily during a sync files no conflict',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await _GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      final storage = _MemoryStorage();
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      final path = controller.note!;
      expect(emptyDailyTemplate(path), isNotNull);
      if (await storage.exists(path)) await storage.delete(path);
      controller.cloud = server.config;

      expect(await controller.syncNow(trigger: 'setup'), isTrue);
      expect(controller.syncConflicts, isEmpty);
      expect(await storage.exists(path), isFalse);

      server.armGate();
      final syncFuture = controller.syncNow(trigger: 'manual');
      await server.gateReached.future;
      controller.edit('${controller.source}\nFirst words.\n');
      server.releaseGate.complete();
      expect(await syncFuture, isTrue);

      expect(controller.syncConflicts, isEmpty);
      expect(controller.status, isNot(contains('attention')));
      expect(await storage.readText(path), contains('First words.'));
    },
  );

  test(
    'a genuine foreign disk change during sync still files a conflict',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await _GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: _MemoryStorage(),
      );
      await _waitUntil(() => controller.index != null);
      final path = controller.note!;
      final original = controller.source;
      controller.cloud = server.config;

      expect(await controller.syncNow(trigger: 'setup'), isTrue);
      expect(controller.syncConflicts, isEmpty);

      server.armGate();
      final syncFuture = controller.syncNow(trigger: 'manual');
      await server.gateReached.future;

      // The editor changes (so editorChanged becomes true) but the disk is
      // written by something other than our own autosave, with content that
      // matches neither the original nor the edited editor text.
      controller.edit('$original\nEdited during sync.\n');
      await controller.vault!.storage.writeText(path, 'foreign disk content');

      server.releaseGate.complete();
      expect(await syncFuture, isTrue);

      expect(controller.syncConflicts, hasLength(1));
      expect(controller.syncConflicts.single.path, path);
    },
  );

  test(
    'edit() drives dirtyNotifier without notifying general listeners',
    () async {
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: _MemoryStorage(),
      );
      await _waitUntil(() => controller.index != null);
      final original = controller.source;

      var notifyCount = 0;
      controller.addListener(() => notifyCount++);
      var dirtyFlips = 0;
      controller.dirtyNotifier.addListener(() => dirtyFlips++);

      controller.edit('$original\nfirst edit\n');
      controller.edit('$original\nsecond edit\n'); // already dirty

      expect(notifyCount, 0, reason: 'keystrokes must not trigger a rebuild');
      expect(
        dirtyFlips,
        1,
        reason: 'only the false->true transition should fire',
      );
    },
  );

  test(
    'manual rebuild reports progress without notifying the workspace',
    () async {
      final storage = _MemoryStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'progress', name: 'Progress', path: '/not-used'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null && !controller.indexing);
      for (var i = 0; i < 205; i++) {
        await storage.writeText('notes/progress-$i.typ', '= Note $i\n');
      }
      var workspaceProgressEvents = 0;
      final progress = <double?>[];
      controller.addListener(() {
        if (controller.status.startsWith('Rebuilding index:')) {
          workspaceProgressEvents++;
        }
      });
      controller.syncProgressTick.addListener(
        () => progress.add(controller.rebuildProgress),
      );
      await controller.rebuildIndex(force: true);
      expect(progress.whereType<double>(), isNotEmpty);
      expect(workspaceProgressEvents, 0);
      expect(controller.rebuildProgress, isNull);
    },
  );

  test(
    'sync progress ticks notify syncProgressTick, not the general listener',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await _GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: _MemoryStorage(),
      );
      await _waitUntil(() => controller.index != null);
      controller.cloud = server.config;

      var notifyCount = 0;
      controller.addListener(() => notifyCount++);
      var tickCount = 0;
      controller.syncProgressTick.addListener(() => tickCount++);

      expect(await controller.syncNow(trigger: 'setup'), isTrue);

      expect(tickCount, greaterThan(0));
      // Bounded: only the handful of once-per-run transitions should hit the
      // general channel -- not once per file/stage transition. Those are start,
      // index-local-changes stage, the index publish, communities landing,
      // success, and finally. The index publish and communities were added when
      // the post-sync reindex moved onto `_scan`: it now publishes the index as
      // promptly as every other scan path instead of letting the end-of-sync
      // notify cover it. `refreshDerived` is unawaited, so its notify may or may
      // not land before syncNow returns -- hence a bound, not an equality.
      expect(notifyCount, lessThanOrEqualTo(8));
    },
  );

  test('resume skips recent syncs and polls after 60 seconds', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final server = await _GatedWebDavServer.start();
    server.includeRoot = true;
    addTearDown(() => server.server.close(force: true));
    final directory = await Directory.systemTemp.createTemp('anthorum_resume_');
    addTearDown(() => deleteTempDir(directory));
    var now = DateTime.utc(2026);
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
      now: () => now,
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
      storage: LocalVaultStorage(directory),
    );
    await controller.refreshIndex(always: true);
    controller.cloud = server.config;
    expect(await controller.syncNow(), isTrue);
    expect(await controller.syncNow(), isTrue);
    final syncedAt = controller.lastSyncAt;
    final before = server.propfinds;
    now = now.add(const Duration(seconds: 59));
    await controller.pollOnResume();
    expect(server.propfinds, before);
    now = now.add(const Duration(seconds: 1));
    await controller.pollOnResume();
    expect(server.propfinds, before + 1, reason: 'only the root etag probe');
    expect(controller.lastSyncAt, syncedAt, reason: 'no full sync ran');
    expect(controller.lastPollAt, now);
    now = now.add(const Duration(seconds: 59));
    await controller.pollOnResume();
    expect(server.propfinds, before + 1, reason: 'recent poll also counts');
  });

  test(
    'upload-only sync skips scanning; downloads refresh the index',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await _GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final storage = _MemoryStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      controller.deviceId = 'test-device';
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
        storage: storage,
      );
      await controller.refreshIndex(always: true);
      controller.cloud = server.config;
      storage.writes.clear();
      expect(await controller.syncNow(), isTrue);
      expect(controller.lastSync!.uploadedContent, greaterThan(0));
      expect(controller.lastSync!.requiresIndexRefresh, isFalse);
      expect(storage.writes, isNot(contains('_system/index/test-device.json')));

      server._files['notes/download.typ'] = utf8.encode(
        '#show: tylog.note.with(id: "download", title: "Download")\nBody',
      );
      server._etags['notes/download.typ'] = '"download"';
      expect(await controller.syncNow(), isTrue);
      expect(controller.lastSync!.requiresIndexRefresh, isTrue);
      expect(storage.writes, contains('_system/index/test-device.json'));
      expect(
        controller.index!.notes.any((note) => note.id == 'download'),
        isTrue,
      );
    },
  );

  test(
    'note-close finishes while its download scan is still running',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await _GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final inspector = _GatedPollInspector();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: inspector,
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
        storage: _MemoryStorage(),
      );
      await controller.refreshIndex(always: true);
      controller.cloud = server.config;
      server._files['notes/probe.typ'] = utf8.encode(
        '#show: tylog.note.with(id: "probe", title: "Probe")\nBody',
      );
      server._etags['notes/probe.typ'] = '"probe"';
      inspector.armed = true;
      try {
        expect(
          await controller
              .syncNow(trigger: 'note-close')
              .timeout(const Duration(seconds: 5)),
          isTrue,
        );
        await inspector.reached.future.timeout(const Duration(seconds: 5));
        expect(controller.syncing, isFalse);
      } finally {
        inspector.release.complete();
        await controller.refreshIndex(always: true);
      }
    },
  );

  test('UI sync waits for a service lock and then succeeds', () async {
    final storage = _MemoryStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
      storage: storage,
    );
    await controller.refreshIndex(always: true);
    controller.cloud = const NextcloudConfig(
      serverUrl: 'https://unused.invalid',
      username: 'alice',
      password: 'secret',
    );
    await VaultLock.acquire(storage, 'service');
    await HttpOverrides.runZoned(() async {
      var finished = false;
      final flight = controller.syncNow().whenComplete(() => finished = true);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(finished, isFalse);
      expect(await controller.syncNow(), isFalse, reason: 'one UI waiter');
      await VaultLock.release(storage, 'service');
      expect(await flight.timeout(const Duration(seconds: 3)), isTrue);
    }, createHttpClient: (_) => _ResolveHttpClient());
  });

  test(
    'UI sync asks the service to hand over, then gives up quietly after 30 seconds',
    () async {
      final storage = _MemoryStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
        storage: storage,
      );
      await controller.refreshIndex(always: true);
      controller.cloud = const NextcloudConfig(
        serverUrl: 'https://unused.invalid',
        username: 'alice',
        password: 'secret',
      );
      await VaultLock.acquire(storage, 'service');
      final status = controller.status;
      final elapsed = Stopwatch()..start();
      expect(await controller.syncNow(), isFalse);
      expect(
        elapsed.elapsed,
        greaterThanOrEqualTo(const Duration(seconds: 30)),
      );
      expect(controller.status, status);
      expect(controller.syncError, isNull);
      expect(await VaultLock.currentOwner(storage), 'service');
      expect(await VaultLock.handoverRequested(storage), isTrue);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'the post-sync reindex goes through the scan driver, not an inline one',
    () async {
      // The post-sync reindex is the *most frequent* reindex trigger — any sync
      // that changed anything — and it used to call `opened.rebuildIndex` inline,
      // bypassing the worker entirely. Nothing pinned that, so nothing noticed.
      //
      // The donor file is the observable proof: the inline call passed no
      // `deviceId`, so `_writeIndexDonor` never ran on this path. Going through
      // `_scan` supplies it, which both fixes the missing donor (peers were not
      // seeing this device's notes after a sync-triggered reindex) and shows the
      // reindex is on the shared driver rather than a hand-rolled copy.
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await _GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final storage = _MemoryStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      controller.deviceId = 'test-device';
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      controller.cloud = server.config;

      const donor = '_system/index/test-device.json';
      // Whatever the open-time rebuild published, so the assertion below is about
      // the sync path and not about openVault.
      await storage.delete(donor);

      // An unsaved edit guarantees the reindex branch is taken: syncNow flushes it,
      // which lifts savedRevision above indexedRevision.
      controller.edit(
        '#import "/_system/tylog.typ" as tylog\n// synced edit\n',
      );
      expect(await controller.syncNow(trigger: 'setup'), isTrue);
      expect(controller.lastSync!.requiresIndexRefresh, isFalse);
      expect(controller.indexedRevision, controller.savedRevision);

      expect(
        await storage.exists(donor),
        isTrue,
        reason:
            'the sync-triggered reindex did not publish the index donor, so it '
            'is not going through _scan',
      );
    },
  );

  test(
    'failed syncs refresh only downloaded content and report the error first',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await _GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final storage = _GatedScanStorage();
      final inspector = _FakeInspector();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: inspector,
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      controller.deviceId = 'test-device';
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      controller.cloud = server.config;
      const donor = '_system/index/test-device.json';

      server.propfindStatus = HttpStatus.unauthorized;
      storage.writes.clear();
      expect(await controller.syncNow(trigger: 'manual'), isFalse);
      expect(await controller.syncNow(trigger: 'manual'), isFalse);
      expect(
        storage.writes.where((path) => path == donor),
        isEmpty,
        reason: 'two 401s must not publish a new index',
      );

      server.propfindStatus = 207;
      server._files['notes/a.typ'] = utf8.encode('#let a = "remote"');
      server._etags['notes/a.typ'] = '"remote-a"';
      server._files['notes/b.typ'] = utf8.encode('#let b = "remote"');
      server._etags['notes/b.typ'] = '"remote-b"';
      server.failGets.add('notes/b.typ');
      final downloadedA = Completer<void>();
      server.onGet = (path) {
        if (path == 'notes/a.typ') {
          storage.armGate();
          downloadedA.complete();
        }
      };
      final scansBeforeFailure = inspector.calls;

      final failed = controller.syncNow(trigger: 'manual');
      await downloadedA.future.timeout(const Duration(seconds: 5));
      await storage.gateReached.future.timeout(const Duration(seconds: 5));
      expect(controller.syncError, isNotNull);
      expect(controller.syncing, isTrue);

      storage.release();
      expect(await failed.timeout(const Duration(seconds: 10)), isFalse);
      expect(inspector.calls, scansBeforeFailure + 1);
      expect(await storage.readText('notes/a.typ'), '#let a = "remote"');
    },
  );

  for (final failure in ['502', 'DNS']) {
    test(
      '$failure automatic failures stay quiet twice and manual reports immediately',
      () async {
        final previousOverrides = HttpOverrides.current;
        HttpOverrides.global = failure == 'DNS' ? _DnsFailureOverrides() : null;
        addTearDown(() => HttpOverrides.global = previousOverrides);
        final busyDelays = NextcloudSync.busyRetryDelays;
        NextcloudSync.busyRetryDelays = const [Duration.zero];
        addTearDown(() => NextcloudSync.busyRetryDelays = busyDelays);
        final server = await _GatedWebDavServer.start();
        addTearDown(() => server.server.close(force: true));
        server.propfindStatus = 502;
        var now = DateTime.utc(2026);
        final controller = WorkspaceController(
          taskScheduler: TaskScheduler(),
          inspector: _FakeInspector(),
          reconcileTasks: (_) async {},
          now: () => now,
        );
        addTearDown(controller.dispose);
        await controller.openVault(
          const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
          storage: _MemoryStorage(),
        );
        await _waitUntil(() => controller.index != null);
        controller.cloud = server.config;
        for (var attempt = 1; attempt <= 3; attempt++) {
          expect(await controller.syncNow(trigger: 'autosave'), isFalse);
          if (attempt < 3) {
            expect(controller.syncError, isNull);
            expect(controller.status, 'Offline — will sync when connected');
          } else {
            expect(controller.syncError, isNotNull);
          }
          now = now.add(const Duration(minutes: 2));
        }
        expect(await controller.syncNow(), isFalse);
        expect(controller.syncError, isNotNull);
      },
    );
  }

  test(
    'success resets failures; manual and ten-minute outages report at once',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final busyDelays = NextcloudSync.busyRetryDelays;
      NextcloudSync.busyRetryDelays = const [Duration.zero];
      addTearDown(() => NextcloudSync.busyRetryDelays = busyDelays);
      final server = await _GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      var now = DateTime.utc(2026);
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
        now: () => now,
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
        storage: _MemoryStorage(),
      );
      await _waitUntil(() => controller.index != null);
      controller.cloud = server.config;
      server.propfindStatus = 502;
      expect(await controller.syncNow(), isFalse);
      expect(controller.syncError, isNotNull);
      server.propfindStatus = 207;
      expect(await controller.syncNow(), isTrue);
      server.propfindStatus = 502;
      expect(await controller.syncNow(trigger: 'autosave'), isFalse);
      expect(controller.syncError, isNull);
      now = now.add(const Duration(minutes: 10));
      expect(await controller.syncNow(trigger: 'autosave'), isFalse);
      expect(controller.syncError, isNotNull);
    },
  );

  test(
    'autosave throttle allows immediate manual and background sync',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await _GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      var now = DateTime.utc(2026);
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
        now: () => now,
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
        storage: _MemoryStorage(),
      );
      await _waitUntil(() => controller.index != null);
      controller.cloud = server.config;
      expect(await controller.syncNow(trigger: 'autosave'), isTrue);
      now = now.add(const Duration(seconds: 119));
      expect(await controller.syncNow(trigger: 'autosave'), isFalse);
      expect(await controller.syncNow(), isTrue);
      expect(await controller.syncNow(trigger: 'background'), isTrue);
      expect(await controller.syncNow(trigger: 'note-close'), isFalse);
      now = now.add(const Duration(seconds: 1));
      expect(await controller.syncNow(trigger: 'autosave'), isTrue);
      server.uploaded.clear();
      final beforePush = server.propfinds;
      controller.edit(
        '${controller.source}\nPush within the full-sync throttle',
      );
      now = now.add(const Duration(seconds: 3));
      expect(await controller.save(syncAfter: false), isTrue);
      expect(await controller.syncNow(trigger: 'note-close'), isTrue);
      expect(server.uploaded, contains(controller.note));
      expect(
        server.propfinds,
        beforePush + 4,
        reason: 'push verifies only the uploaded path folders',
      );
    },
  );

  test(
    'an idle saved edit syncs after a long sync with a retained IME range',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await _GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      var now = DateTime.utc(2026);
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
        now: () => now,
        isComposing: () => true,
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
        storage: _MemoryStorage(),
      );
      await _waitUntil(() => controller.index != null);
      controller.cloud = server.config;
      expect(await controller.syncNow(), isTrue);
      server.uploaded.clear();
      server.armGate();
      final longSync = controller.syncNow(trigger: 'poll');
      await server.gateReached.future;
      controller.edit('${controller.source}\nIdle edit');
      expect(controller.editingRecently, isTrue);
      now = now.add(const Duration(minutes: 4));
      await controller.save();
      // Let the queued maintenance encounter the active sync and reschedule.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      server.releaseGate.complete();
      expect(await longSync, isTrue);
      await _waitUntil(() => controller.lastSync?.trigger == 'autosave');
      expect(server.uploaded, contains(controller.note));
      expect(controller.editingRecently, isFalse);
    },
  );

  test('sync errors explain resumable network and authentication failures', () {
    expect(
      friendlySyncError(const SocketException('offline')),
      contains('Progress was saved'),
    );
    expect(
      friendlySyncError(const HttpException('PROPFIND unexpected status 401')),
      'Nextcloud rejected the login. Re-enter the app password.',
    );
    expect(
      friendlySyncError(const HttpException('PROPFIND 401'), peer: true),
      'The other device does not share this vault yet. Accept it there.',
    );
    // The digits of a status code in a path or an id are no status code.
    for (final digits in ['401', '404', '507']) {
      final said = friendlySyncError(
        StateError('Could not write notes/room-$digits.typ'),
      );
      expect(
        said,
        'Sync stopped before completion: '
        'Could not write notes/room-$digits.typ',
      );
    }
    expect(
      friendlySyncError(WebDavStatusException('PUT notes/a.typ 507', 507)),
      'Nextcloud is out of storage space.',
    );
    // A paired device is no server: its errors never name Nextcloud.
    for (final error in <Object>[
      const SocketException('offline'),
      TimeoutException('late'),
      const HandshakeException('bad'),
      WebDavStatusException('PUT 503', 503),
      const HttpException('PROPFIND 401'),
      const HttpException('PROPFIND 404'),
      const HttpException('PROPFIND invalid file metadata: size'),
      const HttpException('PUT 507'),
    ]) {
      expect(
        friendlySyncError(error, peer: true),
        isNot(contains('Nextcloud')),
        reason: '$error',
      );
    }
    // resolveConflict's etag-mismatch guard throws a StateError whose own
    // message tells the user what to do; friendlySyncError must not swallow
    // that into a generic message, since the fallback path is the only thing
    // that surfaces it. The guard now refreshes and re-decides first, so this
    // only fires when the remote genuinely became something else — and the
    // message says so rather than "run sync and review".
    expect(
      friendlySyncError(StateError(NextcloudSync.remoteMovedDuringResolve)),
      contains(NextcloudSync.remoteMovedDuringResolve),
    );
  });

  test('stopCloudPolling cancels a running poll timer', () async {
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
      storage: _MemoryStorage(),
    );
    await _waitUntil(() => controller.index != null);
    controller.cloud = NextcloudConfig(
      serverUrl: 'http://127.0.0.1:1/remote.php/dav/files/alice/TyLogVault',
      username: 'alice',
      password: 'secret',
    );

    controller.startCloudPolling();
    expect(controller.hasActiveCloudPoll, isTrue);

    controller.stopCloudPolling();
    expect(controller.hasActiveCloudPoll, isFalse);
  });

  testWidgets('foreground probes continue during post-sync indexing', (
    tester,
  ) async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    var now = DateTime.utc(2026, 10, 6);
    late _TimerPollingController controller;
    late _GatedWebDavServer server;
    late Directory directory;
    late _GatedPollInspector inspector;
    await tester.runAsync(() async {
      inspector = _GatedPollInspector();
      directory = await Directory.systemTemp.createTemp('anthorum_poll_timer_');
      server = await _GatedWebDavServer.start();
      server.includeRoot = true;
      controller = _TimerPollingController(
        ioZone: Zone.current,
        inspector: inspector,
        now: () => now,
      );
      await controller.openVault(
        const VaultEntry(id: 'poll', name: 'Poll', path: '/not-used'),
        storage: LocalVaultStorage(directory),
      );
      await controller.refreshIndex(always: true);
      controller.cloud = server.config;
      expect(await controller.syncNow(), isTrue);
      expect(await controller.syncNow(), isTrue);
      server.rootProbes = 0;
      server.rootEtag = 'W/"root-first-gzip"';
    });
    addTearDown(() async {
      inspector.release.complete();
      controller.stopCloudPolling();
      await tester.runAsync(() async {
        await controller.flight;
        await controller.refreshIndex(always: true);
        controller.dispose();
        await server.server.close(force: true);
        await deleteTempDir(directory);
      });
    });
    controller.startCloudPolling();

    Future<void> tick() async {
      now = now.add(const Duration(seconds: 20));
      await tester.pump(const Duration(seconds: 20));
    }

    await tick();
    await tester.runAsync(() => controller.flight);
    expect(server.rootProbes, 1);
    await tick();
    await tester.runAsync(() => controller.flight);
    expect(
      server.rootProbes,
      2,
      reason: 'unchanged probes keep the timer alive',
    );

    const path = 'notes/probe.typ';
    server._files[path] = utf8.encode(
      '#show: tylog.note.with(id: "probe", title: "Probe")\nFirst',
    );
    server._etags[path] = '"file-first"';
    server.rootEtag = '"root-second"';
    inspector.armed = true;
    await tick();
    await tester.runAsync(() => inspector.reached.future);
    expect(
      controller.syncing,
      isFalse,
      reason: 'a completed sync must release polling before its slow index',
    );
    await tester.runAsync(() => controller.flight);
    final before = server.rootProbes;

    server._files[path] = utf8.encode(
      '#show: tylog.note.with(id: "probe", title: "Probe")\nSecond',
    );
    server._etags[path] = '"file-second"';
    server.rootEtag = '"root-third"';
    await tick();
    await tester.runAsync(() => controller.flight);
    expect(
      server.rootProbes,
      greaterThan(before),
      reason: 'the next probe runs within 20 seconds of a completed run',
    );
    await tester.runAsync(() async {
      expect(
        await controller.vault!.storage.readText(path),
        contains('Second'),
      );
    });
    await tick();
    await tester.runAsync(() => controller.flight);
    await tick();
    await tester.runAsync(() => controller.flight);
    controller.stopCloudPolling();
    await tester.runAsync(() async {
      final events = (await controller.vault!.storage.readText(
        '.anthorum/sync_trace.jsonl',
      )).trim().split('\n').map((line) => jsonDecode(line) as Map);
      final probes = events.where((e) => e['event'] == 'probe').toList();
      expect(probes.where((e) => e['changed'] == true), hasLength(2));
      expect(
        probes.where((e) => e['changed'] == false),
        hasLength(2),
        reason: 'unchanged probes are traced at most once per minute',
      );
    });
  });

  test('poll gate skips only a clean, known, unchanged root etag', () {
    expect(
      canSkipPoll(dirty: false, lastEtag: '"same"', currentEtag: 'same'),
      isTrue,
    );
    expect(
      canSkipPoll(dirty: true, lastEtag: '"same"', currentEtag: '"same"'),
      isFalse,
    );
    expect(
      canSkipPoll(dirty: false, lastEtag: '"before"', currentEtag: '"after"'),
      isFalse,
    );
    expect(
      canSkipPoll(dirty: false, lastEtag: null, currentEtag: '"same"'),
      isFalse,
    );
    expect(
      canSkipPoll(dirty: false, lastEtag: '"same"', currentEtag: null),
      isFalse,
    );
  });

  test(
    'poll pauses rejected credentials until config changes or retry runs',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await _GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      var now = DateTime.utc(2026);
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
        now: () => now,
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: _MemoryStorage(),
      );
      await _waitUntil(() => controller.index != null);
      controller.cloud = server.config;
      server.propfindStatus = HttpStatus.unauthorized;
      server.armGate();

      final first = controller.pollTick();
      await server.gateReached.future;
      await controller.pollTick();
      expect(server.propfinds, 1, reason: 'preflight stays single-flight');
      server.releaseGate.complete();
      await first;
      expect(server.propfinds, 1);

      now = now.add(const Duration(hours: 1));
      await controller.pollTick();
      expect(server.propfinds, 1, reason: '401 pauses automatic attempts');

      // The same pause applies to forbidden credentials and automatic startup,
      // resume, and autosave triggers after a manual auth failure.
      server.propfindStatus = HttpStatus.forbidden;
      controller.cloud = NextcloudConfig(
        serverUrl: server.config.serverUrl,
        username: 'alice',
        password: 'forbidden',
      );
      await controller.pollTick();
      final after403 = server.propfinds;
      expect(await controller.syncNow(trigger: 'setup'), isFalse);
      expect(await controller.syncNow(trigger: 'resume'), isFalse);
      expect(await controller.syncNow(trigger: 'autosave'), isFalse);
      expect(
        server.propfinds,
        after403,
        reason: 'automatic triggers stay paused after 403',
      );

      server.propfindStatus = 207;
      controller.cloud = NextcloudConfig(
        serverUrl: server.config.serverUrl,
        username: 'alice',
        password: 'changed',
      );
      await controller.pollTick();
      // One more than the bare sync: the first successful pass also uploads
      // the vault's Nextcloud hint (_system/settings/nextcloud.json).
      expect(
        server.propfinds,
        9,
        reason: 'changed credentials retry automatically',
      );

      expect(await controller.syncNow(trigger: 'retry'), isTrue);
      expect(server.propfinds, 10, reason: 'retry bypasses the auth pause');
    },
  );

  test('poll backoff grows to five minutes and resets after success', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final server = await _GatedWebDavServer.start();
    addTearDown(() => server.server.close(force: true));
    var now = DateTime.utc(2026);
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
      now: () => now,
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
      storage: _MemoryStorage(),
    );
    await _waitUntil(() => controller.index != null);
    controller.cloud = server.config;
    server.propfindStatus = HttpStatus.internalServerError;

    for (final delay in const [25, 50, 100, 200, 300]) {
      final before = server.propfinds;
      await controller.pollTick();
      expect(server.propfinds, before + 2);
      now = now.add(Duration(seconds: delay - 1));
      await controller.pollTick();
      expect(server.propfinds, before + 2);
      now = now.add(const Duration(seconds: 1));
    }

    server.propfindStatus = 207;
    final beforeSuccess = server.propfinds;
    await controller.pollTick();
    // + 1 for the vault's Nextcloud hint, uploaded by the first success.
    expect(server.propfinds, beforeSuccess + 7);

    server.propfindStatus = HttpStatus.internalServerError;
    final beforeResetFailure = server.propfinds;
    await controller.pollTick();
    expect(server.propfinds, beforeResetFailure + 2);
    now = now.add(const Duration(seconds: 24));
    await controller.pollTick();
    expect(server.propfinds, beforeResetFailure + 2);
    now = now.add(const Duration(seconds: 1));
    await controller.pollTick();
    expect(server.propfinds, beforeResetFailure + 4);
  });

  test(
    'a poll tick clears a phantom conflict instead of staying stuck forever',
    () async {
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: _MemoryStorage(),
      );
      await _waitUntil(() => controller.index != null);
      // Simulate self-heal: the in-memory list still holds a conflict, but
      // its record was already deleted from (or never written to) disk.
      controller.syncConflicts = [
        SyncConflict(
          id: 'phantom',
          path: 'notes/gone.typ',
          recordPath: '.anthorum/conflicts/phantom.json',
          createdAt: DateTime.utc(2026),
          localExists: true,
          remoteExists: true,
        ),
      ];
      expect(controller.hasSyncConflicts, isTrue);

      await controller.pollTick();

      expect(controller.hasSyncConflicts, isFalse);
      expect(controller.syncConflicts, isEmpty);
    },
  );

  test(
    'a pending conflict no longer suspends sync for the rest of the vault',
    () async {
      // The A24 sat 695 articles behind for four hours because five junk
      // conflicts - none of them files the user had touched - suspended
      // polling vault-wide. The sync loop already skips conflicted paths one
      // by one, so the rest of the vault was never in danger.
      // TestWidgetsFlutterBinding fakes every HttpClient; this test needs the
      // real one to reach the loopback server.
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);

      final server = await _GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final storage = _MemoryStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      controller.deviceId = 'test-device';
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      controller.cloud = server.config;

      // A conflict record that is real on disk, so refreshSyncConflicts keeps
      // it rather than clearing it as a phantom.
      await storage.writeText(
        '.anthorum/conflicts/stuck.json',
        jsonEncode({
          'id': 'stuck',
          'path': 'articles/junk.typ',
          'createdAt': DateTime.utc(2026).toIso8601String(),
          'localExists': true,
          'remoteExists': true,
        }),
      );
      await controller.refreshSyncConflicts();
      expect(controller.hasSyncConflicts, isTrue);

      // An unrelated local note that has never been uploaded.
      await storage.writeText('notes/unrelated.typ', '#let x = 1\n');

      await controller.pollTick();
      await _waitUntil(() => !controller.syncing);

      expect(
        server.uploaded,
        contains('notes/unrelated.typ'),
        reason: 'the rest of the vault must keep syncing',
      );
      expect(
        controller.hasSyncConflicts,
        isTrue,
        reason: 'the conflict itself still waits for review',
      );
    },
  );

  test('reloadReadingState merges device files, newest openedAt wins, '
      'corrupt files are skipped', () async {
    final storage = _MemoryStorage();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    const entry = VaultEntry(id: 'fake', name: 'Fake', path: '/not-used');
    await controller.openVault(entry, storage: storage);
    await _waitUntil(() => controller.index != null && !controller.rebuilding);

    // Missing directory → empty merged state, no throw.
    await controller.reloadReadingState();
    expect(controller.mergedReading, isEmpty);

    await storage.writeText(
      '_system/reading/aaaa.json',
      jsonEncode({
        'schema': 1,
        'recent': [
          {
            'path': 'articles/a.typ',
            'openedAt': '2026-07-17T10:00:00Z',
            'progress': 0.4,
          },
          {
            'path': 'articles/b.typ',
            'openedAt': '2026-07-18T09:00:00Z',
            'progress': 0.2,
          },
        ],
      }),
    );
    await storage.writeText(
      '_system/reading/bbbb.json',
      jsonEncode({
        'schema': 1,
        'recent': [
          {
            'path': 'articles/a.typ',
            'openedAt': '2026-07-18T08:00:00Z',
            'progress': 0.9,
          },
        ],
      }),
    );
    await storage.writeText('_system/reading/broken.json', 'not json{');

    await controller.reloadReadingState();
    expect(controller.mergedReading, hasLength(2));
    // Sorted newest-first; per-path newest openedAt wins (device bbbb's
    // fresher read of a.typ at 0.9 beats aaaa's 0.4).
    expect(controller.mergedReading.first.path, 'articles/b.typ');
    final a = controller.mergedReading.last;
    expect(a.path, 'articles/a.typ');
    expect(a.progress, 0.9);
  });

  test(
    'refreshIndex during an in-flight scan waits for the queued rescan',
    () async {
      final storage = _GatedScanStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      // Settle any scan the open kicked off, so the gate below catches ours.
      await controller.refreshIndex(always: true);

      // Stall a scan right after it snapshots the file listing.
      storage.armGate();
      final first = controller.refreshIndex(always: true);
      await storage.gateReached.future;

      // A note lands mid-scan — the stalled pass's listing predates it, so
      // only the queued repeat can index it. The second refreshIndex must
      // not return until that repeat ran (the Problems-screen fix buttons
      // read fresh results right after this call).
      await controller.vault!.saveNote(
        'notes/MidScan.typ',
        '#show: tylog.note.with(id: "mid-scan", title: "Mid scan")\nBody',
      );
      final second = controller.refreshIndex(always: true);

      storage.release();
      await first;
      await second;

      expect(
        controller.index!.notesByPath.containsKey('notes/MidScan.typ'),
        isTrue,
      );
    },
  );

  test(
    'rating and deletion during a scan queue one follow-up without cancelling',
    () async {
      final storage = _GatedScanStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(
          id: 'mutations',
          name: 'Mutations',
          path: '/mutations',
        ),
        storage: storage,
      );
      await _waitUntil(() => controller.index != null);
      const kept = 'articles/kept.typ';
      const removed = 'articles/removed.typ';
      const source = '''
#show: tylog.note.with(
  id: "article",
  title: "Article",
  kind: "article",
  properties: ("rating": "unread",),
)
''';
      await controller.vault!.saveNote(kept, source);
      await controller.vault!.saveNote(
        removed,
        source.replaceAll('article', 'removed'),
      );
      await controller.refreshIndex(always: true);
      expect(controller.index!.notesByPath, containsPair(kept, isNotNull));
      expect(controller.index!.notesByPath, containsPair(removed, isNotNull));

      storage.armGate();
      final scan = controller.refreshIndex(always: true);
      await storage.gateReached.future;
      final rating = controller.mutateNote(
        kept,
        (value) => replaceNoteProperty(value, 'rating', '4'),
      );
      await controller.vault!.storage.delete(removed);
      final deletionRefresh = controller.refreshIndex(always: true);
      storage.release();
      await scan;
      await Future.wait([rating, deletionRefresh]);

      expect(controller.cancelRebuild, isFalse);
      expect(controller.status, isNot('Index rebuild cancelled'));
      final keptNote = controller.index!.notesByPath[kept];
      expect(keptNote, isNotNull);
      expect(keptNote!.properties['rating'], '4');
      expect(controller.index!.notesByPath, isNot(contains(removed)));
    },
  );

  test('shouldRolloverToday detects a calendar day change', () {
    final openedAt = DateTime(2026, 7, 15, 23, 55);
    expect(
      shouldRolloverToday(
        openedAt: openedAt,
        now: DateTime(2026, 7, 15, 23, 59),
      ),
      isFalse,
    );
    expect(
      shouldRolloverToday(openedAt: openedAt, now: DateTime(2026, 7, 16, 0, 1)),
      isTrue,
    );
    expect(
      shouldRolloverToday(
        openedAt: DateTime(2026, 12, 31, 23, 59),
        now: DateTime(2027, 1, 1, 0, 1),
      ),
      isTrue,
    );
  });

  test(
    'desktop-managed indexing projects every note into its database',
    () async {
      final storage = _MemoryStorage();
      final database = AnthorumDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
        reconcileTasks: (_) async {},
        databaseForVault: (_) async => database,
      );
      addTearDown(controller.dispose);
      final entry = VaultEntry(
        id: 'desktop',
        name: 'Desktop vault',
        path: '/projection-test',
      );
      await controller.openVault(entry, storage: storage);
      for (var i = 0; i < 50; i++) {
        await storage.writeText(
          'notes/note-$i.typ',
          '#show: tylog.note.with(id: "note-$i", title: "Note $i")\nBody',
        );
      }

      // A duplicate an earlier projection wrote under the header id of an
      // imported note; it has no revisions and must be removed.
      await database.projectNodes([
        const NodeData(
          id: 'note-1',
          type: 'note',
          title: 'Dup',
          content: '',
          attributesJson: '{"path":"notes/note-1.typ"}',
          createdAtMs: 1,
          updatedAtMs: 1,
        ),
      ]);
      await database.projectNodes([
        const NodeData(
          id: 'note-0',
          type: 'note',
          title: 'Kept',
          content: '',
          attributesJson: '{}',
          createdAtMs: 1,
          updatedAtMs: 1,
        ),
      ]);

      // An imported file keeps its mapped node id, as in persistNoteSource.
      await database
          .into(database.importJobs)
          .insert(
            const ImportJobData(
              id: 'job',
              sourceKind: 'logseq',
              sourceFingerprint: 'sha',
              status: 'completed',
              totalCount: 1,
              completedCount: 1,
              createdAtMs: 1,
              updatedAtMs: 1,
              errorJson: '{}',
            ),
          );
      await database
          .into(database.importItems)
          .insert(
            const ImportItemData(
              jobId: 'job',
              sourcePath: 'pages/n1.md',
              sourceSha256: 'x',
              state: 'written',
              targetNodeId: 'imported-1',
              targetPath: 'notes/note-1.typ',
              errorJson: '{}',
              updatedAtMs: 2,
            ),
          );

      await controller.refreshIndex(always: true);

      final rows = await database.select(database.nodes).get();
      expect(rows.map((n) => n.id), contains('imported-1'));
      expect(rows.map((n) => n.id), isNot(contains('note-1')));
      expect(rows, hasLength(50));
      expect(rows.firstWhere((n) => n.id == 'note-0').title, 'Kept');
      expect(await database.searchNodeIds('note 7'), contains('note-7'));
      expect(await database.nodeProjectionComplete(), isTrue);
    },
  );

  test('closing the vault while the index goes into its database is no '
      'error', () async {
    final root = await Directory.systemTemp.createTemp('closing-');
    addTearDown(() => deleteTempDir(root));
    late final WorkspaceController controller;
    final database = _ClosedDatabase(() => controller.dispose());
    addTearDown(database.close);
    // No inspector: only the real worker's way reported it.
    controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
      databaseForVault: (_) async => database,
    );
    await controller.openVault(
      VaultEntry(id: 'closing', name: 'Closing', path: root.path),
    );
    await LocalVaultStorage(root).writeText(
      'notes/a.typ',
      '#show: tylog.note.with(id: "a", title: "A")\nBody',
    );
    await controller.refreshIndex(always: true);
    expect(database.asked, isTrue);
  });

  test('a page sync deleted leaves the index after the poll scan and a '
      'reopen (A24 W45.21)', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final server = await _GatedWebDavServer.start();
    addTearDown(() => server.server.close(force: true));
    final root = await Directory.systemTemp.createTemp('w45-21');
    addTearDown(() => deleteTempDir(root));
    final database = AnthorumDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final entry = VaultEntry(id: 'a24', name: 'A24', path: root.path);
    WorkspaceController open() => WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: _FakeInspector(),
      reconcileTasks: (_) async {},
      databaseForVault: (_) async => database,
    )..deviceId = 'a24';
    final controller = open();
    addTearDown(controller.dispose);
    await controller.openVault(entry, storage: LocalVaultStorage(root));
    controller.cloud = server.config;
    expect(await controller.syncNow(trigger: 'setup'), isTrue);
    const path = 'notes/lighting.typ';
    expect(await controller.createPage('lighting'), path);
    expect(await controller.syncNow(trigger: 'autosave'), isTrue);
    expect(server._files, contains(path));

    server._files.remove(path);
    expect(await controller.syncNow(trigger: 'poll'), isTrue);
    expect(controller.lastSync?.deletedLocal, 1);
    await _waitUntil(() => !controller.indexing);
    expect(File('${root.path}/$path').existsSync(), isFalse);
    expect(controller.index!.notesByPath, isNot(contains(path)));

    final reopened = open();
    addTearDown(reopened.dispose);
    await reopened.openVault(entry, storage: LocalVaultStorage(root));
    await _waitUntil(() => reopened.index != null && !reopened.indexing);
    expect(reopened.index!.notesByPath, isNot(contains(path)));
  });
}

class _GatedStartupSyncController extends WorkspaceController {
  _GatedStartupSyncController()
    : super(
        taskScheduler: TaskScheduler(),
        inspector: _FakeInspector(),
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

class _TimerPollingController extends WorkspaceController {
  _TimerPollingController({
    required this.ioZone,
    required super.inspector,
    required super.now,
  }) : super(taskScheduler: TaskScheduler(), reconcileTasks: (_) async {});

  final Zone ioZone;
  Future<void> flight = Future.value();

  @override
  Future<void> pollTick({bool remoteChanged = false}) =>
      flight = ioZone.run(() => super.pollTick(remoteChanged: remoteChanged));
}

class _GatedPollInspector extends _FakeInspector {
  bool armed = false;
  final reached = Completer<void>();
  final release = Completer<void>();

  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async {
    if (armed && input.path == 'notes/probe.typ') {
      if (!reached.isCompleted) reached.complete();
      await release.future;
    }
    return super.inspect(input);
  }
}

class _FakeInspector implements TypstInspector {
  int calls = 0;

  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async {
    calls++;
    final note = scanNote(input.path, input.source);
    return [
      TypstMetadataRecord(
        label: '<tylog-note>',
        value: {
          'schema': 1,
          'entity': 'note',
          'id': note.id,
          'title': note.title,
          'kind': note.kind,
          'date': note.date,
          'tags': note.tags,
          'aliases': note.aliases,
          'properties': note.properties,
        },
      ),
    ];
  }
}

/// Stalls every armed `list()` call *after* it has captured its snapshot, so
/// a test can land a write that the in-flight scan's listing predates —
/// exactly the "file saved while a scan runs" race the coalesced-rescan
/// logic exists for.
class _GatedScanStorage extends _MemoryStorage {
  Completer<void>? _armed;
  Object? scanError;
  Completer<void> gateReached = Completer<void>();

  void armGate() {
    gateReached = Completer<void>();
    _armed = Completer<void>();
  }

  void release() {
    final gate = _armed;
    _armed = null;
    gate?.complete();
  }

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    final result = await super.list(path: path, recursive: recursive);
    final gate = _armed;
    if (gate != null) {
      if (!gateReached.isCompleted) gateReached.complete();
      await gate.future;
    }
    final error = scanError;
    scanError = null;
    if (error != null) throw error;
    return result;
  }
}

class _GatedOpenStorage extends _MemoryStorage {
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

class _SnapshotReadStorage extends _MemoryStorage {
  String? _path;
  Completer<void> reached = Completer<void>();
  Completer<void> _release = Completer<void>();

  void arm(String path) {
    _path = path;
    reached = Completer<void>();
    _release = Completer<void>();
  }

  void release() {
    _path = null;
    _release.complete();
  }

  @override
  Future<String> readText(String path) async {
    final result = await super.readText(path);
    if (path == _path) {
      _path = null;
      reached.complete();
      await _release.future;
    }
    return result;
  }
}

/// Fails writes on demand, to prove a lost write is never silent.
class _FailingWriteStorage extends _MemoryStorage {
  bool failWrites = false;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (failWrites && path.endsWith('.typ')) {
      throw const FileSystemException('disk full');
    }
    return super.writeBytes(path, bytes);
  }
}

class _GatedWriteStorage extends _MemoryStorage {
  Completer<void> gateReached = Completer<void>();
  Completer<void> _release = Completer<void>();
  var _gateWrite = false;

  void armWrite() {
    gateReached = Completer<void>();
    _release = Completer<void>();
    _gateWrite = true;
  }

  void releaseWrite() {
    _gateWrite = false;
    _release.complete();
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (_gateWrite && path.endsWith('.typ')) {
      _gateWrite = false;
      gateReached.complete();
      await _release.future;
    }
    return super.writeBytes(path, bytes);
  }
}

/// Real sockets, past the test binding's fake HttpClient.
class _RealHttp extends HttpOverrides {}

class _MemoryStorage extends VaultStorage {
  final Map<String, Uint8List> _files = {};

  /// Paths written, so a test can assert a write did *not* happen.
  final writes = <String>[];
  final Set<String> _directories = {''};

  @override
  Future<void> createDirectory(String path) async {
    if (path.isEmpty) return;
    final parts = path.split('/');
    for (var i = 1; i <= parts.length; i++) {
      _directories.add(parts.take(i).join('/'));
    }
  }

  @override
  Future<void> delete(String path) async {
    _files.removeWhere((key, _) => key == path || key.startsWith('$path/'));
    _directories.removeWhere((key) => key == path || key.startsWith('$path/'));
  }

  @override
  Future<bool> exists(String path) async =>
      _files.containsKey(path) || _directories.contains(path);

  @override
  Future<String> hash(String path) async =>
      sha256.convert(_files[path]!).toString();

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    final prefix = path.isEmpty ? '' : '$path/';
    bool included(String candidate) {
      if (!candidate.startsWith(prefix) || candidate == path) return false;
      return recursive || !candidate.substring(prefix.length).contains('/');
    }

    return [
      for (final directory in _directories)
        if (included(directory))
          VaultStorageEntry(path: directory, isDirectory: true),
      for (final entry in _files.entries)
        if (included(entry.key))
          VaultStorageEntry(
            path: entry.key,
            isDirectory: false,
            size: entry.value.length,
            modified: DateTime.utc(2026, 7, 14),
          ),
    ];
  }

  @override
  Future<Uint8List> readBytes(String path) async => _files[path]!;

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final bytes = _files[path];
    if (bytes != null) {
      return VaultStorageEntry(
        path: path,
        isDirectory: false,
        size: bytes.length,
        modified: DateTime.utc(2026, 7, 14),
      );
    }
    return _directories.contains(path)
        ? VaultStorageEntry(path: path, isDirectory: true)
        : null;
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    writes.add(path);
    final slash = path.lastIndexOf('/');
    if (slash > 0) await createDirectory(path.substring(0, slash));
    _files[path] = Uint8List.fromList(bytes);
  }
}

/// A storage double whose recursive listing blocks until [gate] completes,
/// simulating a slow full-vault scan (e.g. Android SAF) so tests can observe
/// state while the background index rebuild is still in flight. Non-recursive
/// listing (used by the fast open path, e.g. sync-conflict lookup) is left
/// unblocked so `openVault` itself does not hang.
class _GatedStorage extends _MemoryStorage {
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

/// A minimal WebDAV double whose remote listing (PROPFIND) can be paused
/// mid-request via [armGate], then resumed via [releaseGate]. This gives a
/// deterministic window to observe/mutate state while a real `syncNow()` is
/// in flight, without relying on wall-clock timing races.
class _GatedWebDavServer {
  _GatedWebDavServer._(this.server);

  static const _root = '/remote.php/dav/files/alice/TyLogVault/';

  final HttpServer server;
  final Map<String, List<int>> _files = {};

  /// Paths the client PUT, so a test can assert what actually synced.
  final uploaded = <String>[];

  /// Fail every PUT past this many, so a batch can half-succeed.
  int? failUploadsAfter;
  int propfindStatus = 207;
  int propfinds = 0;
  bool includeRoot = false;
  String rootEtag = '"root-first"';
  int rootProbes = 0;
  final failGets = <String>{};
  void Function(String path)? onGet;
  final Map<String, String> _etags = {};
  var _gateArmed = false;
  var gateReached = Completer<void>();
  var releaseGate = Completer<void>();

  static Future<_GatedWebDavServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final instance = _GatedWebDavServer._(server);
    instance._listen();
    return instance;
  }

  NextcloudConfig get config => NextcloudConfig(
    serverUrl:
        'http://${server.address.address}:${server.port}'
        '/remote.php/dav/files/alice/TyLogVault',
    username: 'alice',
    password: 'secret',
  );

  /// Arms the gate for the next PROPFIND only.
  void armGate() {
    _gateArmed = true;
    gateReached = Completer<void>();
    releaseGate = Completer<void>();
  }

  void _listen() {
    server.listen((request) async {
      final path = request.uri.path.startsWith(_root)
          ? request.uri.path.substring(_root.length)
          : '';
      switch (request.method) {
        case 'MKCOL':
          request.response.statusCode = HttpStatus.methodNotAllowed;
        case 'PROPFIND':
          propfinds++;
          if (_gateArmed) {
            _gateArmed = false;
            gateReached.complete();
            await releaseGate.future;
          }
          request.response.statusCode = propfindStatus;
          request.response.write('<d:multistatus xmlns:d="DAV:">');
          if (includeRoot) {
            final depth = request.headers.value('Depth');
            if (depth == '0') rootProbes++;
            request.response.write(
              '<d:response><d:href>$_root</d:href><d:propstat><d:prop>'
              '<d:resourcetype><d:collection/></d:resourcetype>'
              '<d:getetag>$rootEtag</d:getetag>'
              '</d:prop></d:propstat></d:response>',
            );
          }
          for (final entry in _files.entries) {
            if (includeRoot && request.headers.value('Depth') == '0') continue;
            request.response.write(
              '<d:response><d:href>$_root${entry.key}</d:href>'
              '<d:propstat><d:prop>'
              '<d:getlastmodified>'
              '${HttpDate.format(DateTime.now().toUtc())}'
              '</d:getlastmodified>'
              '<d:getetag>${_etags[entry.key]}</d:getetag>'
              '<d:getcontentlength>${entry.value.length}</d:getcontentlength>'
              '</d:prop></d:propstat></d:response>',
            );
          }
          request.response.write('</d:multistatus>');
        case 'GET':
          final bytes = _files[path];
          if (failGets.contains(path)) {
            request.response.statusCode = HttpStatus.internalServerError;
          } else if (bytes == null) {
            request.response.statusCode = HttpStatus.notFound;
          } else {
            request.response.headers.set(HttpHeaders.etagHeader, _etags[path]!);
            request.response.add(bytes);
            onGet?.call(path);
          }
        case 'PUT':
          final bytes = await request.fold<List<int>>(
            [],
            (all, chunk) => all..addAll(chunk),
          );
          if (failUploadsAfter != null &&
              uploaded.length >= failUploadsAfter!) {
            request.response.statusCode = HttpStatus.internalServerError;
            break;
          }
          _files[path] = bytes;
          uploaded.add(path);
          _etags[path] = '"etag-${DateTime.now().microsecondsSinceEpoch}"';
          request.response.statusCode = HttpStatus.created;
          request.response.headers.set('OC-Etag', _etags[path]!);
        default:
          request.response.statusCode = HttpStatus.methodNotAllowed;
      }
      await request.response.close();
    });
  }
}

class _DnsFailureOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _DnsFailureClient();
}

class _DnsFailureClient implements HttpClient {
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    throw const SocketException('Failed host lookup');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

// In-memory DAV probe: no sockets or external account.
class _ResolveHttpClient implements HttpClient {
  _ResolveHttpClient({this.remoteBody});
  final String? remoteBody;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _ResolveRequest(url, method, remoteBody);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _ResolveHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _ResolveRequest implements HttpClientRequest {
  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.drain<void>();
  _ResolveRequest(this.url, this.method, this.remoteBody);
  final String? remoteBody;
  @override
  final String method;
  final Uri url;
  @override
  final headers = _ResolveHeaders();
  @override
  Future<HttpClientResponse> close() async =>
      _ResolveResponse(url, method, remoteBody);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _ResolveResponse extends Stream<List<int>> implements HttpClientResponse {
  _ResolveResponse(this.url, this.method, this.remoteBody);
  final String? remoteBody;
  final String method;
  final Uri url;
  @override
  final headers = _ResolveHeaders();
  @override
  int get statusCode => method == 'MKCOL'
      ? 405
      : method == 'PUT'
      ? 201
      : method == 'GET'
      ? 200
      : 207;
  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;
  @override
  int get contentLength =>
      remoteBody == null ? 0 : utf8.encode(remoteBody!).length;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(
    utf8.encode(
      method == 'GET' && remoteBody != null
          ? remoteBody!
          : remoteBody != null
          ? '<d:multistatus xmlns:d="DAV:"><d:response><d:href>/remote.php/dav/files/alice/Vault/notes/restored.typ</d:href><d:propstat><d:prop><d:getlastmodified>Thu, 08 Oct 2026 12:00:00 GMT</d:getlastmodified><d:getcontentlength>${utf8.encode(remoteBody!).length}</d:getcontentlength></d:prop></d:propstat></d:response></d:multistatus>'
          : '<d:multistatus xmlns:d="DAV:"><d:response><d:href>${url.path}</d:href><d:propstat><d:prop><d:getlastmodified>Thu, 08 Oct 2026 12:00:00 GMT</d:getlastmodified></d:prop></d:propstat></d:response></d:multistatus>',
    ),
  ).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _GatedMountStorage extends _MemoryStorage {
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

class _GatedGitHub extends GitHubClient {
  final started = Completer<void>();
  final release = Completer<void>();
  @override
  Future<String> commitSha(String repo, String ref) async {
    started.complete();
    await release.future;
    return 'new';
  }

  @override
  Future<Uint8List> downloadZipball(String repo, String ref) async =>
      Uint8List.fromList(
        ZipEncoder().encode(
          Archive()..addFile(ArchiveFile.string('root/note.typ', 'remote')),
        ),
      );
}

class _PackageGatedStorage extends _MemoryStorage {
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

/// Its vault is closed while notes are written to it.
class _ClosedDatabase extends AnthorumDatabase {
  _ClosedDatabase(this.onProject) : super(NativeDatabase.memory());

  final void Function() onProject;
  var asked = false;

  @override
  Future<void> projectNodes(Iterable<NodeData> projected) async {
    if (!asked) onProject();
    asked = true;
    throw StateError('the connection was closed');
  }
}
