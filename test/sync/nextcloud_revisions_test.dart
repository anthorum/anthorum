import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:anthorum/database/note_persistence.dart';
import 'package:anthorum/database/revision_publisher.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/vault.dart';
import '../support/temp_dir.dart';
import 'support/webdav_server.dart';

void main() {
  final defaultRetryDelays = NextcloudSync.connectionRetryDelays;
  final defaultBusyRetryDelays = NextcloudSync.busyRetryDelays;
  final defaultCheckpointInterval = NextcloudSync.checkpointInterval;
  // Zero-delay single retry keeps failure-path tests fast while still
  // exercising the transient-retry logic.
  setUp(() {
    NextcloudSync.connectionRetryDelays = const [Duration.zero];
    NextcloudSync.busyRetryDelays = const [Duration.zero];
    // Checkpointing is time-throttled in production, and these fixtures sync a
    // handful of files against a local server in well under one interval — so
    // without this no mid-loop checkpoint would ever fire and the resume tests
    // would be exercising only the error-path save.
    NextcloudSync.checkpointInterval = Duration.zero;
  });
  tearDown(() {
    NextcloudSync.connectionRetryDelays = defaultRetryDelays;
    NextcloudSync.busyRetryDelays = defaultBusyRetryDelays;
    NextcloudSync.checkpointInterval = defaultCheckpointInterval;
  });

  // Envelopes alone (no receipts) used to prove an earlier local revision too.
  // They sync in from every device, so they no longer do: that case is a
  // conflict the user reviews, never a silent upload.
  for (final legacy in [false, true]) {
    test(
      'A24 earlier local revision is local-newer after cursor advances (envelopes only: $legacy)',
      () async {
        const path = 'notes/history.typ';
        String source(String text) =>
            '#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(id: "history", title: "History")\n#tylog.task(id: "t", text: "$text")';
        final remote = <String, RemoteFile>{};
        final server = await webDavServer(remote);
        final root = await Directory.systemTemp.createTemp('a24-history-');
        addTearDown(() => server.close(force: true));
        addTearDown(() => deleteTempDir(root));
        final vault = Vault(root);
        await vault.ensureCreated();
        await vault.saveNote(path, source('z'));
        await NextcloudSync(nextcloudConfig(server)).sync(vault);
        final earlier = remote[path]!;
        await vault.saveNote(path, source('zz'));
        await NextcloudSync(nextcloudConfig(server)).sync(vault);
        await vault.saveNote(path, source('zzprobe'));
        if (legacy) {
          final db = AnthorumDatabase(NativeDatabase.memory());
          addTearDown(db.close);
          for (final (index, text) in ['z', 'zz', 'zzprobe'].indexed) {
            await persistNoteSource(
              database: db,
              path: path,
              source: source(text),
              updatedAtMs: 1 + index * 60000,
            );
          }
          await RevisionPublisher(
            db,
          ).materialize(write: vault.storage.writeBytes);
          await vault.storage.delete('.anthorum/local-history');
        }
        remote[path] = earlier;
        final result = await NextcloudSync(nextcloudConfig(server)).sync(Vault(root));
        expect(result.conflicts, legacy ? 1 : 0);
        expect(
          ((await traceEvents(vault)).last['decisions'] as List)
              .cast<Map>()
              .singleWhere((d) => d['path'] == path)['reason'],
          legacy ? 'both-changed' : 'local-newer',
        );
        expect(
          utf8.decode(remote[path]!.bytes),
          legacy ? isNot(contains('zzprobe')) : contains('zzprobe'),
        );
        expect(await vault.storage.readText(path), contains('zzprobe'));
      },
    );
  }

  test(
    'a peer revision that synced in does not make the peer\'s newer text ours',
    () async {
      // AU.1 (2026-12-10): revision envelopes arrive from every device, so
      // finding the server text among them proves nothing about this device.
      const path = 'notes/shared.typ';
      String source(String body) =>
          '#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(id: "shared", title: "Shared")\n$body';
      final peerText = source('- one\n- peer line\n- two');
      final remote = <String, RemoteFile>{};
      final server = await webDavServer(remote);
      final root = await Directory.systemTemp.createTemp('peer-revision-');
      addTearDown(() => server.close(force: true));
      addTearDown(() => deleteTempDir(root));
      final vault = Vault(root);
      await vault.ensureCreated();
      await vault.saveNote(path, source('- one\n- two'));
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      await NextcloudSync(nextcloudConfig(server)).sync(vault);

      final peer = AnthorumDatabase(NativeDatabase.memory());
      addTearDown(peer.close);
      for (final (index, text) in [source('- one\n- two'), peerText].indexed) {
        await persistNoteSource(
          database: peer,
          path: path,
          source: text,
          updatedAtMs: 1 + index * 60000,
        );
      }
      await RevisionPublisher(peer).materialize(
        write: (revisionPath, bytes) async {
          remote[revisionPath] = RemoteFile(
            bytes: bytes,
            etag: '"peer-${revisionPath.hashCode}"',
            modified: DateTime.now().toUtc(),
          );
        },
      );
      await NextcloudSync(nextcloudConfig(server)).sync(Vault(root));
      expect(
        (await vault.storage.list(
          path: '_system/revisions',
        )).where((e) => !e.isDirectory),
        isNotEmpty,
      );

      remote[path] = RemoteFile(
        bytes: utf8.encode(peerText),
        etag: '"peer-note"',
        modified: DateTime.now().toUtc(),
      );
      // This device still holds the old text and writes to it.
      await vault.saveNote(path, source('- one\n- two\n- local line'));
      final result = await NextcloudSync(nextcloudConfig(server)).sync(Vault(root));

      // Both sides only added a line, so the two are merged (keeping the
      // peer's line is the point of AU.1) rather than the peer's text being
      // overwritten as if it were ours.
      final merged = source('- one\n- peer line\n- two\n- local line');
      expect(utf8.decode(remote[path]!.bytes), merged);
      expect(await vault.storage.readText(path), merged);
      expect(result.conflicts, 0);
      expect(
        ((await traceEvents(vault)).last['decisions'] as List)
            .cast<Map>()
            .singleWhere((d) => d['path'] == path)['reason'],
        'auto-merged-lines',
      );
    },
  );

  test(
    '20 autosaves materialize one revision and upload once per push',
    () async {
      final database = AnthorumDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final remote = <String, RemoteFile>{};
      final uploads = <Map<String, Object?>>[];
      final server = await webDavServer(remote, uploads: uploads);
      addTearDown(() => server.close(force: true));
      final root = await Directory.systemTemp.createTemp(
        'tylog-revision-session-',
      );
      addTearDown(() => deleteTempDir(root));
      final vault = Vault(root);
      await vault.ensureCreated();
      final paths = <String>{};
      Future<void> push() async {
        final publisher = RevisionPublisher(database);
        final ids = await publisher.materialize(
          write: (path, bytes) async {
            paths.add(path);
            await vault.storage.writeBytes(path, bytes);
            vault.restoreWriteMarkers(path, stale: true, pendingSync: true);
          },
        );
        await NextcloudSync(nextcloudConfig(server)).sync(vault, pushOnly: true);
        await publisher.acknowledge(ids);
      }

      for (var save = 0; save < 20; save++) {
        await persistNoteSource(
          database: database,
          path: 'notes/a.typ',
          source: '#show: tylog.note.with(id: "a", title: "A")\n$save',
          updatedAtMs: save + 1,
        );
      }
      await push();
      expect(paths, hasLength(1));
      expect(
        uploads.where(
          (r) => (r['path'] as String).startsWith('_system/revisions/'),
        ),
        hasLength(1),
      );
      expect(await vault.storage.list(path: '_system/revisions'), hasLength(1));
      uploads.clear();
      await push();
      expect(uploads, isEmpty);
      await persistNoteSource(
        database: database,
        path: 'notes/a.typ',
        source: '#show: tylog.note.with(id: "a", title: "A")\nnext',
        updatedAtMs: 21,
      );
      await push();
      expect(paths, hasLength(1));
      expect(
        uploads.where(
          (r) => (r['path'] as String).startsWith('_system/revisions/'),
        ),
        hasLength(1),
      );
      expect(
        RevisionPublisher.decodeEnvelope(
          remote[paths.single]!.bytes,
        ).node!.content,
        endsWith('next'),
      );
    },
  );

  test('empty daily and matching revision IDs silently adopt remote', () async {
    const daily = 'daily/2026/10/2026-10-05.typ';
    final id = 'note-${List.filled(64, 'a').join()}';
    final revisionPath = '_system/revisions/$id.json';
    final remoteDaily = '#import "/_system/tylog.typ" as tylog\nUser text\n';
    final remoteRevision = jsonEncode({
      'revision': {'id': id, 'createdAtMs': 2},
    });
    for (final local in [emptyDailyTemplate(daily)!, '']) {
      final remote = <String, RemoteFile>{
        daily: RemoteFile(
          bytes: utf8.encode(remoteDaily),
          etag: '"daily"',
          modified: DateTime.now().toUtc(),
        ),
        revisionPath: RemoteFile(
          bytes: utf8.encode(remoteRevision),
          etag: '"revision"',
          modified: DateTime.now().toUtc(),
        ),
        'notes/.DS_Store': RemoteFile(
          bytes: [1],
          etag: '"junk"',
          modified: DateTime.now().toUtc(),
        ),
      };
      final server = await webDavServer(remote);
      final dir = await Directory.systemTemp.createTemp('anthorum_lazy_daily_');
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      await vault.storage.writeText(daily, local);
      await vault.storage.writeText(
        revisionPath,
        jsonEncode({
          'revision': {'id': id, 'createdAtMs': 1},
        }),
      );
      await vault.storage.writeText('notes/._junk', 'junk');
      final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(result.conflicts, 0);
      expect(await loadSyncConflicts(vault), isEmpty);
      expect(await vault.readText(daily), remoteDaily);
      expect(await vault.readText(revisionPath), remoteRevision);
      expect(await vault.storage.exists('notes/.DS_Store'), isFalse);
      expect(remote.containsKey('notes/._junk'), isFalse);
      await vault.storage.writeText(daily, local);
      await createSyncConflict(
        vault,
        daily,
        localBytes: utf8.encode(local),
        remoteBytes: utf8.encode(remoteDaily),
      );
      final repaired = await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(repaired.conflicts, 0);
      expect(await loadSyncConflicts(vault), isEmpty);
      expect(await vault.readText(daily), remoteDaily);
    }
    expect(
      fastForwardWinner(
        local: utf8.encode('${emptyDailyTemplate(daily)}User edit'),
        remote: utf8.encode(remoteDaily),
        path: daily,
      ),
      isNull,
    );
  });

  group('revision envelope ancestry', () {
    List<int> envelope(
      String id, {
      String? parent,
      List<String> history = const [],
    }) => utf8.encode(
      jsonEncode({
        'revision': {'id': id, 'parentRevisionId': parent},
        'history': [
          for (final id in history) {'id': id},
        ],
      }),
    );

    test('same revision ignores envelope metadata and filename', () {
      expect(
        revisionEnvelopeWinner(
          local: envelope('R2', parent: 'R1'),
          remote: envelope('R2'),
        ),
        SyncConflictResolution.keepRemote,
      );
    });
    test('local descendant via parent or history keeps local', () {
      for (final local in [
        envelope('R2', parent: 'R1'),
        envelope('R3', history: ['R1']),
      ]) {
        expect(
          revisionEnvelopeWinner(local: local, remote: envelope('R1')),
          SyncConflictResolution.keepLocal,
        );
      }
    });
    test('remote descendant via parent or history keeps remote', () {
      for (final remote in [
        envelope('R2', parent: 'R1'),
        envelope('R3', history: ['R1']),
      ]) {
        expect(
          revisionEnvelopeWinner(local: envelope('R1'), remote: remote),
          SyncConflictResolution.keepRemote,
        );
      }
    });
    test('diverged, invalid and cyclic ancestry requires review', () {
      for (final remote in [
        envelope('R4', parent: 'R0'),
        utf8.encode('invalid'),
        utf8.encode('{"revision":{}}'),
        envelope('R3', parent: 'R2'),
      ]) {
        expect(
          revisionEnvelopeWinner(
            local: envelope('R2', parent: 'R3'),
            remote: remote,
          ),
          isNull,
        );
      }
    });
  });

  // The real server compresses GETs and answers ETag "…-gzip"; sent back
  // verbatim as If-Match it 412'd this upload on every run on a phone.
  for (final gzipGets in [false, true]) {
    test(
      'pending coalesced revision uploads live descendant and restores cheap poll'
      '${gzipGets ? ' (gzip ETag)' : ''}',
      () async {
        final root = await Directory.systemTemp.createTemp(
          'revision_ancestry_',
        );
        final path = '_system/revisions/note-${'a' * 64}.json';
        final r1 = jsonEncode({
          'revision': {'id': 'R1', 'parentRevisionId': null},
        });
        final r2 = jsonEncode({
          'revision': {'id': 'R2', 'parentRevisionId': 'R1'},
          'history': [
            {'id': 'R1'},
          ],
          'node': {'content': 'later edit'},
        });
        final remote = {path: remoteText(r1)};
        final uploads = <Map<String, Object?>>[];
        final metrics = WebDavMetrics();
        final server = await webDavServer(
          remote,
          uploads: uploads,
          metrics: metrics,
          gzipGets: gzipGets,
        );
        addTearDown(() async {
          await server.close(force: true);
          await root.delete(recursive: true);
        });
        final vault = Vault(root);
        await vault.ensureCreated();
        await vault.storage.writeText(path, r1);
        await NextcloudSync(nextcloudConfig(server)).sync(vault);
        await createSyncConflict(
          vault,
          path,
          localBytes: utf8.encode(r1),
          remoteBytes: utf8.encode(r1),
        );
        await vault.storage.writeText(path, r2);
        final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);
        expect(result.uploaded, greaterThan(0));
        expect(utf8.decode(remote[path]!.bytes), r2);
        expect(await vault.readText(path), r2);
        expect(await loadSyncConflicts(vault), isEmpty);
        expect(await vault.storage.list(path: '.anthorum/conflicts'), isEmpty);
        expect(
          ((await traceEvents(vault)).last['decisions'] as List)
              .cast<Map>()
              .singleWhere((d) => d['path'] == path)['action'],
          'upload',
        );
        expect(uploads.last['ifMatch'], isNotNull);
        final stages = <String>[];
        metrics.individualGets = 0;
        metrics.depthZeroPropfinds = 0;
        final poll = await NextcloudSync(
          nextcloudConfig(server),
          onProgress: (stage, _) => stages.add(stage),
        ).sync(vault, trigger: 'poll');
        expect(stages, contains('probe-root'));
        expect(stages, contains('scan-local-shortcut'));
        expect(stages, isNot(contains('list-remote')));
        expect(metrics.depthZeroPropfinds, 1);
        expect(metrics.individualGets, 0);
        expect(poll.uploaded, 0);
      },
    );
  }

  test(
    'revision rewrite between hash and comparison does not record identical snapshots',
    () async {
      final root = await Directory.systemTemp.createTemp('revision_hash_race_');
      final path = '_system/revisions/note-${'d' * 64}.json';
      final content = jsonEncode({
        'revision': {'id': 'R2', 'parentRevisionId': 'R1'},
        'history': [
          {'id': 'R1'},
        ],
      });
      final remote = {path: remoteText(content)};
      final server = await webDavServer(remote);
      addTearDown(() async {
        await server.close(force: true);
        await root.delete(recursive: true);
      });
      final storage = MidSyncWriteStorage(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      await storage.writeText(
        path,
        jsonEncode({
          'revision': {'id': 'R1'},
        }),
      );
      storage.armPath = path;
      storage.armContent = content;
      final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(result.conflicts, 0);
      expect(await loadSyncConflicts(vault), isEmpty);
      expect(
        ((await traceEvents(vault)).last['decisions'] as List)
            .cast<Map>()
            .singleWhere((d) => d['path'] == path)['reason'],
        'same-content',
      );
    },
  );

  test(
    'revision creation race with identical bytes does not record a conflict',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'revision_create_race_',
      );
      final id = 'note-${'f' * 64}';
      final path = '_system/revisions/$id.json';
      final content = jsonEncode({
        'revision': {'id': id},
      });
      final remote = <String, RemoteFile>{};
      final server = await webDavServer(
        remote,
        onBeforePut: (putPath) {
          if (putPath == path) remote[path] = remoteText(content);
        },
      );
      addTearDown(() async {
        await server.close(force: true);
        await root.delete(recursive: true);
      });
      final vault = Vault(root);
      await vault.ensureCreated();
      await vault.storage.writeText(path, content);
      final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(result.conflicts, 0);
      expect(await loadSyncConflicts(vault), isEmpty);
      expect(await vault.readText(path), content);
      expect(utf8.decode(remote[path]!.bytes), content);
    },
  );

  for (final scenario in [
    'same-id',
    'remote-descendant',
    'diverged',
    'invalid',
    'etag-race',
  ]) {
    test('pending revision conflict safely handles $scenario', () async {
      String envelope(String id, {String? parent, int metadata = 0}) =>
          jsonEncode({
            'revision': {'id': id, 'parentRevisionId': parent},
            'metadata': metadata,
          });
      final root = await Directory.systemTemp.createTemp('revision_guard_');
      final path = '_system/revisions/note-${'e' * 64}.json';
      final local = envelope('R2', parent: 'R1');
      final remoteContent = switch (scenario) {
        'same-id' => envelope('R2', metadata: 1),
        'remote-descendant' => envelope('R3', parent: 'R2'),
        'diverged' => envelope('R3', parent: 'R1'),
        'invalid' => 'invalid envelope',
        _ => envelope('R1'),
      };
      final remote = {path: remoteText(remoteContent)};
      final server = await webDavServer(
        remote,
        onBeforePut: (putPath) {
          if (scenario == 'etag-race' && putPath == path) {
            remote[path] = RemoteFile(
              bytes: utf8.encode(envelope('R4', parent: 'R1')),
              etag: '"peer"',
              modified: DateTime.now().toUtc(),
            );
          }
        },
      );
      addTearDown(() async {
        await server.close(force: true);
        await root.delete(recursive: true);
      });
      final vault = Vault(root);
      await vault.ensureCreated();
      await vault.storage.writeText(path, local);
      await createSyncConflict(
        vault,
        path,
        localBytes: utf8.encode('frozen local'),
        remoteBytes: utf8.encode('frozen remote'),
      );
      final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);
      final resolves = scenario == 'same-id' || scenario == 'remote-descendant';
      expect(await vault.readText(path), resolves ? remoteContent : local);
      expect(await loadSyncConflicts(vault), resolves ? isEmpty : hasLength(1));
      expect(result.downloaded, resolves ? 1 : 0);
      final decision = ((await traceEvents(vault)).last['decisions'] as List)
          .cast<Map>()
          .singleWhere((d) => d['path'] == path);
      expect(decision['action'], resolves ? 'download' : 'skip');
      expect(
        utf8.decode(remote[path]!.bytes),
        scenario == 'etag-race' ? envelope('R4', parent: 'R1') : remoteContent,
      );
    });
  }

  test(
    'offline revision conflicts retain envelopes until a successful download',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'anthorum_revision_evidence_',
      );
      addTearDown(() => deleteTempDir(root));
      final vault = Vault(root);
      final path = '_system/revisions/note-${'b' * 64}.json';
      await createSyncConflict(
        vault,
        path,
        localBytes: utf8.encode('retained local envelope'),
        remoteBytes: utf8.encode('retained remote envelope'),
      );
      final records = await vault.storage.list(path: '.anthorum/conflicts');
      final before = {
        for (final entry in records)
          entry.path: await vault.storage.readText(entry.path),
      };
      expect(await loadSyncConflicts(vault), hasLength(1));
      for (final entry in before.entries) {
        expect(await vault.storage.readText(entry.key), entry.value);
      }
      final remote = {path: remoteText('retained remote envelope')};
      var server = await webDavServer(remote);
      final offlineConfig = nextcloudConfig(server);
      await server.close(force: true);
      await expectLater(
        NextcloudSync(offlineConfig).sync(vault),
        throwsA(anything),
      );
      expect(await loadSyncConflicts(vault), hasLength(1));
      server = await webDavServer(remote);
      addTearDown(() => server.close(force: true));
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(await vault.readText(path), 'retained remote envelope');
      expect(await loadSyncConflicts(vault), isEmpty);
    },
  );

  test(
    'verified identical revision clears its conflict without downloading',
    () async {
      final root = await Directory.systemTemp.createTemp('revision_equal_');
      final path = '_system/revisions/note-${'c' * 64}.json';
      const content = 'identical envelope';
      final server = await webDavServer({path: remoteText(content)});
      addTearDown(() async {
        await server.close(force: true);
        await root.delete(recursive: true);
      });
      final vault = Vault(root);
      await vault.ensureCreated();
      await vault.storage.writeText(path, content);
      await createSyncConflict(
        vault,
        path,
        localBytes: utf8.encode('old local'),
        remoteBytes: utf8.encode('old remote'),
      );
      expect(await loadSyncConflicts(vault), hasLength(1));
      final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(result.downloaded, 0);
      expect(await loadSyncConflicts(vault), isEmpty);
    },
  );
}
