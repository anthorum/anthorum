import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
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

  test('confirmed upload remains safe after 32 newer local hashes', () async {
    const path = 'notes/receipt.typ';
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote);
    final root = await Directory.systemTemp.createTemp('tylog-receipt-upload-');
    addTearDown(() => server.close(force: true));
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    await vault.ensureCreated();
    await vault.saveNote(path, 'uploaded text');
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    final uploaded = remote[path]!;
    final state =
        jsonDecode(await vault.storage.readText('.anthorum/sync_state.json'))
            as Map;
    (state['cursors'][path] as Map).remove('uploadedSha256');
    await vault.storage.writeText(
      '.anthorum/sync_state.json',
      jsonEncode(state),
    );
    for (var i = 0; i < 34; i++) {
      await vault.saveNote(path, 'local version $i');
    }
    remote[path] = RemoteFile(
      bytes: uploaded.bytes,
      etag: 'new-etag',
      modified: DateTime.now().toUtc().add(const Duration(days: 1)),
    );
    final result = await NextcloudSync(
      nextcloudConfig(server),
    ).sync(Vault(root));
    expect(result.conflicts, 0);
    expect(utf8.decode(remote[path]!.bytes), contains('local version 33'));
  });

  for (final interrupted in [false, true]) {
    test(
      '25 MB chunk upload resumes=$interrupted, streams, and normalizes etag',
      () async {
        final remote = <String, RemoteFile>{};
        final chunks = <Map<String, Object?>>[];
        final metrics = WebDavMetrics();
        final server = await webDavServer(
          remote,
          chunkRequests: chunks,
          interruptChunk3Once: interrupted,
          unquotedPutEtag: true,
          metrics: metrics,
        );
        final root = await Directory.systemTemp.createTemp('tylog-chunks-');
        addTearDown(() async {
          await server.close(force: true);
          await root.delete(recursive: true);
        });
        final storage = _StreamingUploadStorage(root);
        final vault = Vault.withStorage(storage);
        await vault.ensureCreated();
        const path = 'assets/large.bin';
        final payload = Uint8List(25 * 1024 * 1024)
          ..fillRange(0, 25 * 1024 * 1024, 42);
        await storage.writeBytes(path, payload);
        await NextcloudSync(nextcloudConfig(server)).sync(vault);
        expect(remote[path]!.bytes, orderedEquals(payload));
        final puts = chunks
            .where((r) => r['method'] == 'PUT')
            .map((r) => r['name'])
            .toList();
        expect(
          puts,
          interrupted
              ? ['00001', '00002', '00003', '00003', '00004', '00005']
              : ['00001', '00002', '00003', '00004', '00005'],
        );
        expect(chunks.map((r) => r['id']).toSet(), {
          sha256
              .convert(utf8.encode(path + sha256.convert(payload).toString()))
              .toString(),
        });
        expect(chunks.last['ifNoneMatch'], '*');
        final state =
            jsonDecode(await storage.readText('.anthorum/sync_state.json'))
                as Map;
        expect(
          state['cursors'][path]['remoteEtag'],
          remote[path]!.etag.replaceAll('"', ''),
        );
        chunks.clear();
        final putsBefore = metrics.puts;
        final unchanged = await NextcloudSync(
          nextcloudConfig(server),
        ).sync(vault);
        expect(unchanged.uploaded, 0);
        expect(unchanged.downloaded, 0);
        expect(chunks, isEmpty);
        expect(metrics.puts, putsBefore);
        // Editing the attachment exercises If-Match on MOVE.
        payload[0] = 43;
        await storage.writeBytes(path, payload);
        vault.restoreWriteMarkers(path, stale: true, pendingSync: true);
        final oldEtag = remote[path]!.etag;
        await NextcloudSync(
          nextcloudConfig(server),
        ).sync(vault, pushOnly: true);
        expect(chunks.last['ifMatch'], oldEtag);
        expect(remote[path]!.bytes, orderedEquals(payload));
      },
    );
  }

  test('small files still use one PUT', () async {
    final remote = <String, RemoteFile>{};
    final chunks = <Map<String, Object?>>[];
    final requests = <Map<String, Object?>>[];
    final server = await webDavServer(
      remote,
      chunkRequests: chunks,
      uploads: requests,
    );
    final root = await Directory.systemTemp.createTemp('tylog-small-');
    addTearDown(() async {
      await server.close(force: true);
      await root.delete(recursive: true);
    });
    final vault = Vault(root);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/small.typ', 'small');
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(requests.where((r) => r['path'] == 'notes/small.typ'), hasLength(1));
    expect(chunks, isEmpty);
  });

  test(
    'startup with an unchanged remote defers the local walk to the next poll',
    () async {
      final root = await Directory.systemTemp.createTemp('startup_defer_');
      final remote = <String, RemoteFile>{};
      final uploads = <Map<String, Object?>>[];
      final server = await webDavServer(remote, uploads: uploads);
      addTearDown(() async {
        await server.close(force: true);
        await root.delete(recursive: true);
      });
      final vault = Vault(root);
      await vault.ensureCreated();
      await vault.storage.writeText('notes/a.typ', '= A\n');
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      await NextcloudSync(nextcloudConfig(server)).sync(vault, trigger: 'poll');
      // An edit the last session never uploaded, seen by a fresh process.
      await File('${root.path}/notes/a.typ').writeAsString('= A edited\n');
      final restarted = Vault(root);
      final stages = <String>[];
      final startup = await NextcloudSync(
        nextcloudConfig(server),
        onProgress: (stage, _) => stages.add(stage),
      ).sync(restarted, trigger: 'startup');
      expect(stages, contains('probe-root'));
      expect(startup.uploaded, 0);
      final poll = await NextcloudSync(
        nextcloudConfig(server),
      ).sync(restarted, trigger: 'poll');
      expect(poll.uploaded, 1);
      expect(utf8.decode(remote['notes/a.typ']!.bytes), '= A edited\n');
    },
  );

  for (final failure in [
    'all 530',
    'all timeout',
    'PUT timeout',
    'GET timeout',
    'PROPFIND 530 HTML',
    'PUT 530 HTML',
    'GET 530 HTML',
    'PROPFIND timeout',
    'mid-run 530',
    'truncated PROPFIND',
    'truncated entries with closing multistatus',
    'well-formed partial PROPFIND',
    'empty PROPFIND',
    'rollback after PUT',
    'rollback then 530',
    'PUT stored then timeout',
  ]) {
    test('outage preserves new daily and offline edit: $failure', () async {
      const daily = 'daily/2026/10/2026-10-07.typ';
      const existing = 'notes/existing.typ';
      const article = 'articles/link.typ';
      final revision = '_system/revisions/note-${'a' * 64}.json';
      final remote = <String, RemoteFile>{};
      var outage = false;
      var puts = 0;
      late RemoteFile originalExisting;
      var intercepted = 0;
      final originalTimeout = NextcloudSync.propfindBodyTimeout;
      NextcloudSync.propfindBodyTimeout = const Duration(milliseconds: 100);
      addTearDown(() => NextcloudSync.propfindBodyTimeout = originalTimeout);
      final server = await webDavServer(
        remote,
        onAfterPut: (path) async {
          if (!outage) return;
          puts++;
          if (failure.startsWith('rollback')) {
            if (path == daily || path == revision) remote.remove(path);
            if (path == existing) remote[existing] = originalExisting;
          }
          if (failure == 'PUT stored then timeout') {
            intercepted++;
            await Future<void>.delayed(const Duration(milliseconds: 300));
          }
        },
        intercept: (request, path) async {
          if (!outage) return false;
          final method = request.method;
          final listing = method == 'PROPFIND';
          if (failure == 'rollback after PUT') return false;
          if (failure == 'truncated PROPFIND' ||
              failure == 'truncated entries with closing multistatus' ||
              failure == 'well-formed partial PROPFIND' ||
              failure == 'empty PROPFIND') {
            if (!listing) return false;
            await request.drain<void>();
            intercepted++;
            request.response.statusCode = 207;
            request.response.write('<d:multistatus xmlns:d="DAV:">');
            if (failure != 'empty PROPFIND') {
              // Enough genuine entries to pass the mass-wipe guard, but the
              // newly uploaded daily is beyond the truncated end of the body.
              request.response.write(
                '<d:response><d:href>/remote.php/dav/files/alice/TyLogVault/</d:href>'
                '<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype>'
                '<d:getetag>"partial"</d:getetag></d:prop></d:propstat></d:response>',
              );
              for (final entry in remote.entries) {
                if (entry.key == daily || entry.key == revision) continue;
                request.response.write(
                  '<d:response><d:href>/remote.php/dav/files/alice/TyLogVault/${entry.key}</d:href>'
                  '<d:propstat><d:prop><d:getlastmodified>${HttpDate.format(entry.value.modified)}</d:getlastmodified>'
                  '<d:getetag>${entry.value.etag}</d:getetag></d:prop></d:propstat></d:response>',
                );
              }
              if (failure != 'well-formed partial PROPFIND') {
                request.response.write('<d:response>');
              }
              if (failure != 'truncated PROPFIND') {
                request.response.write('</d:multistatus>');
              }
            } else {
              request.response.write('</d:multistatus>');
            }
            await request.response.close();
            return true;
          }
          final fail =
              failure == 'all timeout' ||
              failure == 'PUT timeout' && method == 'PUT' ||
              failure == 'GET timeout' && method == 'GET' ||
              failure == 'all 530' ||
              failure == 'PROPFIND 530 HTML' && listing ||
              failure == 'PUT 530 HTML' && method == 'PUT' ||
              failure == 'GET 530 HTML' && method == 'GET' ||
              failure == 'PROPFIND timeout' && listing ||
              (failure == 'mid-run 530' || failure == 'rollback then 530') &&
                  puts > 0;
          if (!fail) return false;
          intercepted++;
          await request.drain<void>();
          if (failure.endsWith('timeout') && failure != 'PROPFIND timeout') {
            await Future<void>.delayed(const Duration(milliseconds: 300));
            request.response.statusCode = 530;
          } else if (failure == 'PROPFIND timeout') {
            request.response.statusCode = 207;
            request.response.write('<d:multistatus xmlns:d="DAV:">');
            await request.response.flush();
            await Future<void>.delayed(const Duration(milliseconds: 300));
          } else {
            request.response.statusCode = 530;
            request.response.headers.contentType = ContentType.html;
            request.response.write(
              '<html>Cloudflare origin unreachable</html>',
            );
          }
          await request.response.close();
          return true;
        },
      );
      addTearDown(() => server.close(force: true));
      final root = await Directory.systemTemp.createTemp('tylog-outage-');
      addTearDown(() => deleteTempDir(root));
      final vault = Vault(root);
      await vault.ensureCreated();
      await vault.saveNote(existing, 'original remote text');
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      originalExisting = remote[existing]!;
      final expected = {
        revision: jsonEncode({
          'revision': {
            'id': 'first-offline-revision',
            'parentRevisionId': null,
          },
          'history': [],
        }),
        daily:
            '#show: tylog.note.with(id: "daily", title: "Today")\nmy entry\n',
        existing: 'original remote text\noffline edit\n',
        article:
            '#show: tylog.note.with(id: "article", title: "Link")\nhttps://example.org/article\n',
      };
      for (final entry in expected.entries) {
        await vault.saveNote(entry.key, entry.value);
      }
      final bytes = {
        for (final path in expected.keys)
          path: await vault.storage.readBytes(path),
      };
      // Force a GET after the local pushes, even while the origin is failing.
      remote['notes/from-peer.typ'] = RemoteFile(
        bytes: utf8.encode('peer text'),
        etag: '"peer"',
        modified: DateTime.now().toUtc(),
      );
      outage = true;
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          await runZoned(
            () => NextcloudSync(
              nextcloudConfig(server),
            ).sync(vault, trigger: 'poll'),
            zoneSpecification: ZoneSpecification(
              createTimer: (self, parent, zone, duration, callback) =>
                  parent.createTimer(
                    zone,
                    duration >= const Duration(seconds: 20)
                        ? const Duration(milliseconds: 100)
                        : duration,
                    callback,
                  ),
            ),
          );
        } on IOException {
          // The failed pass must not destroy any of the local versions.
        } on TimeoutException {
          // Exercise the actual response-body timeout, with a short deadline.
        }
        for (final entry in bytes.entries) {
          expect(
            await vault.storage.exists(entry.key),
            isTrue,
            reason: failure,
          );
          expect(
            await vault.storage.readBytes(entry.key),
            entry.value,
            reason: failure,
          );
        }
        if (attempt == 0) {
          for (final path in [daily, existing, article]) {
            await vault.saveNote(
              path,
              '${await vault.readText(path)}\nmore text during the outage\n',
            );
            bytes[path] = await vault.storage.readBytes(path);
          }
        }
      }
      if (failure != 'rollback after PUT') expect(intercepted, greaterThan(0));
      outage = false;
      await NextcloudSync(
        nextcloudConfig(server),
      ).sync(vault, trigger: 'resume');
      for (final entry in bytes.entries) {
        expect(await vault.storage.readBytes(entry.key), entry.value);
        expect(remote[entry.key]?.bytes, entry.value);
      }
    });
  }

  test(
    'text saved during a download stays; what is replaced is copied first',
    () async {
      const path = 'notes/existing.typ';
      final remote = <String, RemoteFile>{};
      late Vault vault;
      var editDuringGet = false;
      final unsynced = utf8.encode('user text saved during the GET');
      final server = await webDavServer(
        remote,
        intercept: (request, requestedPath) async {
          if (editDuringGet &&
              request.method == 'GET' &&
              requestedPath == path) {
            editDuringGet = false;
            await vault.storage.writeBytes(path, unsynced);
          }
          return false;
        },
      );
      addTearDown(() => server.close(force: true));
      final root = await Directory.systemTemp.createTemp('tylog-sync-undo-');
      addTearDown(() => deleteTempDir(root));
      vault = Vault(root);
      await vault.ensureCreated();
      await vault.saveNote(path, 'baseline');
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      final other = utf8.encode('peer change');
      remote[path] = RemoteFile(
        bytes: other,
        etag: '"peer"',
        modified: DateTime.now().toUtc(),
      );
      editDuringGet = true;
      await expectLater(
        NextcloudSync(nextcloudConfig(server)).sync(vault),
        throwsA(isA<SyncDeferred>()),
      );
      expect(editDuringGet, isFalse);
      expect(await vault.storage.readBytes(path), unsynced);
      // The next pass sees two changed texts and asks.
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      await NextcloudSync(nextcloudConfig(server)).resolveConflict(
        vault,
        (await loadSyncConflicts(vault)).single,
        SyncConflictResolution.keepRemote,
      );
      expect(await vault.storage.readBytes(path), other);
      remote.remove(path);
      await expectLater(
        NextcloudSync(
          nextcloudConfig(server),
          canReplaceLocal: (_) => false,
        ).sync(vault),
        throwsA(isA<SyncDeferred>()),
      );
      expect(await vault.storage.readBytes(path), other);
      final deleted = await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(deleted.deletedLocal, 1);
      final snapshots = [
        for (final entry in await vault.storage.list(
          path: '.anthorum/undo',
          recursive: true,
        ))
          if (!entry.isDirectory && entry.path.endsWith('/$path'))
            await vault.storage.readBytes(entry.path),
      ];
      expect(snapshots, contains(orderedEquals(unsynced)));
      // The delete keeps a copy too, for Kept copies, and only one: the
      // deferred run above took none.
      expect(snapshots.where((b) => listEquals(b, other)), hasLength(1));
    },
  );

  test('sync prunes only old sync undo directories', () async {
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote);
    addTearDown(() => server.close(force: true));
    final root = await Directory.systemTemp.createTemp('tylog-sync-prune-');
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    await vault.ensureCreated();
    final now = DateTime.now();
    final old =
        'sync-${now.subtract(const Duration(days: 31)).microsecondsSinceEpoch}';
    final recent = 'sync-${now.microsecondsSinceEpoch}';
    for (final name in [old, recent, 'manual', 'sync-invalid']) {
      await vault.storage.writeText(
        '.anthorum/undo/$name/notes/a.typ',
        'backup',
      );
    }
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(await vault.storage.exists('.anthorum/undo/$old'), isFalse);
    for (final name in [recent, 'manual', 'sync-invalid']) {
      expect(
        await vault.storage.exists('.anthorum/undo/$name/notes/a.typ'),
        isTrue,
      );
    }
    expect(isSyncableVaultPath('.anthorum/undo/$recent/notes/a.typ'), isFalse);
    expect(
      remote.keys.any((path) => path.startsWith('.anthorum/undo/')),
      isFalse,
    );
  });

  test(
    'generic WebDAV sends a large file with one PUT (no chunking endpoint)',
    () async {
      final remote = <String, RemoteFile>{};
      var largePuts = 0;
      final server = await webDavServer(
        remote,
        root: '/dav/vault/',
        intercept: (request, path) {
          if (request.method == 'PUT' && path == 'assets/large.bin') {
            largePuts++;
          }
          return false;
        },
      );
      final dir = await Directory.systemTemp.createTemp('webdav-large-');
      addTearDown(() => server.close(force: true));
      addTearDown(() => deleteTempDir(dir));
      final vault = Vault(dir);
      await vault.ensureCreated();
      await vault.storage.writeBytes(
        'assets/large.bin',
        List.filled(20 * 1024 * 1024, 7),
      );

      await NextcloudSync(webdavConfig(server)).sync(vault);

      expect(largePuts, 1);
    },
  );

  test(
    'a download never overwrites a local file changed outside the app',
    () async {
      final remote = <String, RemoteFile>{'notes/a.typ': remoteText('note a')};
      final metrics = WebDavMetrics();
      final server = await webDavServer(remote, metrics: metrics);
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_outside_write_',
      );
      final vault = Vault(dir);
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      await vault.ensureCreated();
      await NextcloudSync(nextcloudConfig(server)).sync(vault);

      // A peer wrote the file directly (e.g. another app), keeping the file's
      // size and last-modified time so a cached local scan sees it unchanged.
      final file = File('${dir.path}/notes/a.typ');
      final stamp = await file.lastModified();
      await file.writeAsString('note b');
      await file.setLastModified(stamp);

      // The remote now also changed to a third version.
      remote['notes/a.typ'] = remoteText('note c');
      metrics
        ..depthZeroPropfinds = 0
        ..depthInfinityPropfinds = 0;

      final result = await NextcloudSync(
        nextcloudConfig(server),
      ).sync(vault, trigger: 'poll');

      expect(result.conflicts, 1);
      expect(result.downloaded, 0);
      expect(await vault.storage.readText('notes/a.typ'), 'note b');
    },
  );

  test(
    'a gzip-encoded download is not mistaken for a truncated body',
    () async {
      final body = List.filled(40, '{"note": "reading position"} ').join();
      final remote = <String, RemoteFile>{
        '_system/tylog.typ': remoteText('helper'),
        'notes/cloud.typ': remoteText('cloud note'),
        '_system/reading/a7b7c8e38457f660.json': remoteText(body),
      };
      final server = await webDavServer(remote, gzipGets: true);
      final dir = await Directory.systemTemp.createTemp('anthorum_gzip_');
      final vault = Vault(dir);
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      await vault.ensureCreated();

      final result = await NextcloudSync(
        nextcloudConfig(server),
      ).sync(vault, initialMode: InitialSyncMode.downloadRemote);

      expect(result.downloaded, remote.length);
      expect(
        await vault.storage.readText('_system/reading/a7b7c8e38457f660.json'),
        body,
      );
      // Force full passes: a root shortcut would conceal the cursor mismatch.
      for (var i = 0; i < 2; i++) {
        final state =
            jsonDecode(
                  await vault.storage.readText('.anthorum/sync_state.json'),
                )
                as Map;
        state.remove('rootEtag');
        if (i == 1) {
          // Upgrade a cursor saved by 0.8.5 on the P30.
          final cursor =
              (state['cursors'] as Map)['_system/reading/a7b7c8e38457f660.json']
                  as Map;
          cursor['remoteEtag'] = '${cursor['remoteEtag']}-gzip';
        }
        await vault.storage.writeText(
          '.anthorum/sync_state.json',
          jsonEncode(state),
        );
        final next = await NextcloudSync(nextcloudConfig(server)).sync(vault);
        expect(next.downloaded, 0);
        expect(next.conflicts, 0);
      }
    },
  );

  test('a 423 Locked download is retried, not failed', () async {
    NextcloudSync.busyRetryDelays = const [Duration.zero];
    addTearDown(
      () => NextcloudSync.busyRetryDelays = const [
        Duration(seconds: 2),
        Duration(seconds: 8),
        Duration(seconds: 15),
        Duration(seconds: 25),
      ],
    );
    final remote = <String, RemoteFile>{
      '_system/tylog.typ': remoteText('helper'),
      'notes/locked.typ': remoteText('locked note'),
    };
    final server = await webDavServer(remote, lockGetOnce: 'notes/locked.typ');
    final dir = await Directory.systemTemp.createTemp('anthorum_locked_');
    final vault = Vault(dir);
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    await vault.ensureCreated();

    final result = await NextcloudSync(
      nextcloudConfig(server),
    ).sync(vault, initialMode: InitialSyncMode.downloadRemote);

    expect(result.downloaded, remote.length);
    expect(await vault.storage.readText('notes/locked.typ'), 'locked note');
  });

  test('a 502 download fails the run and succeeds on the next run', () async {
    NextcloudSync.busyRetryDelays = const [Duration.zero];
    addTearDown(
      () => NextcloudSync.busyRetryDelays = const [
        Duration(seconds: 2),
        Duration(seconds: 8),
        Duration(seconds: 15),
        Duration(seconds: 25),
      ],
    );
    final remote = <String, RemoteFile>{
      '_system/tylog.typ': remoteText('helper'),
      'notes/locked.typ': remoteText('locked note'),
    };
    final server = await webDavServer(
      remote,
      lockGetOnce: 'notes/locked.typ',
      lockStatus: 502,
    );
    final dir = await Directory.systemTemp.createTemp('anthorum_locked_');
    final vault = Vault(dir);
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    await vault.ensureCreated();

    await expectLater(
      NextcloudSync(
        nextcloudConfig(server),
      ).sync(vault, initialMode: InitialSyncMode.downloadRemote),
      throwsA(
        isA<WebDavStatusException>().having((e) => e.statusCode, 'status', 502),
      ),
    );
    expect(await vault.storage.exists('notes/locked.typ'), isFalse);

    final result = await NextcloudSync(
      nextcloudConfig(server),
    ).sync(vault, initialMode: InitialSyncMode.downloadRemote);

    expect(result.downloaded, remote.length);
    expect(await vault.storage.readText('notes/locked.typ'), 'locked note');
  });

  test('a transient abort during folder preparation is retried', () async {
    final remote = <String, RemoteFile>{
      '_system/tylog.typ': remoteText('helper'),
      'notes/cloud.typ': remoteText('cloud note'),
    };
    final server = await webDavServer(remote, interruptMkcolOnce: true);
    final dir = await Directory.systemTemp.createTemp('anthorum_mkcol_abort_');
    final vault = Vault(dir);
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    await vault.ensureCreated();

    final result = await NextcloudSync(
      nextcloudConfig(server),
    ).sync(vault, initialMode: InitialSyncMode.downloadRemote);

    expect(result.downloaded, remote.length);
    expect(await vault.storage.readText('notes/cloud.typ'), 'cloud note');
  });

  test(
    'a transient mid-transfer abort is retried within the same run',
    () async {
      final remote = <String, RemoteFile>{
        '_system/tylog.typ': remoteText('helper'),
        for (var index = 0; index < 5; index++)
          'notes/$index.typ': remoteText('remote $index'),
      };
      final gets = <String, int>{};
      final server = await webDavServer(
        remote,
        interruptGetOnce: 'notes/3.typ',
        getCounts: gets,
      );
      final dir = await Directory.systemTemp.createTemp('anthorum_transient_');
      final vault = Vault(dir);
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      await vault.ensureCreated();

      final result = await NextcloudSync(
        nextcloudConfig(server),
      ).sync(vault, initialMode: InitialSyncMode.downloadRemote);

      expect(result.downloaded, remote.length);
      expect(gets['notes/3.typ'], 2);
      expect(await vault.storage.readText('notes/3.typ'), 'remote 3');
    },
  );

  test('article requests upload and worker status downloads', () async {
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_job_sync_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    const path = '_system/jobs/articles/request.json';
    const queued = '{"url":"https://example.org/a","status":"queued"}';
    await vault.storage.writeText(path, queued);
    // Each sync closes its client; use a fresh instance per run, as the app does.
    await NextcloudSync(
      nextcloudConfig(server),
    ).sync(vault, initialMode: InitialSyncMode.uploadLocal);
    expect(utf8.decode(remote[path]!.bytes), queued);
    const processing = '{"url":"https://example.org/a","status":"processing"}';
    remote[path] = remoteText(processing);
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(await vault.storage.readText(path), processing);
  });

  test('invalid remote metadata reports a WebDAV protocol error', () async {
    final server = await fixedWebDavServer(remoteModifiedValue: 'not-a-date');
    final dir = await Directory.systemTemp.createTemp('anthorum_bad_propfind_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    await expectLater(
      NextcloudSync(nextcloudConfig(server)).sync(Vault(dir)),
      throwsA(
        isA<HttpException>().having(
          (error) => error.message,
          'message',
          contains('PROPFIND invalid file metadata'),
        ),
      ),
    );
    final events = await traceEvents(Vault(dir));
    expect(events.last['event'], 'failed');
    expect(events.last['stage'], 'list-remote');
    expect(jsonEncode(events), isNot(contains('secret')));
  });

  test('a stalled PROPFIND body times out instead of hanging', () async {
    final originalTimeout = NextcloudSync.propfindBodyTimeout;
    NextcloudSync.propfindBodyTimeout = const Duration(milliseconds: 100);
    addTearDown(() => NextcloudSync.propfindBodyTimeout = originalTimeout);
    final server = await fixedWebDavServer(propfindStalled: true);
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_propfind_stall_',
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    await expectLater(
      NextcloudSync(nextcloudConfig(server)).sync(Vault(dir)),
      throwsA(isA<TimeoutException>()),
    ).timeout(const Duration(seconds: 10));
  });

  test('HTTP 200 HTML is not accepted as an empty WebDAV folder', () async {
    final server = await fixedWebDavServer(
      propfindStatus: HttpStatus.ok,
      propfindBody: '<html>login</html>',
    );
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_html_propfind_',
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    await expectLater(
      NextcloudSync(nextcloudConfig(server)).sync(Vault(dir)),
      throwsA(
        isA<HttpException>().having(
          (error) => error.message,
          'message',
          contains('PROPFIND unexpected status 200'),
        ),
      ),
    );
  });

  test(
    'changed ETag with unchanged local hash downloads remote content',
    () async {
      final server = await fixedWebDavServer(
        remoteContent: 'remote changed',
        etag: '"remote-2"',
      );
      final dir = await Directory.systemTemp.createTemp('anthorum_etag_');
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      final note = File('${dir.path}/daily/2026/07/note.typ');
      await note.parent.create(recursive: true);
      await note.writeAsString('local old');
      await seedCursor(vault, 'daily/2026/07/note.typ', note, '"remote-1"');

      final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

      expect(result.downloaded, 1);
      expect(await note.readAsString(), 'remote changed');
    },
  );

  test('fresh upload is followed by a remote edit download', () async {
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_two_way_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    final note = File('${dir.path}/daily/2026/07/note.typ');
    await note.parent.create(recursive: true);
    await note.writeAsString('android edit');

    final first = await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(first.uploaded, greaterThan(0));
    expect(
      utf8.decode(remote['daily/2026/07/note.typ']!.bytes),
      'android edit',
    );

    remote['daily/2026/07/note.typ'] = RemoteFile(
      bytes: utf8.encode('android edit\nmac edit'),
      etag: '"mac-edit"',
      modified: DateTime.now().toUtc().add(const Duration(seconds: 1)),
    );
    final second = await NextcloudSync(nextcloudConfig(server)).sync(vault);

    expect(second.downloaded, 1);
    expect(await note.readAsString(), 'android edit\nmac edit');
  });

  test('unquoted PUT etag does not cause a ping-pong download', () async {
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote, unquotedPutEtag: true);
    final dir = await Directory.systemTemp.createTemp('anthorum_pingpong_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    final note = File('${dir.path}/daily/2026/07/note.typ');
    await note.parent.create(recursive: true);
    await note.writeAsString('android edit');

    final first = await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(first.uploaded, greaterThan(0));

    // Nothing changed remotely. The second sync must settle — not re-download the
    // file we just uploaded merely because the PUT etag was returned unquoted.
    final second = await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(second.downloaded, 0);
    expect(second.uploaded, 0);
  });

  test('interrupted download leaves the original note untouched', () async {
    final server = await fixedWebDavServer(
      interrupted: true,
      remoteContent: 'remote note',
    );
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_broken_remote_',
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    final note = File('${dir.path}/daily/2026/07/note.typ');
    await note.parent.create(recursive: true);
    await note.writeAsString('keep local');
    await note.setLastModified(DateTime.utc(2020));

    await expectLater(
      NextcloudSync(nextcloudConfig(server)).sync(vault, trigger: 'test'),
      throwsA(anything),
    );

    expect(await note.readAsString(), 'keep local');
    expect(
      await note.parent
          .list()
          .where((file) => file.path.contains('.download-'))
          .isEmpty,
      isTrue,
    );
  });

  test('truncated chunked download is never committed', () async {
    final server = await fixedWebDavServer(
      truncatedChunked: true,
      remoteContent: 'full remote note content',
    );
    final dir = await Directory.systemTemp.createTemp('anthorum_truncated_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    final note = File('${dir.path}/daily/2026/07/note.typ');
    await note.parent.create(recursive: true);
    await note.writeAsString('keep local');
    await note.setLastModified(DateTime.utc(2020));

    await expectLater(
      NextcloudSync(nextcloudConfig(server)).sync(vault, trigger: 'test'),
      throwsA(anything),
    );

    expect(await note.readAsString(), 'keep local');
  });

  test('remote checksums avoid equality GETs', () async {
    final dir = await Directory.systemTemp.createTemp('anthorum_checksum_');
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/same.typ', 'same note');
    final remote = <String, RemoteFile>{
      '_system/tylog.typ': remoteBytes(
        await vault.storage.readBytes('_system/tylog.typ'),
      ),
      'notes/same.typ': remoteText('same note'),
    };
    final metrics = WebDavMetrics();
    final server = await webDavServer(
      remote,
      includeChecksums: true,
      metrics: metrics,
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    final result = await NextcloudSync(
      nextcloudConfig(server),
    ).sync(vault, initialMode: InitialSyncMode.safeMerge);
    expect(result.conflicts, 0);
    expect(metrics.individualGets, 0);
  });

  test(
    'lowercase server checksum is self-repaired for an in-sync file',
    () async {
      final content = utf8.encode('poisoned upload');
      final remote = <String, RemoteFile>{
        'daily/2026/07/note.typ': RemoteFile(
          bytes: content,
          etag: '"remote-1"',
          modified: DateTime.utc(2026, 7, 1),
        ),
      };
      final uploads = <Map<String, Object?>>[];
      final server = await webDavServer(
        remote,
        lowercaseChecksums: true,
        uploads: uploads,
      );
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_checksum_repair_',
      );
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      await vault.storage.writeBytes('daily/2026/07/note.typ', content);

      final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

      final repairs = uploads
          .where((upload) => upload['path'] == 'daily/2026/07/note.typ')
          .toList();
      expect(repairs, hasLength(1));
      expect(repairs.single['checksum'], startsWith('SHA256:'));
      expect(repairs.single['body'], 'poisoned upload');
      expect(result.repaired, greaterThanOrEqualTo(1));
      expect(result.conflicts, 0);

      // Second sync: the repair PUT already replaced the stored checksum
      // with the uppercase type, so nothing re-fires.
      uploads.clear();
      final second = await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(
        uploads.where((upload) => upload['path'] == 'daily/2026/07/note.typ'),
        isEmpty,
      );
      expect(second.conflicts, 0);
    },
  );

  for (final cancelAfterFirstFile in [false, true]) {
    test(
      'cancellation ${cancelAfterFirstFile ? 'after first file' : 'before file loop'} resumes without duplicate uploads',
      () async {
        final remote = <String, RemoteFile>{};
        final uploads = <Map<String, Object?>>[];
        final server = await webDavServer(
          remote,
          uploads: uploads,
          transferDelay: const Duration(milliseconds: 40),
        );
        final dir = await Directory.systemTemp.createTemp('anthorum_cancel_');
        addTearDown(() async {
          await server.close(force: true);
          await dir.delete(recursive: true);
        });
        final vault = Vault(dir);
        for (var i = 0; i < 20; i++) {
          await vault.storage.writeText('notes/$i.typ', 'note $i');
        }
        var cancelled = false;
        await expectLater(
          NextcloudSync(
            nextcloudConfig(server),
            onProgress: (stage, _) {
              if (cancelAfterFirstFile
                  ? stage.startsWith('sync-file 1/')
                  : stage == 'detect-renames') {
                cancelled = true;
              }
            },
          ).sync(vault, isCancelled: () => cancelled),
          throwsA(isA<SyncCancelled>()),
        );
        final uploadedBeforeRetry = remote.length;
        if (cancelAfterFirstFile) {
          // In-flight files finish, but workers must not pick up more paths.
          expect(uploadedBeforeRetry, inInclusiveRange(1, 8));
        } else {
          expect(uploads, isEmpty);
          expect(uploadedBeforeRetry, 0);
        }
        final state = await loadSyncStateForTesting(
          NextcloudSync(nextcloudConfig(server)),
          Vault(dir),
        );
        expect(state.cursors.length, uploadedBeforeRetry);
        expect(state.folders, isEmpty);
        final events = await traceEvents(vault);
        expect(events.last['event'], 'cancelled');
        expect(events.where((event) => event['event'] == 'failed'), isEmpty);
        expect(await loadSyncConflicts(vault), isEmpty);

        final result = await NextcloudSync(
          nextcloudConfig(server),
        ).sync(Vault(dir));
        expect(result.uploaded, 20 - uploadedBeforeRetry);
        expect(result.conflicts, 0);
        expect(remote.length, 20);
        expect(uploads.length, 20);
        expect(await loadSyncConflicts(vault), isEmpty);
        for (var i = 0; i < 20; i++) {
          expect(utf8.decode(remote['notes/$i.typ']!.bytes), 'note $i');
        }
      },
    );
  }

  test(
    'path transfers use two to eight workers and one MKCOL per parent',
    () async {
      final remote = <String, RemoteFile>{};
      final metrics = WebDavMetrics();
      final server = await webDavServer(
        remote,
        transferDelay: const Duration(milliseconds: 40),
        metrics: metrics,
      );
      final dir = await Directory.systemTemp.createTemp('anthorum_parallel_');
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      for (var i = 0; i < 12; i++) {
        await vault.storage.writeText('notes/$i.typ', 'note $i');
      }

      await NextcloudSync(
        nextcloudConfig(server),
      ).sync(vault, initialMode: InitialSyncMode.uploadLocal);

      expect(metrics.maxTransfers, greaterThan(1));
      expect(metrics.maxTransfers, lessThanOrEqualTo(8));
      expect(
        metrics.mkcols['/remote.php/dav/files/alice/TyLogVault/notes/'],
        1,
      );
    },
  );

  test('archive restore reports downloaded bytes', () async {
    final random = Random(1);
    final remote = <String, RemoteFile>{
      '_system/tylog.typ': remoteText('helper'),
      'notes/cloud.typ': remoteText('cloud note'),
      'assets/blob.bin': remoteBytes(
        List<int>.generate(1024 * 1024, (_) => random.nextInt(256)),
      ),
    };
    final server = await webDavServer(
      remote,
      serveArchive: true,
      archiveChunkDelay: const Duration(milliseconds: 550),
    );
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_archive_progress_',
    );
    final vault = Vault(dir);
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    await vault.ensureCreated();
    final stages = <String>[];

    await NextcloudSync(
      nextcloudConfig(server),
      onProgress: (stage, _) => stages.add(stage),
    ).sync(vault, initialMode: InitialSyncMode.downloadRemote);

    expect(
      stages,
      contains(matches(RegExp(r'^download-archive [1-9][0-9]?%$'))),
    );
    expect(stages, contains('download-archive 100%'));
    expect(await vault.storage.readText('notes/cloud.typ'), 'cloud note');
  });

  test('1602-file restore uses two PROPFINDs and one ZIP GET', () async {
    final remote = <String, RemoteFile>{
      '_system/tylog.typ': remoteText('helper'),
      for (var i = 0; i < 1602; i++)
        'articles/$i.typ': remoteText('article $i'),
    };
    final metrics = WebDavMetrics();
    final server = await webDavServer(
      remote,
      includeChecksums: true,
      serveArchive: true,
      metrics: metrics,
    );
    final dir = await Directory.systemTemp.createTemp('anthorum_archive_');
    final vault = Vault(dir);
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    await vault.ensureCreated();

    final result = await NextcloudSync(
      nextcloudConfig(server),
    ).sync(vault, initialMode: InitialSyncMode.downloadRemote);

    expect(result.downloaded, remote.length);
    expect(metrics.propfinds, 2);
    expect(metrics.archiveGets, 1);
    expect(metrics.individualGets, 0);
    expect(await vault.storage.readText('articles/1601.typ'), 'article 1601');
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('unsupported ZIP restore falls back to individual transfers', () async {
    final remote = <String, RemoteFile>{
      '_system/tylog.typ': remoteText('helper'),
      'notes/cloud.typ': remoteText('cloud note'),
    };
    final metrics = WebDavMetrics();
    final server = await webDavServer(remote, metrics: metrics);
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_archive_fallback_',
    );
    final vault = Vault(dir);
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    await vault.ensureCreated();

    await NextcloudSync(
      nextcloudConfig(server),
    ).sync(vault, initialMode: InitialSyncMode.downloadRemote);

    expect(metrics.archiveGets, 1);
    expect(metrics.individualGets, remote.length);
    expect(await vault.storage.readText('notes/cloud.typ'), 'cloud note');
  });

  test('changed ZIP snapshot makes no user-visible local changes', () async {
    final remote = <String, RemoteFile>{
      '_system/tylog.typ': remoteText('helper'),
      for (var i = 0; i < 32; i++) 'notes/$i.typ': remoteText('note $i'),
    };
    final server = await webDavServer(
      remote,
      serveArchive: true,
      changeSnapshotAfterArchive: true,
    );
    final dir = await Directory.systemTemp.createTemp('anthorum_archive_race_');
    final vault = Vault(dir);
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    await vault.ensureCreated();
    final starter = await vault.todayNote(DateTime(2026, 7, 15));
    await vault.storage.writeText(starter, emptyDailyTemplate(starter)!);

    await expectLater(
      NextcloudSync(
        nextcloudConfig(server),
      ).sync(vault, initialMode: InitialSyncMode.downloadRemote),
      throwsStateError,
    );

    expect(await vault.storage.exists(starter), isTrue);
    expect(await vault.storage.exists('notes/0.typ'), isFalse);
  });

  test('concurrent uploads into a new folder wait for its MKCOL', () async {
    final folders = <String>{
      '/remote.php/dav/files/alice/',
      '/remote.php/dav/files/alice/TyLogVault/',
    };
    final put404 = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      if (request.method == 'MKCOL') {
        await Future<void>.delayed(const Duration(milliseconds: 80));
        if (!folders.contains(request.uri.path)) {
          folders.add(request.uri.path);
          request.response.statusCode = 201;
        } else {
          request.response.statusCode = 405;
        }
      } else if (request.method == 'PUT') {
        final parent = request.uri.path.substring(
          0,
          request.uri.path.lastIndexOf('/') + 1,
        );
        if (!folders.contains(parent)) {
          request.response.statusCode = 404;
          put404.add(request.uri.path);
        } else {
          final etag = 'e${DateTime.now().microsecondsSinceEpoch}';
          request.response.statusCode = 201;
          request.response.headers.set('oc-etag', etag);
          await request.drain<void>();
        }
      } else if (request.method == 'PROPFIND') {
        request.response.statusCode = 207;
        request.response.write('<d:multistatus xmlns:d="DAV:"/>');
      } else {
        request.response.statusCode = 201;
      }
      await request.response.close();
    });
    final dir = await Directory.systemTemp.createTemp('anthorum_concurrent_');
    addTearDown(() => deleteTempDir(dir));
    final vault = Vault(dir);
    await vault.ensureCreated();
    for (var i = 1; i <= 6; i++) {
      await vault.storage.writeText('notes/new/$i.typ', 'note $i');
    }
    final config = NextcloudConfig(
      serverUrl: 'http://${server.address.address}:${server.port}',
      username: 'alice',
      password: 'secret',
    );

    await NextcloudSync(
      config,
    ).sync(vault, initialMode: InitialSyncMode.uploadLocal);

    expect(put404, isEmpty);
  });
}

/// Counts recursive tree walks. On the P30's 11,610-file vault one walk is
/// 9.3s of an 18.1s pass, so a pass must never pay for two.
class _StreamingUploadStorage extends LocalVaultStorage {
  _StreamingUploadStorage(super.root);
  @override
  Future<Uint8List> readBytes(String path) {
    if (path == 'assets/large.bin') throw StateError('Whole-file buffering');
    return super.readBytes(path);
  }
}
