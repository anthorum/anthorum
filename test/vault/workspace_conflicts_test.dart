import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/sync_versions.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_lock.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum/vault.dart' show Vault, emptyDailyTemplate;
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

  test('the link resolver exists as soon as the index does, at open', () async {
    // The mention-chip icon path (_resolveKind) resolves links on every span
    // rebuild. It used to build a whole-vault LinkResolver per chip; it now reads
    // the retained one, so that one must exist the moment `index` does — not
    // after the first scan lands. openVault's fast path assigns index from
    // index.json and does not go through _retainIndex, so it is the gap that
    // mattered: the editor renders chips during exactly that window.
    final storage = MemoryVault();

    // First open leaves a current index.json behind.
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
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      const VaultEntry(id: 'warm', name: 'Warm vault', path: '/not-used'),
      storage: storage,
    );

    // Deliberately no waitUntil on the scan: this asserts the state right after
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

  test('a bulk resolve clears every record it covers', () async {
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
      const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
      storage: storage,
    );
    await waitUntil(() => controller.index != null);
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

  test('a batch skips records that vanished under it', () async {
    // Every iteration reloads syncConflicts from disk, and that reload
    // self-heals - so a record captured in the snapshot can already be gone.
    // Resolving it anyway uploads the live local file for a path that no
    // longer disagrees, and counts work that did not happen.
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
      const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
      storage: storage,
    );
    await waitUntil(() => controller.index != null);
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
      const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
      storage: storage,
    );
    await waitUntil(() => controller.index != null);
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
      await waitUntil(() => controller.index != null);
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
      expect(controller.syncError, contains("The server can't be reached"));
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
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: MemoryVault(),
      );
      await waitUntil(() => controller.index != null);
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
      await waitUntil(() => controller.index != null);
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
        createHttpClient: (_) => ResolveHttpClient(),
      );
      expect(resolved, isTrue);
      expect(await storage.readText(path), 'Accepted remote prose');
      controller.edit('${controller.source}!');
      await controller.save(syncAfter: false);
      expect(await storage.readText(path), 'Accepted remote prose!');
    },
  );

  for (final (local, path) in [
    (true, 'notes/a.typ'),
    (false, 'notes/a.typ'),
    // The app's own folder too: a person is asked about its files as well.
    (true, '_system/bibliography.yml'),
    (false, '_system/bibliography.yml'),
  ]) {
    test('a resolved ${local ? 'local' : 'synced'} conflict keeps what the '
        'choice drops, $path', () async {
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
      await waitUntil(() => controller.index != null);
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
        createHttpClient: (_) => ResolveHttpClient(),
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
      await waitUntil(() => controller.index != null);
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
        await waitUntil(
          () => controller.status == 'Waiting for the running sync…',
        );
        controller.edit('New typing while resolving');
        await controller.save(syncAfter: false);
        await VaultLock.release(storage, 'service');
        expect(await resolving, isFalse);
      }, createHttpClient: (_) => ResolveHttpClient());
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
    await waitUntil(() => controller.index != null);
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
      await waitUntil(() => controller.index != null);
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
    await waitUntil(() => controller.index != null);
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
    await waitUntil(() => controller.index != null);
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
    await waitUntil(() => controller.index != null);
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
    await waitUntil(() => controller.index != null);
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
      final server = await GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: MemoryVault(),
      );
      await waitUntil(() => controller.index != null);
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

  test('a sync that deletes the open page closes it', () async {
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
      const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
      storage: MemoryVault(),
    );
    await waitUntil(() => controller.index != null);
    const path = 'notes/trip.typ';
    await controller.vault!.saveNote(path, '#show: note.with(title: "Trip")');
    controller.replaceNote(path, await controller.vault!.readText(path));
    final left = <String>[];
    controller.onPageGone = (path, movedTo) {
      left.add(path);
      if (movedTo != null) left.add(movedTo);
    };
    controller.cloud = server.config;
    expect(await controller.syncNow(trigger: 'setup'), isTrue);
    expect(server.files.remove(path), isNotNull);
    expect(await controller.syncNow(trigger: 'manual'), isTrue);
    expect(left, [path]);
    expect(controller.note, isNull);
    expect(await controller.vault!.storage.exists(path), isFalse);
    expect(controller.syncConflicts, isEmpty);
  });

  test(
    'typing after a mid-sync autosave does not spuriously flag a conflict',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final server = await GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final database = AnthorumDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final controller = WorkspaceController(
        database: Future.value(database),
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: MemoryVault(),
      );
      await waitUntil(() => controller.index != null);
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
      final server = await GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      final storage = MemoryVault();
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: storage,
      );
      await waitUntil(() => controller.index != null);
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
      final server = await GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: MemoryVault(),
      );
      await waitUntil(() => controller.index != null);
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
    'a poll tick clears a phantom conflict instead of staying stuck forever',
    () async {
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: MemoryVault(),
      );
      await waitUntil(() => controller.index != null);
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

      final server = await GatedWebDavServer.start();
      addTearDown(() => server.server.close(force: true));
      final storage = MemoryVault();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      controller.deviceId = 'test-device';
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local vault', path: '/not-used'),
        storage: storage,
      );
      await waitUntil(() => controller.index != null);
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
      await waitUntil(() => !controller.syncing);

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

  group('texts of two programs on this device', () {
    late _WatchedVault storage;
    late WorkspaceController controller;
    const path = 'notes/a.typ';

    setUp(() async {
      storage = _WatchedVault();
      controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'local', name: 'Local', path: '/not-used'),
        storage: storage,
      );
      await waitUntil(() => controller.index != null);
      await storage.writeText(path, 'Mine');
      controller.replaceNote(path, 'Mine');
    });

    test('a choice does not replace an edit made since it was shown', () async {
      await createSyncConflict(
        controller.vault!,
        path,
        localBytes: utf8.encode('Mine'),
        remoteBytes: utf8.encode('Theirs'),
        local: true,
      );
      final conflict = (await loadSyncConflicts(controller.vault!)).single;
      await storage.writeText(path, 'Mine, and more');
      final resolved = await controller.resolveConflict(
        conflict,
        SyncConflictResolution.keepRemote,
        here: (bytes: utf8.encode('Mine')),
        reindex: false,
      );
      expect(resolved, isFalse);
      expect(
        controller.syncError,
        contains(NextcloudSync.localMovedDuringResolve),
      );
      expect(await storage.readText(path), 'Mine, and more');
      expect(await loadSyncConflicts(controller.vault!), hasLength(1));
    });

    test('a save keeps the outside text also when the conflicts are read '
        'meanwhile', () async {
      controller.edit('Typed here');
      expect(await controller.save(syncAfter: false), isTrue);
      await storage.writeText(path, 'Outside');
      controller.edit('Typed here, more');
      storage.beforeWrite = (written) async {
        if (written == path) await loadSyncConflicts(controller.vault!);
      };
      expect(await controller.save(syncAfter: false), isTrue);
      expect(await storage.readText(path), contains('Typed here, more'));
      final kept = (await loadSyncConflicts(controller.vault!)).single;
      expect(await storage.readText(kept.remoteSnapshot!), 'Outside');
    });

    test('the outside text is kept before the page replaces it', () async {
      await storage.writeText(path, 'Outside');
      controller.edit('Typed here');
      List<SyncConflict>? atSave;
      storage.beforeWrite = (written) async {
        if (written == path) {
          atSave ??= await loadSyncConflicts(controller.vault!);
        }
      };
      await controller.keepOutsideText('Outside');
      expect(atSave, isNotNull);
      expect(await storage.readText(path), contains('Typed here'));
      final kept = (await loadSyncConflicts(controller.vault!)).single;
      expect(controller.syncConflicts.single.path, path);
      expect(await storage.readText(kept.remoteSnapshot!), 'Outside');
    });
  });
}

/// Real sockets, past the test binding's fake HttpClient.
class _RealHttp extends HttpOverrides {}

class _WatchedVault extends MemoryVault {
  Future<void> Function(String path)? beforeWrite;

  @override
  Future<void> writeText(String path, String value) async {
    await beforeWrite?.call(path);
    await super.writeText(path, value);
  }
}
