import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/sync_versions.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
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

  test('worker heartbeats are device bookkeeping, not vault content', () {
    expect(isDeviceScopedVaultPath('_system/workers/mac.local.json'), isTrue);
    expect(isDeviceScopedVaultPath('notes/a.typ'), isFalse);
  });

  group('seamless sync', () {
    Future<
      ({
        Vault vault,
        HttpServer server,
        Map<String, RemoteFile> remote,
        WebDavMetrics metrics,
        Map<String, String> folderEtags,
        List<Map<String, Object?>> uploads,
      })
    >
    synced({
      FutureOr<void> Function(String)? onBeforePut,
      bool ignoreDepthOne = false,
      bool omitPutEtag = false,
      bool includeChecksums = true,
      FutureOr<void> Function(String)? onAfterPut,
    }) async {
      final remote = {
        'daily/2026/10/day.typ': remoteText('base daily'),
        'notes/other.typ': remoteText('base other'),
        'notes/keeper.typ': remoteText('keeper'),
      };
      final metrics = WebDavMetrics();
      final folderEtags = <String, String>{};
      final uploads = <Map<String, Object?>>[];
      final server = await webDavServer(
        remote,
        metrics: metrics,
        folderEtags: folderEtags,
        uploads: uploads,
        onBeforePut: onBeforePut,
        includeChecksums: includeChecksums,
        unquotedPutEtag: true,
        ignoreDepthOne: ignoreDepthOne,
        omitPutEtag: omitPutEtag,
        onAfterPut: onAfterPut,
      );
      final dir = await Directory.systemTemp.createTemp('anthorum_seamless_');
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault.withStorage(_ListCountingStorage(dir));
      await vault.ensureCreated();
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      metrics.propfinds = 0;
      metrics.depthInfinityPropfinds = 0;
      metrics.depthZeroPropfinds = 0;
      metrics.individualGets = 0;
      metrics.puts = 0;
      metrics.listedFolders.clear();
      uploads.clear();
      return (
        vault: vault,
        server: server,
        remote: remote,
        metrics: metrics,
        folderEtags: folderEtags,
        uploads: uploads,
      );
    }

    test('listed PUT ETags confirm uploads without GETs', () async {
      final s = await synced(includeChecksums: false);
      const note = 'notes/other.typ';
      const revision = '_system/revisions/other.json';
      await s.vault.saveNote(note, 'autosaved edit');
      await s.vault.saveNote(revision, jsonEncode({'payload': 'x' * 240000}));
      final upload = await NextcloudSync(
        nextcloudConfig(s.server),
      ).sync(s.vault, trigger: 'autosave', pushOnly: true);
      expect(upload.uploaded, 2);
      expect(s.metrics.individualGets, 0);
      final state =
          jsonDecode(
                await s.vault.storage.readText('.anthorum/sync_state.json'),
              )
              as Map;
      expect(state['cursors'][note]['remoteConfirmed'], isNull);
      expect(state['cursors'][revision]['remoteConfirmed'], isNull);
      // Resume a cursor checkpoint written before the post-PUT listing.
      for (final path in [note, revision]) {
        state['cursors'][path]['remoteConfirmed'] = false;
      }
      await s.vault.storage.writeText(
        '.anthorum/sync_state.json',
        jsonEncode(state),
      );
      s.metrics.propfinds = 0;
      s.metrics.individualGets = 0;
      final result = await NextcloudSync(
        nextcloudConfig(s.server),
      ).sync(s.vault, trigger: 'autosave');
      expect(result.conflicts, 0);
      expect(s.metrics.individualGets, 0);
      expect(
        await s.vault.storage.readText('.anthorum/sync_state.json'),
        isNot(contains('"remoteConfirmed":false')),
      );
    });

    test(
      'confirmed local bytes need no undo copy on download, only on delete',
      () async {
        final s = await synced();
        const path = 'notes/other.typ';
        s.remote[path] = remoteText('peer replacement');
        final download = await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault);
        expect(download.downloaded, 1);
        expect(await s.vault.storage.exists('.anthorum/undo'), isFalse);
        s.remote.remove(path);
        final deletion = await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault);
        expect(deletion.deletedLocal, 1);
        final kept = await listSyncVersions(s.vault.storage);
        expect(kept.single.path, path);
        expect(
          await s.vault.storage.readText(kept.single.copyPath),
          'peer replacement',
        );
      },
    );

    test(
      'unconfirmed local bytes are copied before download overwrite',
      () async {
        final s = await synced();
        const path = 'notes/other.typ';
        final state =
            jsonDecode(
                  await s.vault.storage.readText('.anthorum/sync_state.json'),
                )
                as Map;
        state['cursors'][path]['remoteConfirmed'] = false;
        await s.vault.storage.writeText(
          '.anthorum/sync_state.json',
          jsonEncode(state),
        );
        s.remote[path] = remoteText('base other\npeer appended\n');
        final result = await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault);
        expect(result.downloaded, 1);
        final copies = await s.vault.storage.list(
          path: '.anthorum/undo',
          recursive: true,
        );
        final copy = copies.singleWhere(
          (e) => !e.isDirectory && e.path.endsWith('/$path'),
        );
        expect(await s.vault.storage.readText(copy.path), 'base other');
      },
    );

    test('unsynced local bytes are copied before deleteLocal', () async {
      final s = await synced();
      const path = 'notes/other.typ';
      s.remote.remove(path);
      var checks = 0;
      final storage = s.vault.storage as _ListCountingStorage;
      final deletion = await NextcloudSync(
        nextcloudConfig(s.server),
        canReplaceLocal: (candidate) {
          if (candidate == path && ++checks == 2) {
            // The save lands after deleteLocal's hash check, before its copy.
            File(
              '${storage.root.path}/$path',
            ).writeAsStringSync('unsynced local edit');
          }
          return true;
        },
      ).sync(s.vault);
      expect(deletion.deletedLocal, 1);
      expect(await s.vault.storage.exists(path), isFalse);
      final copies = await s.vault.storage.list(
        path: '.anthorum/undo',
        recursive: true,
      );
      final copy = copies.singleWhere(
        (e) => !e.isDirectory && e.path.endsWith('/$path'),
      );
      expect(await s.vault.storage.readText(copy.path), 'unsynced local edit');
    });

    test('unchanged vault costs one PROPFIND and no GETs', () async {
      final s = await synced();
      final result = await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault);
      expect(result.downloaded, 0);
      expect(s.metrics.propfinds, 1);
      expect(s.metrics.depthZeroPropfinds, 1);
      expect(s.metrics.individualGets, 0);
    });

    test('idle poll after own upload only probes root', () async {
      final s = await synced();
      await s.vault.saveNote('daily/2026/10/day.typ', 'local daily');
      await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault, pushOnly: true);
      expect(s.metrics.listedFolders, [
        'daily/2026/10/',
        'daily/2026/',
        'daily/',
        '',
      ]);
      s.metrics.propfinds = 0;
      s.metrics.depthZeroPropfinds = 0;
      s.metrics.listedFolders.clear();
      final storage = s.vault.storage as _ListCountingStorage;
      storage.recursiveLists = 0;
      await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault, trigger: 'poll');
      expect(s.metrics.propfinds, 1);
      expect(s.metrics.depthZeroPropfinds, 1);
      expect(s.metrics.listedFolders, isEmpty);
      expect(storage.recursiveLists, 0);
    });

    test('own index upload leaves the next poll at one root probe', () async {
      final s = await synced();
      await s.vault.storage.writeText('_system/index/own.json', '{"schema":4}');
      await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault);
      s.metrics.propfinds = 0;
      s.metrics.depthZeroPropfinds = 0;
      s.metrics.listedFolders.clear();
      await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault, trigger: 'poll');
      expect(s.metrics.propfinds, 1);
      expect(s.metrics.depthZeroPropfinds, 1);
      expect(s.metrics.listedFolders, isEmpty);
      final trace = (await traceEvents(s.vault)).last;
      expect(trace['listedFolders'], 0);
      expect(trace['listedEntries'], 0);
    });

    test(
      'cached poll preserves a conflicted new local file without a cursor',
      () async {
        final s = await synced();
        const path = 'notes/new-conflict.typ';
        const local = 'local new file';
        await s.vault.storage.writeText(path, local);
        s.remote[path] = remoteText('remote new file');
        await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault);
        final conflict = (await loadSyncConflicts(s.vault)).single;
        expect(conflict.path, path);
        final state =
            jsonDecode(
                  await s.vault.storage.readText('.anthorum/sync_state.json'),
                )
                as Map;
        expect((state['cursors'] as Map).containsKey(path), isFalse);
        s.remote.remove(path);
        s.remote['daily/2026/10/day.typ'] = remoteText('unrelated change');
        final storage = s.vault.storage as _ListCountingStorage;
        storage.recursiveLists = 0;
        await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault, trigger: 'poll');
        expect(storage.recursiveLists, 0);
        expect((await loadSyncConflicts(s.vault)).single.id, conflict.id);
        expect(await s.vault.storage.readText(path), local);
      },
    );

    test(
      'pending conflict polls only probe root and relist changed folders',
      () async {
        final s = await synced();
        const path = 'notes/conflicted.typ';
        await s.vault.storage.writeText(path, 'local disagreement');
        s.remote[path] = remoteText('remote disagreement');
        await NextcloudSync(nextcloudConfig(s.server), isWindows: false).sync(s.vault);
        expect((await loadSyncConflicts(s.vault)).single.path, path);
        s.metrics.propfinds = 0;
        s.metrics.depthZeroPropfinds = 0;
        s.metrics.listedFolders.clear();
        final storage = s.vault.storage as _ListCountingStorage;
        storage.recursiveLists = 0;
        await NextcloudSync(
          nextcloudConfig(s.server),
          isWindows: false,
        ).sync(s.vault, trigger: 'poll');
        expect(s.metrics.propfinds, 1);
        expect(s.metrics.depthZeroPropfinds, 1);
        expect(s.metrics.listedFolders, isEmpty);
        expect(s.metrics.depthInfinityPropfinds, 0);
        expect(storage.recursiveLists, 0);
        expect((await loadSyncConflicts(s.vault)).single.remoteExists, isTrue);

        s.vault.lastFullSyncScan = DateTime.now().subtract(
          const Duration(minutes: 11),
        );
        s.metrics.propfinds = 0;
        s.metrics.depthZeroPropfinds = 0;
        await NextcloudSync(
          nextcloudConfig(s.server),
          isWindows: false,
        ).sync(s.vault, trigger: 'poll');
        expect(s.metrics.propfinds, 1);
        expect(s.metrics.depthZeroPropfinds, 1);
        expect(s.metrics.listedFolders, isEmpty);
        expect(storage.recursiveLists, 1);

        // An unrelated edit must not re-list the unchanged conflicted folder
        // or mistake the old cursor for the conflict's current remote version.
        s.remote['daily/2026/10/day.typ'] = remoteText('changed daily');
        await NextcloudSync(
          nextcloudConfig(s.server),
          isWindows: false,
        ).sync(s.vault, trigger: 'poll');
        expect(s.metrics.listedFolders, [
          '',
          'daily/',
          'daily/2026/',
          'daily/2026/10/',
        ]);
        var conflict = (await loadSyncConflicts(s.vault)).single;
        expect(
          await s.vault.storage.readText(conflict.remoteSnapshot!),
          'remote disagreement',
        );

        s.metrics.listedFolders.clear();
        s.remote[path] = remoteText('remote changed again');
        await NextcloudSync(
          nextcloudConfig(s.server),
          isWindows: false,
        ).sync(s.vault, trigger: 'poll');
        expect(s.metrics.listedFolders, ['', 'notes/']);
        conflict = (await loadSyncConflicts(s.vault)).single;
        expect(
          await s.vault.storage.readText(conflict.remoteSnapshot!),
          'remote changed again',
        );
        expect(await s.vault.storage.readText(path), 'local disagreement');
      },
    );

    test(
      'internal writes and autosave reuse the ten-minute local scan',
      () async {
        final s = await synced();
        final storage = s.vault.storage as _ListCountingStorage;
        storage.recursiveLists = 0;
        for (final path in [
          '.anthorum/internal.json',
          '_index/internal.json',
          '_system/index/own.json',
        ]) {
          await s.vault.saveNote(path, '{}');
        }
        expect(s.vault.hasPendingSyncWrites, isFalse);
        await NextcloudSync(
          nextcloudConfig(s.server),
        ).sync(s.vault, trigger: 'autosave');
        expect(storage.recursiveLists, 0);
        expect(s.metrics.propfinds, 1);
      },
    );

    for (final localOnly in [true, false]) {
      test(
        'one-sided job change uses ${localOnly ? 'upload' : 'download'} despite clock skew',
        () async {
          final s = await synced();
          const path = '_system/jobs/articles/job.json';
          await s.vault.storage.writeText(path, '{"status":"queued"}');
          s.remote[path] = remoteText('{"status":"queued"}');
          await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault);
          final file = File(
            '${(s.vault.storage as _ListCountingStorage).root.path}/$path',
          );
          if (localOnly) {
            await s.vault.storage.writeText(path, '{"status":"local"}');
            await file.setLastModified(DateTime.utc(2020));
          } else {
            await file.setLastModified(DateTime.utc(2040));
            s.remote[path] = remoteText('{"status":"remote"}');
          }
          final result = await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault);
          expect(result.uploaded, localOnly ? 1 : 0);
          expect(result.downloaded, localOnly ? 0 : 1);
          final expected = localOnly
              ? '{"status":"local"}'
              : '{"status":"remote"}';
          expect(await s.vault.readText(path), expected);
          expect(utf8.decode(s.remote[path]!.bytes), expected);
        },
      );
    }

    test('failed job auto-resolution preserves conflict snapshots', () async {
      const path = '_system/jobs/articles/job.json';
      var fail = false;
      late Map<String, RemoteFile> remote;
      final s = await synced(
        onBeforePut: (uploadedPath) {
          if (fail && uploadedPath == path) {
            remote[path] = remoteText('{"status":"raced"}');
          }
        },
      );
      remote = s.remote;
      await s.vault.storage.writeText(path, '{"status":"local"}');
      remote[path] = RemoteFile(
        bytes: utf8.encode('{"status":"remote"}'),
        etag: '"job"',
        modified: DateTime.utc(2020),
      );
      await createSyncConflict(
        s.vault,
        path,
        localBytes: utf8.encode('{"status":"local"}'),
        remoteBytes: utf8.encode('{"status":"remote"}'),
      );
      final conflict = (await loadSyncConflicts(s.vault)).single;
      fail = true;
      await expectLater(
        NextcloudSync(nextcloudConfig(s.server)).sync(s.vault),
        throwsA(anything),
      );
      expect((await loadSyncConflicts(s.vault)).single.id, conflict.id);
      expect(
        await s.vault.storage.readText(conflict.localSnapshot!),
        '{"status":"local"}',
      );
      expect(
        await s.vault.storage.readText(conflict.remoteSnapshot!),
        '{"status":"remote"}',
      );
    });

    for (final localNewer in [true, false]) {
      test(
        'pre-existing job conflict resolves to ${localNewer ? 'local newer' : 'remote on tie'}',
        () async {
          final s = await synced();
          const path = '_system/jobs/articles/job.json';
          await s.vault.storage.writeText(path, '{"status":"queued"}');
          s.remote[path] = remoteText('{"status":"queued"}');
          await NextcloudSync(
            nextcloudConfig(s.server),
            isWindows: false,
          ).sync(s.vault);
          final stat = await s.vault.storage.stat(path);
          s.remote[path] = RemoteFile(
            bytes: utf8.encode('{"status":"done"}'),
            modified: stat!.modified!.subtract(
              Duration(seconds: localNewer ? 10 : 0),
            ),
            etag: 'job-remote',
          );
          await createSyncConflict(
            s.vault,
            path,
            localBytes: utf8.encode('{"status":"queued"}'),
            remoteBytes: utf8.encode('{"status":"done"}'),
          );
          final result = await NextcloudSync(
            nextcloudConfig(s.server),
            isWindows: false,
          ).sync(s.vault);
          expect(result.conflicts, 0);
          expect(await loadSyncConflicts(s.vault), isEmpty);
          expect(s.metrics.depthInfinityPropfinds, 0);
          final expected = localNewer
              ? '{"status":"queued"}'
              : '{"status":"done"}';
          expect(await s.vault.storage.readText(path), expected);
          expect(utf8.decode(s.remote[path]!.bytes), expected);
        },
      );
    }

    test('deep edit lists only its ancestors and downloads one file', () async {
      final s = await synced();
      s.remote['daily/2026/10/day.typ'] = remoteText('changed daily');
      final result = await NextcloudSync(
        nextcloudConfig(s.server),
        isWindows: false,
      ).sync(s.vault);
      expect(s.metrics.listedFolders, [
        '',
        'daily/',
        'daily/2026/',
        'daily/2026/10/',
      ]);
      expect(s.metrics.depthInfinityPropfinds, 0);
      expect(s.metrics.propfinds, 5); // Root probe plus four changed folders.
      expect(s.metrics.individualGets, 1);
      expect(result.downloaded, 1);
      expect(await s.vault.readText('daily/2026/10/day.typ'), 'changed daily');
    });

    test(
      'dirty saves push without listing, using cursor and new-file guards',
      () async {
        final s = await synced();
        await s.vault.saveNote('daily/2026/10/day.typ', 'local daily');
        await s.vault.saveNote('notes/new.typ', 'new note');
        final result = await NextcloudSync(
          nextcloudConfig(s.server),
        ).sync(s.vault, pushOnly: true);
        expect(result.uploaded, 2);
        expect(s.metrics.listedFolders, isNotEmpty);
        expect(s.metrics.individualGets, 0);
        expect(
          s.uploads.singleWhere(
            (e) => e['path'] == 'daily/2026/10/day.typ',
          )['ifMatch'],
          '"fixture-${sha256.convert(utf8.encode('base daily'))}"',
        );
        expect(
          s.uploads.singleWhere(
            (e) => e['path'] == 'notes/new.typ',
          )['ifNoneMatch'],
          '*',
        );
        expect(
          utf8.decode(s.remote['daily/2026/10/day.typ']!.bytes),
          'local daily',
        );
        final state =
            jsonDecode(
                  await s.vault.storage.readText('.anthorum/sync_state.json'),
                )
                as Map;
        expect(
          state['cursors']['daily/2026/10/day.typ']['remoteEtag'],
          s.remote['daily/2026/10/day.typ']!.etag.replaceAll('"', ''),
        );
        expect(s.vault.hasPendingSyncWrites, isFalse);
      },
    );

    test(
      'PUT without ETag preserves local upload against a later peer edit',
      () async {
        late Map<String, RemoteFile> remote;
        var armed = false;
        const path = 'daily/2026/10/day.typ';
        final s = await synced(
          omitPutEtag: true,
          onAfterPut: (uploadedPath) {
            if (armed && uploadedPath == path) {
              armed = false;
              remote[path] = remoteText('peer edit after upload');
            }
          },
        );
        remote = s.remote;
        armed = true;
        await s.vault.saveNote(path, 'local upload');
        await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault, pushOnly: true);
        final state =
            jsonDecode(
                  await s.vault.storage.readText('.anthorum/sync_state.json'),
                )
                as Map;
        expect(state['cursors'][path]['remoteEtag'], isNull);
        expect(s.metrics.listedFolders, isNotEmpty);
        final result = await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault);
        expect(result.conflicts, 1);
        expect(result.downloaded, 0);
        expect(await s.vault.readText(path), 'local upload');
        final conflict = (await loadSyncConflicts(s.vault)).single;
        expect(await s.vault.readText(conflict.localSnapshot!), 'local upload');
        expect(
          await s.vault.readText(conflict.remoteSnapshot!),
          'peer edit after upload',
        );
        expect(utf8.decode(remote[path]!.bytes), 'peer edit after upload');
      },
    );

    test('push-first rejects NFC/NFD collisions before any PUT', () async {
      for (final pushOnly in [false, true]) {
        const nfd = 'notes/и\u0306.typ';
        final nfc = unorm.nfc(nfd);
        final storage = UnicodeStorage(insensitive: false);
        final vault = Vault.withStorage(storage);
        final remote = <String, RemoteFile>{};
        final metrics = WebDavMetrics();
        final server = await webDavServer(remote, metrics: metrics);
        addTearDown(() => server.close(force: true));
        await vault.ensureCreated();
        await vault.saveNote(nfc, 'original note');
        await NextcloudSync(nextcloudConfig(server)).sync(vault);
        final original = remote[nfc]!;
        metrics.puts = 0;
        await vault.saveNote(nfd, 'different local note');
        await expectLater(
          NextcloudSync(nextcloudConfig(server)).sync(vault, pushOnly: pushOnly),
          throwsA(isA<StateError>()),
        );
        expect(metrics.puts, 0);
        expect(remote[nfc], same(original));
        expect(await vault.readText(nfc), 'original note');
        expect(await vault.readText(nfd), 'different local note');
        expect(vault.isPendingSyncWrite(nfd), isTrue);
      }
    });

    test(
      'stale cursor PUT gets 412 and falls back without losing either edit',
      () async {
        final s = await synced();
        await s.vault.saveNote(
          'daily/2026/10/day.typ',
          'local independent edit',
        );
        s.remote['daily/2026/10/day.typ'] = remoteText(
          'remote independent edit',
        );
        final result = await NextcloudSync(
          nextcloudConfig(s.server),
        ).sync(s.vault, pushOnly: true);
        expect(s.metrics.puts, 1);
        expect(s.metrics.depthInfinityPropfinds, 1);
        expect(result.conflicts, 1);
        expect(
          await s.vault.readText('daily/2026/10/day.typ'),
          'local independent edit',
        );
        expect(
          utf8.decode(s.remote['daily/2026/10/day.typ']!.bytes),
          'remote independent edit',
        );
        final records = await loadSyncConflicts(s.vault);
        expect(records, hasLength(1));
        expect(
          await s.vault.readText(records.single.remoteSnapshot!),
          'remote independent edit',
        );
      },
    );

    test('a save during a push remains queued for the next push', () async {
      late Vault vault;
      var armed = false;
      final s = await synced(
        onBeforePut: (path) async {
          if (armed && path == 'daily/2026/10/day.typ') {
            armed = false;
            await vault.saveNote(path, 'second local edit');
          }
        },
      );
      vault = s.vault;
      armed = true;
      await vault.saveNote('daily/2026/10/day.typ', 'first local edit');
      await NextcloudSync(nextcloudConfig(s.server)).sync(vault, pushOnly: true);
      expect(vault.hasPendingSyncWrites, isTrue);
      expect(
        utf8.decode(s.remote['daily/2026/10/day.typ']!.bytes),
        'first local edit',
      );
      await NextcloudSync(nextcloudConfig(s.server)).sync(vault, pushOnly: true);
      expect(vault.hasPendingSyncWrites, isFalse);
      expect(
        utf8.decode(s.remote['daily/2026/10/day.typ']!.bytes),
        'second local edit',
      );
      expect(s.metrics.listedFolders, hasLength(8));
      expect(s.metrics.depthInfinityPropfinds, 0);
    });

    test(
      'a server ignoring Depth:1 falls back to the complete listing',
      () async {
        final s = await synced(ignoreDepthOne: true);
        s.remote['daily/2026/10/day.typ'] = remoteText('changed daily');
        final result = await NextcloudSync(
          nextcloudConfig(s.server),
          isWindows: false,
        ).sync(s.vault);
        expect(s.metrics.propfinds, 3);
        expect(s.metrics.depthInfinityPropfinds, 1);
        expect(s.metrics.individualGets, 1);
        expect(result.downloaded, 1);
      },
    );

    test('missing folder state falls back to the complete listing', () async {
      final s = await synced();
      const path = '.anthorum/sync_state.json';
      final state = jsonDecode(await s.vault.storage.readText(path)) as Map;
      state.remove('folders');
      await s.vault.storage.writeText(path, jsonEncode(state));
      await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault);
      expect(s.metrics.propfinds, 1);
      expect(s.metrics.depthInfinityPropfinds, 1);
    });

    test(
      'new-file PUT cannot overwrite a concurrently created remote',
      () async {
        final s = await synced();
        await s.vault.saveNote('notes/new.typ', 'local creation');
        s.remote['notes/new.typ'] = remoteText('remote creation');
        final result = await NextcloudSync(
          nextcloudConfig(s.server),
        ).sync(s.vault, pushOnly: true);
        expect(s.metrics.puts, 1);
        expect(s.metrics.depthInfinityPropfinds, 1);
        expect(result.conflicts, 1);
        expect(await s.vault.readText('notes/new.typ'), 'local creation');
        expect(
          utf8.decode(s.remote['notes/new.typ']!.bytes),
          'remote creation',
        );
      },
    );

    test(
      'clean poll pulls stat touched paths without enumerating local tree',
      () async {
        final s = await synced();
        final storage = s.vault.storage as _ListCountingStorage;
        storage.recursiveLists = 0;
        storage.statPaths.clear();
        s.remote['notes/other.typ'] = remoteText('peer edit');
        s.remote['notes/new.typ'] = remoteText('peer creation');
        final result = await NextcloudSync(
          nextcloudConfig(s.server),
        ).sync(s.vault, trigger: 'poll');
        expect(result.downloaded, 2);
        expect(storage.recursiveLists, 0);
        expect(
          storage.statPaths,
          containsAll(['notes/other.typ', 'notes/new.typ']),
        );
        expect(storage.statPaths, isNot(contains('notes/keeper.typ')));
        expect(await s.vault.readText('notes/other.typ'), 'peer edit');
      },
    );

    test(
      'device heartbeat poll pulls without enumerating local tree',
      () async {
        final remote = <String, RemoteFile>{
          '_system/workers/mac.json': remoteText('{"heartbeat":1}'),
        };
        final server = await webDavServer(remote);
        final root = await Directory.systemTemp.createTemp(
          'anthorum_heartbeat_',
        );
        addTearDown(() async {
          await server.close(force: true);
          await root.delete(recursive: true);
        });
        final storage = _ListCountingStorage(root);
        final vault = Vault.withStorage(storage);
        await vault.ensureCreated();
        await NextcloudSync(nextcloudConfig(server)).sync(vault);
        await NextcloudSync(nextcloudConfig(server)).sync(vault, trigger: 'poll');

        remote['_system/workers/mac.json'] = remoteText('{"heartbeat":2}');
        storage.recursiveLists = 0;
        final result = await NextcloudSync(
          nextcloudConfig(server),
        ).sync(vault, trigger: 'poll');

        expect(result.downloaded, 1);
        expect(storage.recursiveLists, 0);
        expect(
          await vault.storage.readText('_system/workers/mac.json'),
          '{"heartbeat":2}',
        );
      },
    );

    for (final staleRecord in [false, true]) {
      test(
        'missing machine revision downloads; stale record=$staleRecord',
        () async {
          final s = await synced();
          final path = '_system/revisions/note-${'a' * 64}.json';
          await s.vault.storage.writeText(path, '{"revision":"old"}');
          s.remote[path] = remoteText('{"revision":"old"}');
          await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault);
          await s.vault.storage.delete(path);
          s.remote[path] = remoteText('{"revision":"new"}');
          if (staleRecord) {
            await createSyncConflict(
              s.vault,
              path,
              localBytes: const [],
              remoteBytes: utf8.encode('{"revision":"old"}'),
            );
            expect(await loadSyncConflicts(s.vault), hasLength(1));
          }
          final result = await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault);
          expect(result.conflicts, 0);
          expect(result.deletedRemote, 0);
          expect(await s.vault.readText(path), '{"revision":"new"}');
          expect(await loadSyncConflicts(s.vault), isEmpty);
          expect(
            await s.vault.storage.list(path: '.anthorum/conflicts'),
            isEmpty,
          );
        },
      );
    }

    test(
      'remote deletion in a re-listed folder applies in one poll pull',
      () async {
        final s = await synced();
        final storage = s.vault.storage as _ListCountingStorage;
        storage.recursiveLists = 0;
        s.remote.remove('notes/other.typ');
        expect(
          await NextcloudSync(
            nextcloudConfig(s.server),
            isWindows: false,
          ).pollIsUnchanged(s.vault, dirty: false),
          isFalse,
        );
        final result = await NextcloudSync(
          nextcloudConfig(s.server),
          isWindows: false,
        ).sync(s.vault, trigger: 'poll', remoteChanged: true);
        expect(
          s.metrics.propfinds,
          3,
        ); // One probe, root + notes; no confirmation.
        expect(s.metrics.depthZeroPropfinds, 1);
        expect(s.metrics.depthInfinityPropfinds, 0);
        expect(s.metrics.individualGets, 0);
        expect(s.metrics.puts, 0);
        expect(s.metrics.listedFolders, contains('notes/'));
        expect(result.deletedLocal, 1);
        expect(storage.recursiveLists, 0);
        expect(await storage.exists('notes/other.typ'), isFalse);
        expect(await s.vault.readText('notes/keeper.typ'), 'keeper');
      },
    );

    for (final trigger in ['poll', 'resume']) {
      test(
        'outside-app changes reach cloud on ${trigger == 'poll' ? '10-minute scan' : 'resume'}',
        () async {
          final s = await synced();
          final storage = s.vault.storage as _ListCountingStorage;
          storage.recursiveLists = 0;
          await storage.writeText('notes/other.typ', 'outside edit');
          await storage.writeText('notes/outside.typ', 'outside creation');
          final cleanPoll = await NextcloudSync(
            nextcloudConfig(s.server),
          ).sync(s.vault, trigger: 'poll');
          expect(cleanPoll.uploaded, 0);
          expect(storage.recursiveLists, 0);
          if (trigger == 'poll') {
            s.vault.lastFullSyncScan = DateTime.now().subtract(
              const Duration(minutes: 10),
            );
            expect(
              await NextcloudSync(
                nextcloudConfig(s.server),
              ).pollIsUnchanged(s.vault, dirty: false),
              isFalse,
            );
          }
          final result = await NextcloudSync(
            nextcloudConfig(s.server),
          ).sync(s.vault, trigger: trigger);
          expect(storage.recursiveLists, 1);
          expect(result.uploaded, 2);
          expect(
            utf8.decode(s.remote['notes/other.typ']!.bytes),
            'outside edit',
          );
        },
      );
    }

    test('a note whose saving was cut off is not deleted elsewhere', () async {
      final s = await synced();
      final storage = s.vault.storage;
      // Android replaces a file in two steps; the app was killed in between.
      await storage.writeText('notes/.other.typ.tylog-1.backup', 'other');
      await storage.writeText('notes/.other.typ.tylog-2.tmp', 'newer text');
      await storage.delete('notes/other.typ');
      final result = await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault);
      expect(result.deletedRemote, 0);
      expect(await storage.readText('notes/other.typ'), 'newer text');
      expect(utf8.decode(s.remote['notes/other.typ']!.bytes), 'newer text');
      expect(s.remote.keys.where((path) => path.contains('.tylog-')), isEmpty);
    });

    test(
      'partial scan never turns a missing touched path into a local deletion',
      () async {
        final s = await synced();
        await s.vault.storage.delete('notes/other.typ');
        s.remote['notes/other.typ'] = remoteText('peer edit');
        final result = await NextcloudSync(
          nextcloudConfig(s.server),
        ).sync(s.vault, trigger: 'poll');
        expect(result.deletedRemote, 0);
        expect(s.remote.containsKey('notes/other.typ'), isTrue);
        expect(s.vault.syncScanIsFresh, isFalse);
        final next = await NextcloudSync(
          nextcloudConfig(s.server),
        ).sync(s.vault, trigger: 'poll');
        expect(next.deletedRemote, 0);
        expect(
          next.conflicts,
          1,
          reason: 're-list before deciding local delete versus peer edit',
        );
      },
    );

    test('a sync error forces the next poll to scan fully', () async {
      final s = await synced();
      final storage = s.vault.storage as _ListCountingStorage;
      storage.recursiveLists = 0;
      await expectLater(
        NextcloudSync(
          const NextcloudConfig(serverUrl: '', username: '', password: ''),
        ).sync(s.vault, trigger: 'poll'),
        throwsStateError,
      );
      expect(s.vault.syncScanIsFresh, isFalse);
      await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault, trigger: 'poll');
      expect(storage.recursiveLists, 1);
    });

    for (final pollBetween in [false, true]) {
      test('a pushed new page deleted on the server leaves on the next poll '
          '(A24 W45.21, poll between: $pollBetween)', () async {
        final s = await synced();
        const path = 'notes/fresh.typ';
        await s.vault.saveNote(path, 'new page');
        final push = await NextcloudSync(
          nextcloudConfig(s.server),
        ).sync(s.vault, trigger: 'autosave', pushOnly: true);
        expect(push.uploaded, 1);
        if (pollBetween) {
          await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault, trigger: 'poll');
        }
        s.remote.remove(path);
        final poll = await NextcloudSync(
          nextcloudConfig(s.server),
        ).sync(s.vault, trigger: 'poll');
        expect((poll.deletedLocal, poll.uploaded), (1, 0));
        expect(await s.vault.storage.exists(path), isFalse);
      });
    }

    test('absence in an unchanged folder never proves deletion', () async {
      final s = await synced();
      final state =
          jsonDecode(
                await s.vault.storage.readText('.anthorum/sync_state.json'),
              )
              as Map;
      s.folderEtags['notes/'] = state['folders']['notes/'] as String;
      s.remote.remove('notes/other.typ');
      s.remote['daily/2026/10/day.typ'] = remoteText('changed daily');
      final result = await NextcloudSync(
        nextcloudConfig(s.server),
        isWindows: false,
      ).sync(s.vault);
      expect(s.metrics.listedFolders, isNot(contains('notes/')));
      expect(result.deletedLocal, 0);
      expect(await s.vault.readText('notes/other.typ'), 'base other');
      s.folderEtags.clear();
      s.remote['daily/2026/10/day.typ'] = remoteText('changed again');
      final next = await NextcloudSync(
        nextcloudConfig(s.server),
        isWindows: false,
      ).sync(s.vault);
      expect(next.deletedLocal, 1);
    });
  });

  test('no-change sync skips the local index rebuild', () {
    const unchanged = SyncResult(
      trigger: 'poll',
      uploaded: 0,
      downloaded: 0,
      skipped: 21,
      conflicts: 0,
      remoteCount: 21,
    );
    const downloaded = SyncResult(
      trigger: 'poll',
      uploaded: 0,
      downloaded: 1,
      skipped: 20,
      conflicts: 0,
      remoteCount: 21,
    );

    expect(unchanged.requiresIndexRefresh, isFalse);
    expect(downloaded.requiresIndexRefresh, isTrue);
  });

  // This device rewrites its reading state on every note open and its index
  // donor after every scan. Counting those uploads as "something changed" made
  // each poll trigger a full vault scan, whose donor write fed the next poll —
  // indexing that sustained itself. Content uploads also leave local bytes alone.
  test('uploads skip the reindex, including content uploads', () async {
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_selfupload_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await NextcloudSync(nextcloudConfig(server)).sync(vault);

    Future<File> write(String relative, String body) async {
      final file = File('${dir.path}/$relative');
      await file.parent.create(recursive: true);
      await file.writeAsString(body);
      return file;
    }

    await write('_system/reading/device-a.json', '{"schema":1,"notes":{}}');
    await write('${Vault.indexDonorsPath}/device-a.json', '{"schema":1}');
    final bookkeeping = await NextcloudSync(nextcloudConfig(server)).sync(vault);

    expect(bookkeeping.uploaded, 2, reason: 'both files reached the server');
    expect(bookkeeping.uploadedContent, 0);
    expect(bookkeeping.requiresIndexRefresh, isFalse);

    await write('notes/dropped-in.typ', 'added outside the app');
    final content = await NextcloudSync(nextcloudConfig(server)).sync(vault);

    expect(content.uploadedContent, greaterThan(0));
    expect(content.requiresIndexRefresh, isFalse);

    // The same asymmetry on the way in: a peer's donor and reading file arrive
    // constantly (one per device, rewritten after every scan), and pulling them
    // says nothing about vault content either. The reading file still has to be
    // reloaded — just without dragging a rescan along.
    remote['_system/index/device-b.json'] = RemoteFile(
      bytes: utf8.encode('{"schema":1,"peer":true}'),
      etag: '"peer-donor"',
      modified: DateTime.now().toUtc().add(const Duration(seconds: 1)),
    );
    remote['_system/reading/device-b.json'] = RemoteFile(
      bytes: utf8.encode('{"schema":1,"recent":[]}'),
      etag: '"peer-reading"',
      modified: DateTime.now().toUtc().add(const Duration(seconds: 1)),
    );
    final peer = await NextcloudSync(nextcloudConfig(server)).sync(vault);

    expect(peer.downloaded, 2);
    expect(peer.downloadedContent, 0);
    expect(peer.downloadedReadingState, isTrue);
    expect(peer.requiresIndexRefresh, isFalse);
  });

  test('steady-state second sync writes sync_state.json zero times', () async {
    // Empty remote: the first sync uploads the vault's own starter
    // content (including the real `_system/tylog.typ`, not a stand-in),
    // so nothing conflicts and the second sync is genuinely steady-state.
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_dirty_gate_');
    final storage = CheckpointCountingStorage(dir);
    final vault = Vault.withStorage(storage);
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    await vault.ensureCreated();
    for (var index = 0; index < 20; index++) {
      await vault.storage.writeText(
        'notes/${index.toString().padLeft(2, '0')}.typ',
        'note $index',
      );
    }

    // The root etag persisted by a full run is captured before that run's
    // own uploads, so the run right after bootstrap is still a full run
    // (self-correcting: it settles on an accurate etag since nothing else
    // changes during it). The run after *that* is the one that can shortcut.
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    await NextcloudSync(nextcloudConfig(server)).sync(vault, trigger: 'poll');
    storage.checkpointWrites = 0;

    final result = await NextcloudSync(
      nextcloudConfig(server),
    ).sync(vault, trigger: 'poll');

    expect(result.uploaded, 0);
    expect(result.downloaded, 0);
    expect(result.conflicts, 0);
    expect(storage.checkpointWrites, 0);
  });

  test(
    'no-change shortcut probes the root etag instead of listing the tree',
    () async {
      final remote = <String, RemoteFile>{
        'notes/a.typ': remoteText('note a'),
      };
      final metrics = WebDavMetrics();
      final server = await webDavServer(remote, metrics: metrics);
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_shortcut_noop_',
      );
      final storage = CheckpointCountingStorage(dir);
      final vault = Vault.withStorage(storage);
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      await vault.ensureCreated();
      // Bootstrap, then one settling run so the persisted root etag reflects
      // the bootstrap's own uploads (see comment in the checkpoint test above).
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      await NextcloudSync(nextcloudConfig(server)).sync(vault, trigger: 'poll');

      metrics
        ..depthZeroPropfinds = 0
        ..depthInfinityPropfinds = 0;
      storage.checkpointWrites = 0;

      final result = await NextcloudSync(
        nextcloudConfig(server),
      ).sync(vault, trigger: 'poll');

      expect(metrics.depthZeroPropfinds, 1);
      expect(metrics.depthInfinityPropfinds, 0);
      expect(storage.checkpointWrites, 0);
      expect(result.uploaded, 0);
      expect(result.downloaded, 0);
      expect(result.skipped, 0);
      expect(result.conflicts, 0);
      final events = await traceEvents(vault);
      expect(
        events.map((event) => event['event']),
        contains('no-change-shortcut'),
      );

      // Every terminal event carries a per-stage profile. Without it a pass
      // that takes 22s reports only that it took 22s — the device numbers this
      // work is aimed at were unattributable.
      final shortcut = events.firstWhere(
        (event) => event['event'] == 'no-change-shortcut',
      );
      final profile = shortcut['stageMillis'] as Map<String, Object?>?;
      expect(profile, isNotNull);
      expect(
        profile!.keys,
        isNot(contains(matches(RegExp(r'sync-file \d')))),
        reason: 'per-file stages must collapse into one bucket, not 11k',
      );
    },
  );

  test(
    'no-change shortcut falls through and downloads a remote change',
    () async {
      final remote = <String, RemoteFile>{
        'notes/a.typ': remoteText('note a'),
      };
      final metrics = WebDavMetrics();
      final server = await webDavServer(remote, metrics: metrics);
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_shortcut_remote_change_',
      );
      final vault = Vault(dir);
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      await vault.ensureCreated();
      await NextcloudSync(nextcloudConfig(server), isWindows: false).sync(vault);

      // Simulates another client editing the file directly: the collection
      // etag (derived from current file state) changes along with it, so
      // the probe must catch this without us bumping anything by hand.
      remote['notes/a.typ'] = remoteText('note a v2');
      metrics
        ..depthZeroPropfinds = 0
        ..depthInfinityPropfinds = 0;

      final result = await NextcloudSync(
        nextcloudConfig(server),
        isWindows: false,
      ).sync(vault, trigger: 'poll');

      expect(metrics.depthZeroPropfinds, 1);
      expect(metrics.depthInfinityPropfinds, 0);
      expect(metrics.listedFolders, contains('notes/'));
      expect(result.downloaded, 1);
      expect(await vault.storage.readText('notes/a.typ'), 'note a v2');
    },
  );

  test(
    'no-change shortcut never skips a local edit (data-safety guard)',
    () async {
      final remote = <String, RemoteFile>{
        'notes/a.typ': remoteText('note a'),
      };
      final metrics = WebDavMetrics();
      final server = await webDavServer(remote, metrics: metrics);
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_shortcut_local_change_',
      );
      final vault = Vault(dir);
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      await vault.ensureCreated();
      await NextcloudSync(nextcloudConfig(server), isWindows: false).sync(vault);

      // The remote is untouched (the probe would match) but the local file
      // changed; the shortcut must still fall through to a full run rather
      // than risk skipping a real edit.
      await vault.storage.writeText('notes/a.typ', 'edited locally');
      metrics
        ..depthZeroPropfinds = 0
        ..depthInfinityPropfinds = 0;

      final result = await NextcloudSync(
        nextcloudConfig(server),
        isWindows: false,
      ).sync(vault, trigger: 'resume');

      expect(metrics.depthZeroPropfinds, 1);
      expect(metrics.depthInfinityPropfinds, 0);
      expect(metrics.listedFolders, contains('notes/'));
      expect(result.uploaded, 1);
      expect(utf8.decode(remote['notes/a.typ']!.bytes), 'edited locally');
    },
  );

  test('a no-change run does not trace one decision per file', () async {
    // The `completed` event embeds every decision, so recording "skip /
    // no-change" per path put ~400 KB of JSON in one line on a 2000-note vault —
    // which is how sync_trace.jsonl came to sit at 799 KB on a real device,
    // above its own 512 KB trim threshold, and why the dashboard built a
    // ListTile per note. The counts in the same event carry that information.
    final remote = <String, RemoteFile>{
      '_system/tylog.typ': remoteText('helper'),
      for (var index = 0; index < 25; index++)
        'notes/${index.toString().padLeft(2, '0')}.typ': remoteText(
          'remote $index',
        ),
    };
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_trace_volume_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();

    // First run transfers everything; those decisions are real and kept.
    await NextcloudSync(
      nextcloudConfig(server),
    ).sync(vault, initialMode: InitialSyncMode.downloadRemote);
    await vault.storage.delete('.anthorum/sync_trace.jsonl');

    // Second run changes nothing, so it should decide "skip / no-change"
    // everywhere and record none of it.
    final second = await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(second.skipped, greaterThanOrEqualTo(25));

    final completed = (await traceEvents(
      vault,
    )).firstWhere((event) => event['event'] == 'completed');
    final recorded = (completed['decisions'] as List).cast<Map>();
    // Not "no decisions at all": local-only files (_system, the daily note) are
    // legitimately `remote-missing` under downloadRemote, and that is worth
    // tracing. The invariant is narrower — the noise entry is never recorded.
    expect(
      recorded.where(
        (d) => d['action'] == 'skip' && d['reason'] == 'no-change',
      ),
      isEmpty,
      reason: 'skip/no-change is still being traced per path',
    );
    // ...and the volume is bounded by what actually happened, not by vault size.
    expect(recorded.length, lessThan(second.skipped));
    expect(completed['skipped'], second.skipped);
  });

  test('a downloaded note is marked stale for the scan cache', () async {
    // A peer's edit arriving as a download is the write most likely to collide
    // with the scan cache's mtime+size key: a daily note that changed by a few
    // bytes. The stale set was fed only by the editor, so exactly that write
    // was the one it could not see.
    final remote = <String, RemoteFile>{
      'notes/peer.typ': remoteText('from a peer\n'),
    };
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_dl_stale_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();

    await NextcloudSync(nextcloudConfig(server)).sync(vault);

    expect(await vault.storage.readText('notes/peer.typ'), 'from a peer\n');
    expect(
      vault.staleNotes,
      contains('notes/peer.typ'),
      reason: 'the scan must be told these bytes are new',
    );
  });

  test(
    'a shortcut that falls through reuses its listing and defers the MKCOL',
    () async {
      final remote = <String, RemoteFile>{
        'notes/a.typ': remoteText('note a'),
      };
      final metrics = WebDavMetrics();
      final server = await webDavServer(remote, metrics: metrics);
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_shortcut_reuse_',
      );
      final storage = _ListCountingStorage(dir);
      final vault = Vault.withStorage(storage);
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      await vault.ensureCreated();
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      await NextcloudSync(nextcloudConfig(server)).sync(vault, trigger: 'poll');

      // A clean poll skips the local tree and issues no MKCOL at all.
      metrics.mkcols.clear();
      storage.recursiveLists = 0;
      await NextcloudSync(nextcloudConfig(server)).sync(vault, trigger: 'poll');
      expect(storage.recursiveLists, 0);
      expect(metrics.mkcols, isEmpty, reason: 'root MKCOL always answers 405');

      // A local edit makes the shortcut fall through to the full run, which
      // must reuse the listing the shortcut already took, not walk again.
      await vault.storage.writeText('notes/local.typ', 'local edit');
      metrics.mkcols.clear();
      storage.recursiveLists = 0;
      final result = await NextcloudSync(
        nextcloudConfig(server),
      ).sync(vault, trigger: 'resume');

      expect(result.uploaded, 1);
      expect(storage.recursiveLists, 1);
      expect(metrics.mkcols, isNotEmpty, reason: 'full run still ensures it');
    },
  );

  group('pollIsUnchanged', () {
    Future<
      ({Vault vault, HttpServer server, Map<String, RemoteFile> remote})
    >
    synced() async {
      final remote = <String, RemoteFile>{
        'notes/a.typ': remoteText('note a'),
      };
      final server = await webDavServer(remote);
      final dir = await Directory.systemTemp.createTemp('anthorum_poll_');
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      // Twice: the first run uploads the vault scaffolding, and the etag it
      // saves is the pre-upload one. The second settles into steady state.
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      return (vault: vault, server: server, remote: remote);
    }

    test('skips a poll when the remote root etag is unchanged', () async {
      final s = await synced();

      expect(
        await NextcloudSync(
          nextcloudConfig(s.server),
        ).pollIsUnchanged(s.vault, dirty: false),
        isTrue,
      );
    });

    test('falls through when the remote root etag moved', () async {
      final s = await synced();
      s.remote['notes/b.typ'] = remoteText('note b');

      expect(
        await NextcloudSync(
          nextcloudConfig(s.server),
        ).pollIsUnchanged(s.vault, dirty: false),
        isFalse,
      );
    });

    test('falls through while the editor is dirty', () async {
      final s = await synced();

      expect(
        await NextcloudSync(
          nextcloudConfig(s.server),
        ).pollIsUnchanged(s.vault, dirty: true),
        isFalse,
      );
    });

    test('falls through when a conflict is pending', () async {
      final s = await synced();
      await createSyncConflict(
        s.vault,
        'notes/a.typ',
        localBytes: utf8.encode('local'),
        remoteBytes: utf8.encode('remote'),
      );

      expect(
        await NextcloudSync(
          nextcloudConfig(s.server),
        ).pollIsUnchanged(s.vault, dirty: false),
        isFalse,
      );
    });

    test('falls through when the server is unreachable', () async {
      final s = await synced();
      final config = nextcloudConfig(s.server);
      await s.server.close(force: true);

      expect(
        await NextcloudSync(config).pollIsUnchanged(s.vault, dirty: false),
        isFalse,
      );
    });

    // The deliberate trade: a local-only change is NOT detected by the poll,
    // because verifying it costs a full recursive listing every 25s. Local
    // edits reach the cloud via queueCloudSync, and sync() still runs the
    // local cursor check on every startup, resume and manual run.
    test('does not detect a local-only change (sync() still does)', () async {
      final s = await synced();
      await s.vault.storage.writeText('notes/a.typ', 'edited locally');

      expect(
        await NextcloudSync(
          nextcloudConfig(s.server),
        ).pollIsUnchanged(s.vault, dirty: false),
        isTrue,
      );

      final result = await NextcloudSync(nextcloudConfig(s.server)).sync(s.vault);
      expect(result.uploaded, 1);
    });
    test(
      'fresh background vault scans a headerless daily despite unchanged remote',
      () async {
        final s = await synced();
        const path = 'daily/2026/10/2026-10-08.typ';
        const body = '\\- 08:06 \n';
        await s.vault.storage.writeText(path, body);
        final fresh = Vault.withStorage(s.vault.storage);
        expect(
          await NextcloudSync(
            nextcloudConfig(s.server),
          ).pollIsUnchanged(fresh, dirty: false),
          isFalse,
        );
        final result = await NextcloudSync(
          nextcloudConfig(s.server),
        ).sync(fresh, trigger: 'background');
        expect(result.uploadedContent, 1);
        expect(utf8.decode(s.remote[path]!.bytes), body);
      },
    );
  });
}

class _ListCountingStorage extends LocalVaultStorage {
  _ListCountingStorage(this.root) : super(root);

  final Directory root;

  int recursiveLists = 0;
  final statPaths = <String>[];

  @override
  Future<VaultStorageEntry?> stat(String path) {
    statPaths.add(path);
    return super.stat(path);
  }

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) {
    if (recursive) recursiveLists++;
    return super.list(path: path, recursive: recursive);
  }
}
