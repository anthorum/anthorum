import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:anthorum/github/mount_fetcher.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        GroupMember,
        GroupRole,
        GroupSpace,
        Mount,
        MountSource,
        createGroupSpace,
        groupSpacePath,
        setGroupRole,
        writeGroupMe;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/database/revision_publisher.dart';
import 'package:anthorum/pdf/pdf_reader_store.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/unsaved_text.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_lock.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/sync_when.dart';
import 'package:anthorum/workspace_controller.dart';
import '../support/memory_vault.dart';
import '../support/scan_inspector.dart';
import '../support/temp_dir.dart';
import '../sync/support/webdav_server.dart';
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

  test('a deleted page leaves the server without another change', () async {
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
      const VaultEntry(id: 'local', name: 'Local box', path: '/not-used'),
      storage: storage,
    );
    controller.cloud = nextcloudConfig(server);
    await storage.writeText('notes/shed.typ', 'Made-up note');
    await storage.writeText('notes/pond.typ', 'Another made-up note');
    expect(await controller.syncNow(), isTrue);
    expect(remote.containsKey('notes/shed.typ'), isTrue);

    expect(await controller.deleteNote('notes/shed.typ'), isTrue);
    final deadline = DateTime.now().add(const Duration(seconds: 8));
    while (remote.containsKey('notes/shed.typ') &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(remote.containsKey('notes/shed.typ'), isFalse);
  });

  test('GitHub paths isolate vaults and repository refs', () async {
    final root = await Directory.systemTemp.createTemp('mount-paths');
    addTearDown(() => deleteTempDir(root));
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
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
      inspector: ScanInspector(),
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

  for (final changed in [false, true]) {
    test('kept text of a repository page comes back with it'
        '${changed ? ', also beside newer text' : ''}', () async {
      final root = await Directory.systemTemp.createTemp('mount-kept');
      addTearDown(() => deleteTempDir(root));
      final cache = Directory('${root.path}/mounts');
      final mountDir = Directory('${cache.path}/939bb46a04c3/repo-17a31e6abc');
      await mountDir.create(recursive: true);
      final page = File('${mountDir.path}/note.typ');
      await page.writeAsString(changed ? 'theirs' : 'original');
      await File('${mountDir.path}/.tylog-mount.json').writeAsString(
        jsonEncode({
          'blobs': {'note.typ': 'cached-sha'},
        }),
      );
      final vaultDir = Directory('${root.path}/vault');
      final storage = LocalVaultStorage(vaultDir);
      final kept = Directory('${root.path}/kept');
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        mountCacheDirectory: cache,
        unsavedFolder: kept,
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
      controller.close('Closed');
      UnsavedTextStore(kept).keep('local', (
        path: 'ext/repo/note.typ',
        text: 'the last words',
        known: ['original'],
      ));
      await controller.openVault(
        VaultEntry(id: 'local', name: 'Local', path: vaultDir.path),
        storage: storage,
      );
      final read = await controller.readNoteSnapshot('ext/repo/note.typ');
      expect(read.source, contains('the last words'));
      expect(read.source, changed ? contains('theirs') : 'the last words');
      expect(kept.listSync(), isEmpty);
      final entries = await (await controller.githubOutbox).entriesFor('repo');
      expect(entries, hasLength(1));
    });
  }

  test('autosave sync keeps the engine running offscreen', () async {
    final storage = MemoryVault();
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
      inspector: ScanInspector(),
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
    }, createHttpClient: (_) => ResolveHttpClient());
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
      final storage = MemoryVault();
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
        inspector: ScanInspector(),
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
      }, createHttpClient: (_) => ResolveHttpClient());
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
    final storage = MemoryVault();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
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
    }, createHttpClient: (_) => ResolveHttpClient(remoteBody: after));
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
    final storage = MemoryVault();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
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
    }, createHttpClient: (_) => ResolveHttpClient());
    expect(controller.status, 'Needs attention');
    // A forked revision history is reported via status only; it is not a failed sync.
    expect(controller.syncError, isNull);
    expect(await storage.exists(path), isTrue);
  });

  test(
    'late sync success and failure cannot clear newer vault state',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      Future<void> run({required bool fail}) async {
        final server = await GatedWebDavServer.start();
        addTearDown(() => server.server.close(force: true));
        server.propfindStatus = 207;
        final controller = WorkspaceController(
          taskScheduler: TaskScheduler(),
          inspector: ScanInspector(),
          reconcileTasks: (_) async {},
        );
        addTearDown(controller.dispose);
        await controller.openVault(
          const VaultEntry(id: 'old-sync', name: 'Old', path: '/old'),
          storage: MemoryVault(),
        );
        await waitUntil(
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
          storage: MemoryVault(),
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

  for (final fails in [false, true]) {
    test('a sync that brings another role applies it at once'
        '${fails ? ', also when it fails after that' : ''}', () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      const space = GroupSpace(
        id: 'trip-1',
        name: 'Trip',
        rolesAt: 1,
        members: [
          GroupMember(
            id: 'teo',
            name: 'Teo',
            role: GroupRole.owner,
            knowsRoles: true,
          ),
          GroupMember(id: 'ana', name: 'Ana', knowsRoles: true),
        ],
      );
      final storage = MemoryVault(), theirs = MemoryVault();
      await Vault.withStorage(storage).ensureCreated();
      await createGroupSpace(storage, space);
      await writeGroupMe(storage, 'ana');
      await createGroupSpace(theirs, space);
      await writeGroupMe(theirs, 'teo');
      await setGroupRole(theirs, 'ana', GroupRole.read, now: DateTime.now());
      server.files[groupSpacePath] = theirs.files[groupSpacePath]!;
      server.etags[groupSpacePath] = '"theirs"';
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'trip', name: 'Trip', path: '/trip'),
        storage: storage,
      );
      expect(controller.groupReadOnly, isFalse);
      var told = 0;
      controller
        ..onGroupChanged = (() => told++)
        ..cloud = server.config;
      if (fails) {
        server.files['notes/z.typ'] = utf8.encode('= Z');
        server.etags['notes/z.typ'] = '"z"';
        server.failGets.add('notes/z.typ');
      }
      expect(await controller.syncNow(trigger: 'startup'), !fails);
      await pumpEventQueue();
      expect(controller.groupReadOnly, isTrue);
      expect(told, 1);
    });
  }

  test('who only reads a vault is known when it first shows', () async {
    final storage = MemoryVault();
    await Vault.withStorage(storage).ensureCreated();
    await createGroupSpace(
      storage,
      const GroupSpace(
        id: 'trip-1',
        name: 'Trip',
        rolesAt: 1,
        members: [
          GroupMember(
            id: 'teo',
            name: 'Teo',
            role: GroupRole.owner,
            knowsRoles: true,
          ),
          GroupMember(
            id: 'ana',
            name: 'Ana',
            role: GroupRole.read,
            knowsRoles: true,
          ),
        ],
      ),
    );
    await writeGroupMe(storage, 'ana');
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    final said = <bool>[];
    controller.addListener(() {
      if (controller.vault != null) said.add(controller.groupReadOnly);
    });
    await controller.openVault(
      const VaultEntry(id: 'trip', name: 'Trip', path: '/trip'),
      storage: storage,
    );
    expect(said, isNotEmpty);
    expect(said, everyElement(isTrue));
  });

  test('sync of a missing daily keeps its in-memory template', () async {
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
    await controller.openVault(
      const VaultEntry(id: 'missing-daily', name: 'Daily', path: '/db'),
      storage: MemoryVault(),
    );
    final template = controller.source;
    controller.cloud = server.config;
    expect(await controller.syncNow(trigger: 'startup'), isTrue);
    expect(controller.source, template);
    expect(await controller.vault!.exists(controller.note!), isFalse);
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
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local box', path: '/not-used'),
      storage: MemoryVault(),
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
    'sync progress ticks notify syncProgressTick, not the general listener',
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
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local box', path: '/not-used'),
        storage: MemoryVault(),
      );
      await waitUntil(() => controller.index != null);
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
    final server = await GatedWebDavServer.start();
    server.includeRoot = true;
    addTearDown(() => server.server.close(force: true));
    final directory = await Directory.systemTemp.createTemp('anthorum_resume_');
    addTearDown(() => deleteTempDir(directory));
    var now = DateTime.utc(2026);
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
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

  test('UI sync waits for a service lock and then succeeds', () async {
    final storage = MemoryVault();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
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
    }, createHttpClient: (_) => ResolveHttpClient());
  });

  test(
    'UI sync asks the service to hand over, then gives up quietly after 30 seconds',
    () async {
      final storage = MemoryVault();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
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
    'failed syncs refresh only downloaded content and report the error first',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final storage = GatedScanStorage();
      final inspector = ScanInspector();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: inspector,
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      controller.deviceId = 'test-device';
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local box', path: '/not-used'),
        storage: storage,
      );
      await waitUntil(() => controller.index != null);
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
      server.files['notes/a.typ'] = utf8.encode('#let a = "remote"');
      server.etags['notes/a.typ'] = '"remote-a"';
      server.files['notes/b.typ'] = utf8.encode('#let b = "remote"');
      server.etags['notes/b.typ'] = '"remote-b"';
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
        final server = await GatedWebDavServer.start();
        addTearDown(() => server.server.close(force: true));
        server.propfindStatus = 502;
        var now = DateTime.utc(2026);
        final controller = WorkspaceController(
          taskScheduler: TaskScheduler(),
          inspector: ScanInspector(),
          reconcileTasks: (_) async {},
          now: () => now,
        );
        addTearDown(controller.dispose);
        await controller.openVault(
          const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
          storage: MemoryVault(),
        );
        await waitUntil(() => controller.index != null);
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
      final server = await GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      var now = DateTime.utc(2026);
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        now: () => now,
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
        storage: MemoryVault(),
      );
      await waitUntil(() => controller.index != null);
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
      final server = await GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      var now = DateTime.utc(2026);
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        now: () => now,
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
        storage: MemoryVault(),
      );
      await waitUntil(() => controller.index != null);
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
      final server = await GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      var now = DateTime.utc(2026);
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        now: () => now,
        isComposing: () => true,
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
        storage: MemoryVault(),
      );
      await waitUntil(() => controller.index != null);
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
      await waitUntil(() => controller.lastSync?.trigger == 'autosave');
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
    for (final error in <Object>[
      const SocketException('offline'),
      const HandshakeException('no'),
      for (final code in [401, 404, 502, 507])
        WebDavStatusException('PROPFIND $code', code),
    ]) {
      expect(
        friendlySyncError(error, webDav: true),
        allOf(contains(RegExp('server|WebDAV')), isNot(contains('Nextcloud'))),
      );
    }
    expect(
      friendlySyncError(const HttpException('PROPFIND 401'), peer: true),
      'The other device no longer lets this one in. Remove each device on '
      'the other one, then share again.',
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
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local box', path: '/not-used'),
      storage: MemoryVault(),
    );
    await waitUntil(() => controller.index != null);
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

  test('while sync waits only a person starts one', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final server = await GatedWebDavServer.start();
    addTearDown(() => server.server.close(force: true));
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SyncWhen.instance
      ..start(paces: const {'wifi': 'asked'})
      ..stop();
    addTearDown(
      () => SyncWhen.instance
        ..start(paces: const {})
        ..stop(),
    );
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local box', path: '/not-used'),
      storage: MemoryVault(),
    );
    await waitUntil(() => controller.index != null);
    controller.cloud = server.config;
    await controller.pollTick();
    for (final trigger in ['autosave', 'note-close', 'background', 'startup']) {
      expect(await controller.syncNow(trigger: trigger), isFalse);
    }
    expect(server.propfinds, 0);
    await controller.syncNow();
    expect(server.propfinds, greaterThan(0));
  });

  test(
    'poll pauses rejected credentials until config changes or retry runs',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      var now = DateTime.utc(2026);
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        now: () => now,
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local box', path: '/not-used'),
        storage: MemoryVault(),
      );
      await waitUntil(() => controller.index != null);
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

  test('a word the keyboard holds and a change on the server join', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final server = await GatedWebDavServer.start();
    addTearDown(() => server.server.close(force: true));
    final storage = MemoryVault();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local box', path: '/not-used'),
      storage: storage,
    );
    await waitUntil(() => controller.index != null);
    const path = 'notes/a.typ';
    const text = 'first line\n\nsecond line\n\nthird line\n';
    await storage.writeText(path, text);
    controller.replaceNote(path, text);
    controller.cloud = server.config;
    expect(await controller.syncNow(trigger: 'manual'), isTrue);
    expect(utf8.decode(server.files[path]!), text);

    server.files[path] = utf8.encode(text.replaceFirst('third', 'other third'));
    server.etags[path] = '"changed"';
    controller.flushEditor = () {
      controller.flushEditor = null;
      controller.edit(text.replaceFirst('first line', 'first line typed'));
    };
    expect(await controller.syncNow(trigger: 'manual'), isTrue);
    expect(controller.syncConflicts, isEmpty);
    expect(
      await storage.readText(path),
      allOf(contains('first line typed'), contains('other third')),
    );
  });

  test('poll backoff grows to five minutes and resets after success', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final server = await GatedWebDavServer.start();
    addTearDown(() => server.server.close(force: true));
    var now = DateTime.utc(2026);
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
      now: () => now,
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'local', name: 'Local box', path: '/not-used'),
      storage: MemoryVault(),
    );
    await waitUntil(() => controller.index != null);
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
