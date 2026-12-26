import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum/vault.dart' show Vault, emptyDailyTemplate;
import '../support/awake_calls.dart';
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

  test('an index scan and a sync run keep the computer at work', () async {
    final directory = await Directory.systemTemp.createTemp('awake-');
    addTearDown(() => deleteTempDir(directory));
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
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

  test('scanned issues survive index publication and later refreshes', () async {
    final dir = await Directory.systemTemp.createTemp('issue-publication');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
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

  test(
    'index-derived state is computed once per index, not per build',
    () async {
      final storage = MemoryVault();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);

      await controller.openVault(
        const VaultEntry(id: 'derived', name: 'Derived', path: '/not-used'),
        storage: storage,
      );
      await waitUntil(() => controller.index != null);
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
      await waitUntil(() => controller.indexRevision > revisionAfterOpen);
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

  test('a derivation landing after dispose does not throw', () async {
    final storage = MemoryVault();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    await controller.openVault(
      const VaultEntry(id: 'disposed', name: 'Disposed', path: '/not-used'),
      storage: storage,
    );
    await waitUntil(() => controller.index != null);

    // Kick off a derivation and tear the controller down underneath it, the
    // way closing a vault or a hot restart does.
    final pending = controller.refreshDerived();
    controller.dispose();
    await expectLater(pending, completes);
  });

  test(
    'a scan that changes nothing does not rewrite the search index',
    () async {
      // The search index is ~43 MB of JSON encoded to ~12 MB of gzip.
      // buildStorage returns the *same instance* when every note hit the cache,
      // so identity is an exact "nothing to write" test. The worker path has
      // always had that guard; this in-process path - the one the suite
      // overwhelmingly exercises - and the Android background service did not,
      // so every no-op scan rewrote the whole file.
      final storage = MemoryVault();
      // Lazy daily creation requires an explicit persisted note fixture.
      await Vault.withStorage(storage).ensureCreated();
      const daily = 'daily/2026/10/2026-10-05.typ';
      await storage.writeText(
        daily,
        '${emptyDailyTemplate(daily)}Fixture body',
      );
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

  test(
    'database save failure preserves typed bytes and marks reindex pending',
    () async {
      final storage = MemoryVault();
      final database = AnthorumDatabase(NativeDatabase.memory());
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        database: Future.value(database),
      );
      addTearDown(controller.dispose);
      addTearDown(database.close);
      await controller.openVault(
        const VaultEntry(id: 'database-failure', name: 'Database', path: '/db'),
        storage: storage,
      );
      await waitUntil(() => controller.index != null);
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
    'manual rebuild reports progress without notifying the workspace',
    () async {
      final storage = MemoryVault();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        const VaultEntry(id: 'progress', name: 'Progress', path: '/not-used'),
        storage: storage,
      );
      await waitUntil(() => controller.index != null && !controller.indexing);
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
    'upload-only sync skips scanning; downloads refresh the index',
    () async {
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

      server.files['notes/download.typ'] = utf8.encode(
        '#show: tylog.note.with(id: "download", title: "Download")\nBody',
      );
      server.etags['notes/download.typ'] = '"download"';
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
      final server = await GatedWebDavServer.start();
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
        storage: MemoryVault(),
      );
      await controller.refreshIndex(always: true);
      controller.cloud = server.config;
      server.files['notes/probe.typ'] = utf8.encode(
        '#show: tylog.note.with(id: "probe", title: "Probe")\nBody',
      );
      server.etags['notes/probe.typ'] = '"probe"';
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

  testWidgets('foreground probes continue during post-sync indexing', (
    tester,
  ) async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    var now = DateTime.utc(2026, 10, 6);
    late _TimerPollingController controller;
    late GatedWebDavServer server;
    late Directory directory;
    late _GatedPollInspector inspector;
    await tester.runAsync(() async {
      inspector = _GatedPollInspector();
      directory = await Directory.systemTemp.createTemp('anthorum_poll_timer_');
      server = await GatedWebDavServer.start();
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
    server.files[path] = utf8.encode(
      '#show: tylog.note.with(id: "probe", title: "Probe")\nFirst',
    );
    server.etags[path] = '"file-first"';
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

    server.files[path] = utf8.encode(
      '#show: tylog.note.with(id: "probe", title: "Probe")\nSecond',
    );
    server.etags[path] = '"file-second"';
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

  test('reloadReadingState merges device files, newest openedAt wins, '
      'corrupt files are skipped', () async {
    final storage = MemoryVault();
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    const entry = VaultEntry(id: 'fake', name: 'Fake', path: '/not-used');
    await controller.openVault(entry, storage: storage);
    await waitUntil(() => controller.index != null && !controller.rebuilding);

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
      final storage = GatedScanStorage();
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
      final storage = GatedScanStorage();
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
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
      await waitUntil(() => controller.index != null);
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

  test(
    'desktop-managed indexing projects every note into its database',
    () async {
      final storage = MemoryVault();
      final database = AnthorumDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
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
    final server = await GatedWebDavServer.start();
    addTearDown(() => server.server.close(force: true));
    final root = await Directory.systemTemp.createTemp('w45-21');
    addTearDown(() => deleteTempDir(root));
    final database = AnthorumDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final entry = VaultEntry(id: 'a24', name: 'A24', path: root.path);
    WorkspaceController open() => WorkspaceController(
      taskScheduler: TaskScheduler(),
      inspector: ScanInspector(),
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
    expect(server.files, contains(path));

    server.files.remove(path);
    expect(await controller.syncNow(trigger: 'poll'), isTrue);
    expect(controller.lastSync?.deletedLocal, 1);
    await waitUntil(() => !controller.indexing);
    expect(File('${root.path}/$path').existsSync(), isFalse);
    expect(controller.index!.notesByPath, isNot(contains(path)));

    final reopened = open();
    addTearDown(reopened.dispose);
    await reopened.openVault(entry, storage: LocalVaultStorage(root));
    await waitUntil(() => reopened.index != null && !reopened.indexing);
    expect(reopened.index!.notesByPath, isNot(contains(path)));
  });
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

class _GatedPollInspector extends ScanInspector {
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
