import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/anthorum_core.dart' show recordDeletion;
import 'package:anthorum_core/graph.dart';
import 'package:anthorum_core/search_index.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/vault_worker.dart';
import '../support/temp_dir.dart';

/// The worker's protocol, without the native Typst: `_createInspector` fails
/// here and the scan falls back to source parsing. The native path is covered by
/// `integration_test/ci/vault_worker_test.dart`.
/// Waits until the worker has dropped its idle search index. The limit only
/// ends a wait that would never succeed; the `expect` after it then fails.
Future<void> _searchReleased(VaultWorkerClient worker) async {
  final clock = Stopwatch()..start();
  while (await worker.searchResident &&
      clock.elapsed < const Duration(seconds: 15)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  Future<({Directory root, VaultEntry entry})> seed(int notes) async {
    final root = await Directory.systemTemp.createTemp('anthorum_worker_unit_');
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    await vault.ensureCreated();
    for (var i = 0; i < notes; i++) {
      await vault.saveNote(
        'notes/Note$i.typ',
        '''#import "/_system/tylog.typ" as tylog
#show: tylog.note.with(id: "note-$i", title: "Note $i", tags: ("unit",))
#tylog.tag("unit")
#tylog.task(id: "task-$i", text: "Do $i")
''',
      );
    }
    return (
      root: root,
      entry: VaultEntry(id: 'unit', name: 'Unit', path: root.path),
    );
  }

  test('a search the worker can not answer fails, it is not empty', () async {
    final seeded = await seed(1);
    final worker = await VaultWorkerClient.spawn(entry: seeded.entry);
    await worker.run(const RebuildIndexCommand(stale: {})).drain<void>();
    expect(await worker.search('unit'), isNotEmpty);
    // It dies with the question on its way.
    final waiting = worker.search('unit');
    final failed = expectLater(
      waiting.then((found) => found.isEmpty ? throw 'empty' : found),
      anyOf(completes, throwsA(isA<VaultWorkerStopped>())),
    );
    await worker.kill();
    await failed;
    await expectLater(
      worker.search('unit'),
      throwsA(isA<VaultWorkerStopped>()),
    );
    expect(await worker.communities(), isNull);
    await worker.flushSearch();
    await worker.dispose();
    expect(await worker.search('unit'), isEmpty);
  });

  test('worker reports what still uses a deleted page', () async {
    final seeded = await seed(1);
    final storage = LocalVaultStorage(seeded.root);
    await recordDeletion(
      storage,
      path: 'notes/Gone.typ',
      source:
          '#import "/_system/tylog.typ" as tylog\n'
          '#show: tylog.note.with(id: "gone-1", title: "Gone")\n\n'
          'A sentence long enough to be found again in another file.\n',
      device: 'other',
    );
    await storage.createDirectory('_system/agent-memory');
    await storage.writeText(
      '_system/agent-memory/left.json',
      '{"note": "gone-1"}\n',
    );
    final worker = await VaultWorkerClient.spawn(entry: seeded.entry);
    addTearDown(worker.dispose);
    final events = await worker
        .run(const RebuildIndexCommand(stale: {}))
        .toList();
    expect(
      events.whereType<PkmsBuiltEvent>().single.report.problems.map(
        (problem) => problem.code,
      ),
      contains('deleted-note-leftover'),
    );
  });

  test('worker indexes and removes mounted notes', () async {
    final seeded = await seed(0);
    final folder = await Directory.systemTemp.createTemp('worker_mount_');
    addTearDown(() => deleteTempDir(folder));
    await File('${folder.path}/external.typ').writeAsString('= Mounted note');
    final worker = await VaultWorkerClient.spawn(entry: seeded.entry);
    addTearDown(worker.dispose);
    final first = await worker
        .run(
          RebuildIndexCommand(
            stale: const {},
            mountPaths: {'ref': folder.path},
          ),
        )
        .toList();
    expect(first.whereType<WorkFailedEvent>(), isEmpty);
    expect(
      first.whereType<IndexBuiltEvent>().last.index.notesByPath,
      contains('ext/ref/external.typ'),
    );
    final second = await worker
        .run(const RebuildIndexCommand(stale: {}))
        .toList();
    expect(second.whereType<WorkFailedEvent>(), isEmpty);
    expect(
      second.whereType<IndexBuiltEvent>().last.index.notesByPath,
      isNot(contains('ext/ref/external.typ')),
    );
  });

  test('a cache with a mount sends only local tasks before the scan', () async {
    final seeded = await seed(1);
    final folder = await Directory.systemTemp.createTemp('worker_tasks_');
    addTearDown(() => deleteTempDir(folder));
    await File(
      '${folder.path}/outside.typ',
    ).writeAsString('#tylog.task(id: "outside", text: "Other vault")');
    final first = await VaultWorkerClient.spawn(entry: seeded.entry);
    addTearDown(first.dispose);
    final scan = await first
        .run(
          RebuildIndexCommand(
            stale: const {},
            mountPaths: {'ref': folder.path},
          ),
        )
        .toList();
    expect(scan.whereType<IndexBuiltEvent>().last.index.tasks, hasLength(2));

    final reopened = await VaultWorkerClient.spawn(entry: seeded.entry);
    addTearDown(reopened.dispose);
    final events = await reopened
        .run(const RebuildIndexCommand(stale: {}))
        .toList();
    final preview = events.first as CachedTasksEvent;
    expect(preview.tasks.single.id, 'task-0');
  });

  test('the worker saves a waiting index on flush and on dispose', () async {
    final seeded = await seed(1);
    final worker = await VaultWorkerClient.spawn(entry: seeded.entry);
    addTearDown(worker.dispose);
    final vault = Vault(seeded.root);
    Future<void> pass(String title) async {
      await vault.saveNote(
        'notes/Note0.typ',
        '#import "/_system/tylog.typ" as tylog\n'
            '#show: tylog.note.with(id: "note-0", title: "$title")\n',
      );
      await worker
          .run(const RebuildIndexCommand(stale: {'notes/Note0.typ'}))
          .toList();
    }

    Future<String?> saved() async =>
        (await vault.loadIndex())?.notesByPath['notes/Note0.typ']?.title;

    await pass('First');
    await pass('Second');
    expect(await saved(), 'First');
    await worker.flushSearch();
    expect(await saved(), 'Second');
    await pass('Third');
    expect(await saved(), 'Second');
    await worker.dispose();
    expect(await saved(), 'Third');
  });

  test('a rebuild round-trips through the worker isolate', () async {
    final vault = await seed(4);
    final worker = await VaultWorkerClient.spawn(entry: vault.entry);
    addTearDown(worker.dispose);

    expect(
      await worker.search('unit'),
      isEmpty,
      reason: 'search is not ready before the first atomic swap',
    );

    final events = <VaultWorkerEvent>[];
    await for (final event in worker.run(
      const RebuildIndexCommand(force: true, stale: {}),
    )) {
      events.add(event);
    }

    final failures = events.whereType<WorkFailedEvent>();
    expect(failures, isEmpty, reason: '${failures.map((e) => e.message)}');
    expect(events.last, isA<WorkDoneEvent>());

    final built = events.whereType<IndexBuiltEvent>().single.index;
    expect(built.notesByPath, hasLength(4));
    expect(built.tasks, hasLength(4));
    // No native Typst on a CI box, so the scanner's source-parsing fallback is
    // what ran — and the worker must now say so rather than degrade in silence.
    expect(built.notesByPath['notes/Note0.typ']?.metadataSource, 'fallback');

    expect(events.whereType<SearchReadyEvent>(), isEmpty);
    expect(await worker.search('unit'), isNotEmpty);
    final report = events.whereType<PkmsBuiltEvent>().single.report;
    expect(
      report.problems.map((p) => p.code),
      contains('typst-engine-unavailable'),
      reason: 'a failed native init must be reported, not swallowed',
    );
    // A person reads these on Search › Problems: no names of our tools there.
    for (final problem in report.problems) {
      expect(
        '${problem.message} ${problem.fix}',
        isNot(
          matches(
            RegExp(
              'native|metadata|fallback|query|setup-',
              caseSensitive: false,
            ),
          ),
        ),
        reason: problem.code,
      );
    }
  });

  test(
    'cached index is published before scanning and search stays lazy',
    () async {
      final seeded = await seed(3);
      final vault = Vault(seeded.root);
      final cached = await vault.rebuildIndex();
      final search = await PkmsSearchIndex.buildStorage(vault.storage, cached);
      await search.saveStorage(vault.storage, Vault.searchIndexPath);
      await vault.saveNote('notes/New.typ', '= New after cache');
      final worker = await VaultWorkerClient.spawn(entry: seeded.entry);
      addTearDown(worker.dispose);

      final events = await worker
          .run(const RebuildIndexCommand(stale: {}))
          .toList();
      final first = events.first as IndexBuiltEvent;
      expect(first.fromCache, isTrue);
      expect(first.durationMs, 0);
      expect(first.parsedNotes, 0);
      expect(first.index.notesByPath, isNot(contains('notes/New.typ')));
      expect(events.whereType<SearchReadyEvent>(), isEmpty);
      final fresh = events.whereType<IndexBuiltEvent>().last;
      expect(fresh.fromCache, isFalse);
      expect(fresh.index.notesByPath, contains('notes/New.typ'));

      final again = await worker
          .run(const RebuildIndexCommand(stale: {}))
          .toList();
      expect(again.whereType<IndexBuiltEvent>().single.fromCache, isFalse);
    },
  );

  test(
    'a cold worker serves saved search before its rebuild finishes',
    () async {
      final seeded = await seed(400);
      final vault = Vault(seeded.root);
      final index = await vault.rebuildIndex();
      final search = await PkmsSearchIndex.buildStorage(vault.storage, index);
      await search.saveStorage(vault.storage, Vault.searchIndexPath);
      final worker = await VaultWorkerClient.spawn(entry: seeded.entry);
      addTearDown(worker.dispose);
      var scanFinished = false;
      await for (final event in worker.run(
        const RebuildIndexCommand(force: true, stale: {}),
      )) {
        if (event is IndexProgressEvent && event.complete < event.total) {
          worker.cancel();
        }
        if (event is WorkDoneEvent || event is WorkFailedEvent) {
          scanFinished = true;
        }
      }
      expect(scanFinished, isTrue);
      expect(await worker.search('unit'), isNotEmpty);
      expect(await worker.search('unit'), isNotEmpty);
    },
  );

  test('the worker answers a search without shipping the index', () async {
    final vault = await seed(4);
    final worker = await VaultWorkerClient.spawn(entry: vault.entry);
    addTearDown(worker.dispose);

    await worker
        .run(const RebuildIndexCommand(force: true, stale: {}))
        .toList();

    final hits = await worker.search('unit');
    expect(hits, isNotEmpty);
    expect(hits.map((r) => r.path), contains('notes/Note0.typ'));
    expect(await worker.search('nothingmatchesthisquery'), isEmpty);
  });

  test(
    'the worker derives communities from its resident index on request',
    () async {
      final vault = await seed(4);
      final worker = await VaultWorkerClient.spawn(entry: vault.entry);
      addTearDown(worker.dispose);
      final events = await worker
          .run(const RebuildIndexCommand(stale: {}))
          .toList();
      final index = events.whereType<IndexBuiltEvent>().last.index;

      final communities = await worker.communities();

      expect(communities?.tagToCluster, computeCommunities(index).tagToCluster);
      expect(
        communities?.noteToCluster,
        computeCommunities(index).noteToCluster,
      );
      expect(communities?.clusterOrder, computeCommunities(index).clusterOrder);
    },
  );

  test(
    'releases the search index after idle and reloads it on the next query',
    () async {
      final vault = await seed(4);
      final worker = await VaultWorkerClient.spawn(
        entry: vault.entry,
        searchIdleTimeout: const Duration(milliseconds: 20),
      );
      addTearDown(worker.dispose);
      await worker
          .run(const RebuildIndexCommand(force: true, stale: {}))
          .toList();

      final expected = [
        for (final hit in await worker.search('unit')) hit.path,
      ];
      expect(expected, isNotEmpty);
      await _searchReleased(worker);
      expect(await worker.searchResident, isFalse);
      expect([
        for (final hit in await worker.search('unit')) hit.path,
      ], expected);
    },
  );

  test('queries racing the idle release never get an empty index', () async {
    final vault = await seed(4);
    final worker = await VaultWorkerClient.spawn(
      entry: vault.entry,
      searchIdleTimeout: const Duration(milliseconds: 1),
    );
    addTearDown(worker.dispose);
    await worker
        .run(const RebuildIndexCommand(force: true, stale: {}))
        .toList();
    for (var i = 0; i < 30; i++) {
      expect(await worker.search('unit'), isNotEmpty, reason: 'query $i');
      await Future<void>.delayed(Duration(microseconds: 300 * (i % 7)));
    }
  });

  test(
    'a note edited after search release is found by the next query',
    () async {
      final seeded = await seed(2);
      final worker = await VaultWorkerClient.spawn(
        entry: seeded.entry,
        searchIdleTimeout: const Duration(milliseconds: 20),
      );
      addTearDown(worker.dispose);
      await worker
          .run(const RebuildIndexCommand(force: true, stale: {}))
          .toList();
      expect(await worker.search('unit'), isNotEmpty);
      await _searchReleased(worker);
      expect(await worker.searchResident, isFalse);

      await Vault(
        seeded.root,
      ).saveNote('notes/Edited.typ', '= Unique release search marker');
      await worker.run(const RebuildIndexCommand(stale: {})).toList();

      expect(
        (await worker.search('release search marker')).map((hit) => hit.path),
        contains('notes/Edited.typ'),
      );
    },
  );

  test(
    'first query persists the v3 search index for the next worker',
    () async {
      final seeded = await seed(4);
      final worker = await VaultWorkerClient.spawn(
        entry: seeded.entry,
        searchWriteDelay: const Duration(milliseconds: 400),
      );
      final events = await worker
          .run(const RebuildIndexCommand(stale: {}))
          .toList();
      expect(events.whereType<WorkFailedEvent>(), isEmpty);
      final searchFile = File('${seeded.root.path}/${Vault.searchIndexPath}');
      expect(await searchFile.exists(), isFalse);

      // The answer comes first; the file is written once the typing pauses.
      expect(await worker.search('unit'), isNotEmpty);
      expect(await worker.search('uni'), isNotEmpty);
      expect(await searchFile.exists(), isFalse);
      for (var i = 0; i < 100 && !await searchFile.exists(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(await searchFile.exists(), isTrue);
      final firstWrite = (await searchFile.stat()).modified;
      await worker.dispose();

      final relaunched = await VaultWorkerClient.spawn(entry: seeded.entry);
      addTearDown(relaunched.dispose);
      final relaunchEvents = await relaunched
          .run(const RebuildIndexCommand(stale: {}))
          .toList();
      expect(relaunchEvents.whereType<WorkFailedEvent>(), isEmpty);
      expect(await relaunched.search('unit'), isNotEmpty);
      expect((await searchFile.stat()).modified, firstWrite);
    },
  );

  test('searches Cyrillic ref-note labels in entity and daily notes', () async {
    final root = await Directory.systemTemp.createTemp(
      'anthorum_worker_cyrillic_',
    );
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    await vault.ensureCreated();
    await vault.saveNote(
      'notes/run.typ',
      '''#import "/_system/tylog.typ" as tylog
#show: tylog.note.with(id: "run", title: "Пробежка")
''',
    );
    await vault.saveNote(
      'daily/2023/04/2023-04-01.typ',
      '''#import "/_system/tylog.typ" as tylog
#show: tylog.note.with(id: "2023-04-01", title: "2023-04-01", kind: "daily")
- #tylog.ref-note("Пробежка")[Пробежка]
''',
    );
    final worker = await VaultWorkerClient.spawn(
      entry: VaultEntry(id: 'cyrillic', name: 'Cyrillic', path: root.path),
    );
    addTearDown(worker.dispose);

    await worker
        .run(const RebuildIndexCommand(force: true, stale: {}))
        .toList();

    expect((await worker.search('пробежка')).map((hit) => hit.path).toList(), [
      'notes/run.typ',
      'daily/2023/04/2023-04-01.typ',
    ]);
  });

  test(
    'post-sync rescan makes a new note searchable by title and body',
    () async {
      final seeded = await seed(2);
      final worker = await VaultWorkerClient.spawn(entry: seeded.entry);
      addTearDown(worker.dispose);
      final initial = await worker
          .run(const RebuildIndexCommand(stale: {}))
          .toList();
      expect(initial.whereType<SearchReadyEvent>(), isEmpty);

      // A sync download writes directly to storage, without saveNote/staleNotes.
      const path = 'notes/TyLog sync test.typ';
      await Vault(seeded.root).storage.writeText(
        path,
        '= TyLog sync test\n\nrevision check from mac 1356\n',
      );
      final events = await worker
          .run(const RebuildIndexCommand(stale: {}))
          .toList();
      expect(events.whereType<WorkFailedEvent>(), isEmpty);
      expect(
        events.whereType<IndexBuiltEvent>().single.index.notesByPath,
        contains(path),
      );
      expect(events.whereType<SearchReadyEvent>(), isEmpty);
      for (final query in ['sync test', 'revision check']) {
        expect(
          (await worker.search(query)).map((hit) => hit.path),
          contains(path),
        );
      }
    },
  );

  test('run is single-flight and says so instead of cross-talking', () async {
    final vault = await seed(4);
    final worker = await VaultWorkerClient.spawn(entry: vault.entry);
    addTearDown(worker.dispose);

    // Every run subscribes to the same relay, so two overlapping runs would each
    // receive the other's events. Throwing is the contract.
    final first = worker.run(const RebuildIndexCommand(stale: {}));
    expect(
      () => worker.run(const RebuildIndexCommand(stale: {})),
      throwsStateError,
    );
    await first.toList();

    // ...and the guard clears, so the next command still works.
    final again = await worker
        .run(const RebuildIndexCommand(stale: {}))
        .toList();
    expect(again.whereType<WorkFailedEvent>(), isEmpty);
  });

  test(
    'a cancelled rebuild publishes no index and leaves the worker usable',
    () async {
      final vault = await seed(400);
      final worker = await VaultWorkerClient.spawn(entry: vault.entry);
      addTearDown(worker.dispose);

      final collected = <VaultWorkerEvent>[];
      await for (final event in worker.run(
        const RebuildIndexCommand(force: true, stale: {}),
      )) {
        collected.add(event);
        if (event is IndexProgressEvent &&
            event.complete >= 100 &&
            event.complete < event.total) {
          worker.cancel();
        }
      }

      final failure = collected.whereType<WorkFailedEvent>().single;
      expect(failure.cancelled, isTrue);
      expect(collected.whereType<IndexBuiltEvent>(), isEmpty);
      expect(collected.whereType<SearchReadyEvent>(), isEmpty);

      final after = await worker
          .run(const RebuildIndexCommand(stale: {}))
          .toList();
      expect(after.whereType<WorkFailedEvent>(), isEmpty);
      expect(
        after.whereType<IndexBuiltEvent>().single.index.notesByPath,
        hasLength(400),
      );
    },
  );

  test('search results survive a query issued during a rebuild', () async {
    final vault = await seed(400);
    final worker = await VaultWorkerClient.spawn(entry: vault.entry);
    addTearDown(worker.dispose);

    await worker
        .run(const RebuildIndexCommand(force: true, stale: {}))
        .toList();

    List<PkmsSearchResult>? midScan;
    await for (final event in worker.run(
      const RebuildIndexCommand(force: true, stale: {}),
    )) {
      if (event is IndexProgressEvent &&
          event.complete >= 100 &&
          event.complete < event.total &&
          midScan == null) {
        midScan = await worker.search('unit');
      }
    }

    expect(midScan, isNotNull, reason: 'nothing was queried mid-scan');
    expect(midScan, isNotEmpty);
  });

  test('disposing an active worker settles its unread command once', () async {
    final vault = await seed(400);
    final worker = await VaultWorkerClient.spawn(entry: vault.entry);

    final stream = worker
        .run(const RebuildIndexCommand(stale: {}))
        .asBroadcastStream();
    final started = Completer<void>();
    final eventsFuture = stream.toList();
    stream.listen((event) {
      if (event is IndexProgressEvent && !started.isCompleted) {
        started.complete();
      }
    });
    await started.future.timeout(const Duration(seconds: 2));
    await worker.dispose();
    await worker.dispose();
    final events = await eventsFuture.timeout(const Duration(seconds: 1));
    final terminal = events
        .where((event) => event is WorkDoneEvent || event is WorkFailedEvent)
        .toList();
    expect(terminal, hasLength(1));
    expect(terminal.single, isA<WorkFailedEvent>());
    expect((terminal.single as WorkFailedEvent).cancelled, isTrue);
    expect(
      () => worker.run(const RebuildIndexCommand(stale: {})),
      throwsStateError,
    );
    expect(
      await worker.search('unit').timeout(const Duration(seconds: 1)),
      isEmpty,
    );
    // A fixed wait: nothing may arrive, so there is no state to wait for.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      events.whereType<WorkDoneEvent>(),
      isEmpty,
      reason: 'a disposed worker must not publish a late completion',
    );

    final replacement = await VaultWorkerClient.spawn(entry: vault.entry);
    addTearDown(replacement.dispose);
    final rebuilt = await replacement
        .run(const RebuildIndexCommand(stale: {}))
        .toList();
    expect(rebuilt.last, isA<WorkDoneEvent>());
  });
}
