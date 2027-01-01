import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/nextcloud_sync/chunked_upload.dart';
import 'package:anthorum/server_steps.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import '../support/temp_dir.dart';
import 'support/webdav_server.dart';

/// Notes at the first write of a page's new cursor whether its step is there.
class _StepsFirstStorage extends LocalVaultStorage {
  _StepsFirstStorage(super.root);

  String? text;
  bool? stepFirst;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (text case final text? when path == '.anthorum/sync_state.json') {
      final hash = '${sha256.convert(utf8.encode(text))}';
      if (utf8.decode(bytes).contains(hash)) {
        stepFirst ??=
            standing(await loadServerSteps(this), 'notes/a.typ')?.hash == hash;
      }
    }
    await super.writeBytes(path, bytes);
  }
}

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

  test('A24 lost push checkpoint recognises the last PUT bytes', () async {
    const path = 'notes/receipt.typ';
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote, omitPutEtag: true);
    final root = await Directory.systemTemp.createTemp('a24-receipt-');
    addTearDown(() => server.close(force: true));
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    await vault.ensureCreated();
    await vault.storage.writeText(path, 'uploaded text');
    await NextcloudSync(nextcloudConfig(server)).sync(vault, pushOnly: true);
    await vault.storage.delete('.anthorum/sync_state.json');
    await vault.storage.writeText(path, 'continued typing');
    final result = await NextcloudSync(
      nextcloudConfig(server),
    ).sync(Vault(root));
    expect(result.conflicts, 0);
    expect(utf8.decode(remote[path]!.bytes), 'continued typing');
  });

  test('sync drops orphan receipts but retains missing cursor paths', () async {
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote);
    final root = await Directory.systemTemp.createTemp(
      'tylog-receipt-cleanup-',
    );
    addTearDown(() => server.close(force: true));
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    await vault.ensureCreated();
    await vault.saveNote('notes/kept.typ', 'kept');
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    await vault.deleteNote('notes/kept.typ');
    await vault.rememberLocalRevision('notes/kept.typ', 'a' * 64);
    await vault.rememberLocalRevision('notes/gone.typ', 'b' * 64);
    await NextcloudSync(nextcloudConfig(server)).sync(vault, pushOnly: true);
    expect(await vault.hasLocalRevision('notes/gone.typ', 'b' * 64), isFalse);
    expect(await vault.hasLocalRevision('notes/kept.typ', 'a' * 64), isTrue);
  });

  group('soak', () {
    test(
      'three devices converge without losing written content',
      () async {
        const seed = 708;
        final random = Random(seed);
        final rounds = Platform.environment['SOAK'] == '1' ? 300 : 30;
        final remote = <String, RemoteFile>{};
        var failAfter = -1;
        var injectedErrors = 0;
        final server = await webDavServer(
          remote,
          serverError: () {
            if (failAfter < 0) return false;
            if (failAfter-- > 0) return false;
            injectedErrors++;
            failAfter = 0; // Fail retries too, until this sync run ends.
            return true;
          },
        );
        addTearDown(() => server.close(force: true));
        final vaults = <Vault>[];
        for (var i = 0; i < 3; i++) {
          final root = await Directory.systemTemp.createTemp('tylog-soak-$i-');
          addTearDown(() => deleteTempDir(root));
          final vault = Vault(root);
          await vault.ensureCreated();
          vaults.add(vault);
          await NextcloudSync(nextcloudConfig(server)).sync(vault);
        }
        final diary = <String>[];
        final written = <String, String>{}; // hash -> stable note identity
        final parents = <String, String?>{};
        final superseded = <String>{};
        final deleted = <String>{};
        final attachmentHashes = <String, String>{};
        String hash(List<int> bytes) => sha256.convert(bytes).toString();
        String identity(String source) =>
            RegExp(r'id: "([^"]+)"').firstMatch(source)!.group(1)!;
        bool ancestor(String older, String newer) {
          for (
            String? cursor = parents[newer];
            cursor != null;
            cursor = parents[cursor]
          ) {
            if (cursor == older) return true;
          }
          return false;
        }

        Future<List<String>> notes(Vault vault) async => [
          for (final entry in await vault.storage.list(recursive: true))
            if (!entry.isDirectory &&
                entry.path.startsWith('notes/') &&
                entry.path.endsWith('.typ'))
              entry.path,
        ]..sort();
        Future<void> write(
          Vault vault,
          String path,
          String id,
          int round,
        ) async {
          final previous = await vault.storage.exists(path)
              ? hash(await vault.storage.readBytes(path))
              : null;
          final bytes = utf8.encode(
            '#show: tylog.note.with(id: "$id", title: "Soak")\nversion $round device ${vaults.indexOf(vault)}\n',
          );
          final current = hash(bytes);
          written[current] = id;
          parents[current] = previous;
          if (previous != null) superseded.add(previous);
          await vault.storage.writeBytes(path, bytes);
          vault.restoreWriteMarkers(path, stale: true, pendingSync: true);
        }

        Future<void> sync(
          int device, {
          bool pushOnly = false,
          bool interrupt = false,
        }) async {
          failAfter = interrupt ? 2 : -1;
          try {
            await NextcloudSync(
              nextcloudConfig(server),
            ).sync(vaults[device], pushOnly: pushOnly);
          } on HttpException {
            if (!interrupt || failAfter != 0) rethrow;
          } on ChunkUploadException catch (error) {
            if (!interrupt || failAfter != 0 || error.statusCode != 500) {
              rethrow;
            }
          } finally {
            failAfter = -1;
          }
        }

        // Ensure the short run also exercises chunked attachments and errors.
        final actions = <int, int>{};
        for (var round = 0; round < rounds; round++) {
          final vault = vaults[random.nextInt(3)];
          final paths = await notes(vault);
          final action = round == 0
              ? 4
              : paths.isEmpty
              ? 0
              : random.nextInt(100) < 2
              ? 4
              : random.nextInt(4);
          actions.update(action, (n) => n + 1, ifAbsent: () => 1);
          final path = paths.isEmpty ? '' : paths[random.nextInt(paths.length)];
          final before = path.isEmpty ? '' : await vault.storage.readText(path);
          diary.add(
            'round=$round device=${vaults.indexOf(vault)} action=$action path=$path $before',
          );
          switch (action) {
            case 0:
              await write(vault, 'notes/n-$round.typ', 'n-$round', round);
            case 1:
              await write(
                vault,
                path,
                identity(await vault.storage.readText(path)),
                round,
              );
            case 2:
              final bytes = await vault.storage.readBytes(path);
              final name = round.isEven
                  ? 'cafe\u0301-$round'
                  : 'Заметка-$round';
              final target = 'notes/$name.typ';
              await vault.storage.writeBytes(target, bytes);
              await vault.deleteNote(path);
              vault.restoreWriteMarkers(target, stale: true, pendingSync: true);
            case 3:
              final id = identity(await vault.storage.readText(path));
              deleted.addAll(
                written.entries.where((e) => e.value == id).map((e) => e.key),
              );
              await vault.deleteNote(path);
            case 4:
              final path = 'assets/attachment-$round.bin';
              final bytes = Uint8List(12 * 1024 * 1024)
                ..fillRange(0, 12 * 1024 * 1024, round % 256);
              attachmentHashes[path] = hash(bytes);
              await vault.storage.writeBytes(path, bytes);
              vault.restoreWriteMarkers(path, stale: true, pendingSync: true);
          }
          for (var device = 0; device < 3; device++) {
            if (round == 0 || random.nextBool()) {
              await sync(
                device,
                pushOnly: random.nextBool(),
                interrupt: round == 0 && device == 1 || random.nextInt(8) == 0,
              );
            }
          }
        }
        final preserved = <String>{};
        var quiet = false;
        for (var pass = 0; pass < 30; pass++) {
          var changes = 0;
          for (var device = 0; device < 3; device++) {
            final vault = vaults[device];
            final result = await NextcloudSync(
              nextcloudConfig(server),
            ).sync(vault);
            changes +=
                result.uploadedContent +
                result.downloadedContent +
                result.renamed +
                result.deletedLocal +
                result.deletedRemote;
            for (final conflict in await loadSyncConflicts(vault)) {
              expect(
                conflict.localExists && conflict.remoteExists,
                isTrue,
                reason:
                    'seed=$seed pass=$pass unexpected delete/rename conflict: ${conflict.path} local=${conflict.localExists} remote=${conflict.remoteExists}\n${diary.join('\n')}',
              );
              final local = await vault.storage.readBytes(
                conflict.localSnapshot!,
              );
              final other = await vault.storage.readBytes(
                conflict.remoteSnapshot!,
              );
              final a = hash(local), b = hash(other);
              expect(written[a], isNotNull);
              expect(written[a], written[b]);
              expect(
                ancestor(a, b) || ancestor(b, a),
                isFalse,
                reason: 'non-concurrent conflict ${conflict.path}',
              );
              // Make the losing branch durable before resolving, then let normal
              // sync distribute it. The conflict snapshots must contain both.
              final copy = 'notes/conflict-$a.typ';
              await vault.storage.writeBytes(copy, local);
              vault.restoreWriteMarkers(copy, stale: true, pendingSync: true);
              preserved.addAll([a, b]);
              try {
                await NextcloudSync(nextcloudConfig(server)).resolveConflict(
                  vault,
                  conflict,
                  SyncConflictResolution.keepRemote,
                );
              } catch (error) {
                fail(
                  '$error path=${conflict.path} recorded=${conflict.remoteEtag} actual=${remote[unorm.nfc(conflict.path)]?.etag} exists=${remote.containsKey(unorm.nfc(conflict.path))}',
                );
              }
              changes++;
            }
          }
          if (changes == 0) {
            quiet = true;
            break;
          }
        }
        expect(quiet, isTrue, reason: 'seed=$seed failed to settle');
        bool userContent(String path) =>
            path.startsWith('notes/') || path.startsWith('assets/');
        final expected = {
          for (final e in remote.entries)
            if (userContent(e.key)) unorm.nfc(e.key): hash(e.value.bytes),
        };
        final present = <String>{};
        for (final vault in vaults) {
          final actual = <String, String>{};
          for (final entry in await vault.storage.list(recursive: true)) {
            if (!entry.isDirectory && userContent(entry.path)) {
              actual[unorm.nfc(entry.path)] = hash(
                await vault.storage.readBytes(entry.path),
              );
            }
          }
          expect(
            actual,
            expected,
            reason: 'seed=$seed device=${vaults.indexOf(vault)}',
          );
          present.addAll(actual.values);
          expect(await loadSyncConflicts(vault), isEmpty);
        }
        for (final value in written.keys) {
          expect(
            present.contains(value) ||
                superseded.contains(value) ||
                deleted.contains(value),
            isTrue,
            reason: 'seed=$seed lost note ${written[value]} hash=$value',
          );
        }
        for (final value in preserved) {
          expect(
            present.contains(value) ||
                superseded.contains(value) ||
                deleted.contains(value),
            isTrue,
          );
        }
        for (final entry in attachmentHashes.entries) {
          expect(expected[entry.key], entry.value);
        }
        expect(actions.keys, containsAll([0, 1, 2, 3, 4]));
        expect(injectedErrors, greaterThan(0));
      },
      tags: ['soak'],
      timeout: const Timeout(Duration(minutes: 10)),
    );
  });

  test(
    'receipts predate both slow hashes and changed upload snapshot reads',
    () async {
      final root = await Directory.systemTemp.createTemp('tylog-read-receipt-');
      final remote = <String, RemoteFile>{};
      final server = await webDavServer(remote);
      addTearDown(() async {
        await server.close(force: true);
        await root.delete(recursive: true);
      });
      final storage = _SlowReceiptStorage(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      await storage.writeText('notes/receipt.typ', 'before');
      storage.changeSnapshot = true;
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      var state =
          jsonDecode(await storage.readText('.anthorum/sync_state.json'))
              as Map;
      expect(
        state['cursors']['notes/receipt.typ']['recordedAt'],
        lessThanOrEqualTo(storage.readStarted!),
      );
      storage.hashStarted = null;
      await NextcloudSync(
        nextcloudConfig(server),
      ).sync(Vault.withStorage(storage), remoteChanged: true);
      state =
          jsonDecode(await storage.readText('.anthorum/sync_state.json'))
              as Map;
      expect(
        state['cursors']['notes/receipt.typ']['recordedAt'],
        lessThanOrEqualTo(storage.hashStarted!),
      );
    },
  );

  test('OS junk is excluded under every syncable tree', () {
    for (final root in ['daily', 'notes', 'assets', '_system']) {
      for (final name in [
        '.DS_Store',
        '._note.typ',
        'Thumbs.db',
        'desktop.ini',
        '.directory',
      ]) {
        expect(isSyncableVaultPath('$root/$name'), isFalse);
        expect(isSyncableVaultPath('$root/$name/note.typ'), isFalse);
      }
      expect(isSyncableVaultPath('$root/note.typ'), isTrue);
    }
  });

  test(
    'setup inspection distinguishes local and remote vault states',
    () async {
      final dir = await Directory.systemTemp.createTemp('anthorum_preflight_');
      final remote = <String, RemoteFile>{};
      final server = await webDavServer(remote);
      final missingServer = await _missingWebDavServer();
      addTearDown(() async {
        await server.close(force: true);
        await missingServer.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      final starter = await vault.todayNote(DateTime(2026, 7, 14));
      await vault.storage.writeText(starter, emptyDailyTemplate(starter)!);

      final pristine = await inspectLocalSync(vault);
      expect(pristine.hasUserContent, isFalse);
      expect(pristine.pristineStarterPaths, [starter]);
      expect(
        (await NextcloudSync(
          nextcloudConfig(missingServer),
        ).inspectRemoteVault()).kind,
        RemoteVaultKind.missing,
      );
      expect(
        (await NextcloudSync(
          nextcloudConfig(server),
        ).inspectRemoteVault()).kind,
        RemoteVaultKind.empty,
      );

      remote['other.txt'] = remoteText('unrelated');
      expect(
        (await NextcloudSync(
          nextcloudConfig(server),
        ).inspectRemoteVault()).kind,
        RemoteVaultKind.nonVault,
      );

      remote
        ..clear()
        ..['_system/tylog.typ'] = remoteText('helper')
        ..['notes/cloud.typ'] = remoteText('cloud note');
      final valid = await NextcloudSync(
        nextcloudConfig(server),
      ).inspectRemoteVault();
      expect(valid.kind, RemoteVaultKind.validVault);
      expect(valid.userFileCount, 1);

      await vault.storage.writeText(starter, 'edited starter');
      expect((await inspectLocalSync(vault)).userFileCount, 1);
    },
  );

  test('checkpoint cadence is time-bound, not per-file', () async {
    // A checkpoint re-encodes every cursor, so a per-N-files trigger scales
    // with vault size squared: on a real 2061-path vault the old `% 10` gate
    // fired 206 times at 38 ms each on a P30 — 2.75 s of blocked isolate and
    // ~110 MB written. With a wall-clock interval the count is bounded by run
    // duration instead, so a bigger vault costs no extra checkpoints.
    //
    // This run transfers 30 files against a local server in well under one
    // interval, so a correct implementation checkpoints mid-loop zero times;
    // the per-file version would have managed three.
    NextcloudSync.checkpointInterval = const Duration(minutes: 5);
    final remote = <String, RemoteFile>{
      '_system/tylog.typ': remoteText('helper'),
      for (var index = 0; index < 30; index++)
        'notes/${index.toString().padLeft(2, '0')}.typ': remoteText(
          'remote $index',
        ),
    };
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_cadence_');
    final storage = CheckpointCountingStorage(dir);
    final vault = Vault.withStorage(storage);
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    await vault.ensureCreated();

    await NextcloudSync(
      nextcloudConfig(server),
    ).sync(vault, initialMode: InitialSyncMode.downloadRemote);

    // The bootstrap marker plus the single post-loop save. Anything more means
    // the per-file gate is back.
    expect(
      storage.checkpointWrites,
      lessThanOrEqualTo(2),
      reason:
          'checkpointing more than twice for 30 files means the cadence '
          'is scaling with file count again',
    );
    // Durability is unaffected: the run still persists every cursor at the end.
    final saved =
        jsonDecode(await vault.storage.readText('.anthorum/sync_state.json'))
            as Map<String, Object?>;
    expect((saved['cursors'] as Map).length, greaterThanOrEqualTo(30));
  });

  for (final here in [true, false]) {
    test('an app closed mid-sync has its steps with its cursors, changed '
        '${here ? 'here' : 'there'}', () async {
      final remote = <String, RemoteFile>{};
      final server = await webDavServer(remote);
      final dir = await Directory.systemTemp.createTemp('steps_first_');
      final storage = _StepsFirstStorage(dir);
      final vault = Vault.withStorage(storage);
      addTearDown(() async {
        await server.close(force: true);
        await deleteTempDir(dir);
      });
      await vault.ensureCreated();
      await vault.saveNote('notes/a.typ', 'First');
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      here
          ? await storage.writeText('notes/a.typ', 'Second')
          : remote['notes/a.typ'] = remoteText('Second');
      vault.restoreWriteMarkers('notes/a.typ', stale: here, pendingSync: here);
      storage.text = 'Second';
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(storage.stepFirst, isTrue);
    });
  }

  test(
    'interrupted initial sync checkpoints and resumes completed files',
    () async {
      final remote = <String, RemoteFile>{
        '_system/tylog.typ': remoteText('helper'),
        for (var index = 0; index < 14; index++)
          'notes/${index.toString().padLeft(2, '0')}.typ': remoteText(
            'remote $index',
          ),
      };
      final gets = <String, int>{};
      final server = await webDavServer(
        remote,
        interruptGetOnce: 'notes/11.typ',
        getCounts: gets,
      );
      // Disable transient retries so the interruption aborts this run and the
      // checkpoint/resume path is what gets exercised.
      NextcloudSync.connectionRetryDelays = const [];
      final changed = <String>[];
      final dir = await Directory.systemTemp.createTemp('anthorum_checkpoint_');
      final storage = CheckpointCountingStorage(dir);
      final vault = Vault.withStorage(storage);
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      await vault.ensureCreated();
      await vault.todayNote(DateTime(2026, 7, 14));

      await expectLater(
        NextcloudSync(
          nextcloudConfig(server),
          onLocalContentChanged: changed.add,
        ).sync(vault, initialMode: InitialSyncMode.downloadRemote),
        throwsA(anything),
      );

      expect(changed, contains('notes/10.typ'));

      final checkpoint =
          jsonDecode(await vault.storage.readText('.anthorum/sync_state.json'))
              as Map<String, Object?>;
      expect(checkpoint['schema'], 2);
      expect(
        checkpoint['remoteKey'],
        isA<String>().having((v) => v.length, 'length', 64),
      );
      expect((checkpoint['cursors'] as Map).length, greaterThanOrEqualTo(10));
      expect(storage.checkpointWrites, greaterThanOrEqualTo(3));

      await NextcloudSync(
        nextcloudConfig(server),
      ).sync(vault, trigger: 'retry');

      expect(gets['notes/00.typ'], 1);
      expect(gets['notes/10.typ'], 1);
      expect(gets['notes/11.typ'], 2);
      expect(await vault.storage.readText('notes/13.typ'), 'remote 13');
    },
  );

  test(
    'resumed bootstrap with many cursor-less files uses the ZIP archive',
    () async {
      final remote = <String, RemoteFile>{
        '_system/tylog.typ': remoteText('helper'),
      };
      final metrics = WebDavMetrics();
      final server = await webDavServer(
        remote,
        serveArchive: true,
        metrics: metrics,
      );
      final dir = await Directory.systemTemp.createTemp('anthorum_resume_zip_');
      final vault = Vault(dir);
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      await vault.ensureCreated();
      await NextcloudSync(
        nextcloudConfig(server),
      ).sync(vault, initialMode: InitialSyncMode.safeMerge);
      final getsAfterBootstrap = metrics.individualGets;

      // The bulk of the vault arrives later (interrupted bootstrap on another
      // run, or another device uploaded) — a plain startup sync should fetch it
      // as one archive instead of a per-file GET crawl.
      for (var index = 0; index < 40; index++) {
        remote['articles/$index.typ'] = remoteText('article $index\n' * 50);
      }
      final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

      expect(result.downloaded, 40);
      expect(metrics.archiveGets, 1);
      expect(metrics.individualGets, getsAfterBootstrap);
      expect(
        await vault.storage.readText('articles/39.typ'),
        'article 39\n' * 50,
      );
    },
  );

  test('legacy state upgrades and a different remote resets cursors', () async {
    final server = await fixedWebDavServer(remoteContent: 'remote note');
    final dir = await Directory.systemTemp.createTemp('anthorum_state_remote_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    final note = File('${dir.path}/daily/2026/07/note.typ');
    await note.parent.create(recursive: true);
    await note.writeAsString('local note');
    await seedCursor(vault, 'daily/2026/07/note.typ', note, '"remote-1"');

    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    final upgraded =
        jsonDecode(await vault.storage.readText('.anthorum/sync_state.json'))
            as Map<String, Object?>;
    expect(upgraded['schema'], 2);
    expect(upgraded['remoteKey'], isA<String>());

    await vault.storage.writeText(
      '.anthorum/sync_state.json',
      jsonEncode({...upgraded, 'remoteKey': 'different-remote'}),
    );
    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(result.conflicts, 1);
  });

  test(
    'a legacy state file is bound to this server on the first pass',
    () async {
      // A file written before `schema`/`remoteKey` existed is accepted, not
      // discarded - that migration is deliberate. But it is unbound: nothing in
      // it says which server its cursors describe. The pass now rewrites it, so
      // the ambiguity lasts one pass rather than until something else changes.
      final server = await fixedWebDavServer(remoteContent: 'remote note');
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_legacy_bind_',
      );
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      final note = File('${dir.path}/daily/2026/07/note.typ');
      await note.parent.create(recursive: true);
      await note.writeAsString('local note');
      await seedCursor(vault, 'daily/2026/07/note.typ', note, '"remote-1"');
      final seeded =
          jsonDecode(await vault.storage.readText('.anthorum/sync_state.json'))
              as Map<String, Object?>;
      expect(seeded['remoteKey'], isNull, reason: 'the legacy shape');

      await NextcloudSync(nextcloudConfig(server)).sync(vault, trigger: 'poll');

      final bound =
          jsonDecode(await vault.storage.readText('.anthorum/sync_state.json'))
              as Map<String, Object?>;
      expect(bound['schema'], 2);
      expect(
        bound['remoteKey'],
        isA<String>(),
        reason: 'the cursors now say which server they describe',
      );
    },
  );

  test('sync excludes operational state and keeps durable v5 roots', () {
    for (final path in [
      '_system/settings/ai.local.json',
      'notes/x.local.json',
      '_system/settings/calendars.local.json',
      '_system/settings/processing.local.json',
    ]) {
      expect(isSyncableVaultPath(path), isFalse);
      expect(isSyncInternalPath(path), isTrue);
    }
    expect(isSyncInternalPath('_index/index.json'), isTrue);
    expect(isSyncInternalPath('_index/search-index.json.gz'), isTrue);
    expect(isSyncInternalPath('.anthorum/settings.json'), isTrue);
    expect(isSyncInternalPath('.anthorum/backups/123/notes/a.typ'), isTrue);
    expect(isSyncableVaultPath('_system/tylog.typ'), isTrue);
    expect(isSyncableVaultPath('_system/jobs/articles/abc.json'), isTrue);
    expect(isSyncableVaultPath('_system/jobs/other/nested/abc.json'), isTrue);
    expect(isSyncInternalPath('_system/jobs/articles/abc.json'), isFalse);
    expect(isSyncableVaultPath('daily/2026/07/a.typ'), isTrue);
    expect(isSyncableVaultPath('notes/a.typ'), isTrue);
    expect(isSyncableVaultPath('journal/a.typ'), isFalse);
    expect(isSyncInternalPath('notes/a.typ.remote-conflict-1'), isTrue);
    expect(isSyncInternalPath('notes/.a.typ.tylog-12345.backup'), isTrue);
    expect(isSyncInternalPath('daily/2026/07/.x.typ.tylog-9.backup'), isTrue);
    expect(isSyncInternalPath('notes/backup-notes.typ'), isFalse);
    expect(
      isSyncInternalPath(
        '_index/index.json.remote-conflict-1.remote-conflict-2',
      ),
      isTrue,
    );
  });

  // A SAF rename collision forks the vault lock into `vault (1).lock`, which
  // nothing can find again — VaultLock looks up `vault.lock` exactly, so it can
  // neither read nor release it. Swept, but matched exactly: a rule like
  // "anything with (n)" would delete real notes.
  test('a forked vault lock is swept, ordinary notes are not', () {
    expect(isForkedVaultLockPath('.anthorum/vault (1).lock'), isTrue);
    expect(isForkedVaultLockPath('.anthorum/vault (12).lock'), isTrue);

    expect(
      isForkedVaultLockPath('.anthorum/vault.lock'),
      isFalse,
      reason: 'the real lock must never be swept',
    );
    expect(
      isForkedVaultLockPath('notes/Report (1).typ'),
      isFalse,
      reason: 'ordinary user content',
    );
    expect(isForkedVaultLockPath('assets/photo (2).jpg'), isFalse);
    expect(
      isForkedVaultLockPath('notes/vault (1).lock'),
      isFalse,
      reason: 'only inside .anthorum/',
    );
    expect(isForkedVaultLockPath('.anthorum/vault ().lock'), isFalse);
  });

  test('sync cursor reads old state and persists content identity', () {
    final old = SyncCursor.fromJson({'localMillis': 1, 'remoteMillis': 2});
    expect(old.localSha256, isNull);
    expect(old.remoteEtag, isNull);

    const current = SyncCursor(
      localMillis: 1,
      remoteMillis: 2,
      localSha256: 'abc',
      remoteEtag: '"etag"',
    );
    expect(current.toJson()['localSha256'], 'abc');
    expect(current.toJson()['remoteEtag'], '"etag"');
  });

  test(
    'corrupt sync state preserves differing local and remote copies',
    () async {
      final server = await fixedWebDavServer(remoteContent: 'remote note');
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_corrupt_state_',
      );
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      final note = File('${dir.path}/daily/2026/07/note.typ');
      await note.parent.create(recursive: true);
      await note.writeAsString('local note');
      await vault.storage.writeText('.anthorum/sync_state.json', '{');

      final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

      expect(result.conflicts, 1);
      expect(await note.readAsString(), 'local note');
      final conflict = (await loadSyncConflicts(vault)).single;
      expect(
        await vault.storage.readText(conflict.remoteSnapshot!),
        'remote note',
      );
      expect(
        (await vault.storage.list(
          path: '.anthorum',
        )).where((file) => file.path.contains('sync_state.corrupt-')).length,
        1,
      );
      expect(
        jsonDecode(await vault.storage.readText('.anthorum/sync_state.json')),
        isA<Map>(),
      );
      expect(
        await vault.storage.exists('.anthorum/sync_state.json.tmp'),
        isFalse,
      );
    },
  );

  test(
    'corrupt sync state repairs identical copies without conflict',
    () async {
      final server = await fixedWebDavServer(remoteContent: 'same note');
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_corrupt_same_',
      );
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      final note = File('${dir.path}/daily/2026/07/note.typ');
      await note.parent.create(recursive: true);
      await note.writeAsString('same note');
      await vault.storage.writeText('.anthorum/sync_state.json', '{');

      final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

      expect(result.conflicts, 0);
      expect(result.repaired, greaterThanOrEqualTo(1));
      expect(
        await note.parent
            .list()
            .where((file) => file.path.contains('.remote-conflict-'))
            .isEmpty,
        isTrue,
      );
    },
  );

  for (final state in {
    'missing schema': '{}',
    'wrong cursors type': '{"cursors":[]}',
    'malformed cursor':
        '{"cursors":{"daily/2026/07/note.typ":{"localMillis":"bad"}}}',
  }.entries) {
    test('invalid sync state (${state.key}) enters recovery', () async {
      final server = await fixedWebDavServer();
      final dir = await Directory.systemTemp.createTemp('anthorum_bad_schema_');
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      await vault.storage.writeText('.anthorum/sync_state.json', state.value);

      await NextcloudSync(nextcloudConfig(server)).sync(vault);

      expect(
        (await vault.storage.list(
          path: '.anthorum',
        )).where((file) => file.path.contains('sync_state.corrupt-')).length,
        1,
      );
      final events = await traceEvents(vault);
      expect(
        events.map((event) => event['event']),
        contains('state-recovered'),
      );
    });
  }

  test(
    'failed recovery replaces corrupt state with a resumable checkpoint',
    () async {
      final broken = await fixedWebDavServer(
        interrupted: true,
        remoteContent: 'remote note',
      );
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_retry_recovery_',
      );
      HttpServer? healthy;
      addTearDown(() async {
        await broken.close(force: true);
        await healthy?.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      final note = File('${dir.path}/daily/2026/07/note.typ');
      await note.parent.create(recursive: true);
      await note.writeAsString('local note');
      await vault.storage.writeText('.anthorum/sync_state.json', '{');

      await expectLater(
        NextcloudSync(nextcloudConfig(broken)).sync(vault),
        throwsA(anything),
      );
      final checkpoint =
          jsonDecode(await vault.storage.readText('.anthorum/sync_state.json'))
              as Map<String, Object?>;
      expect(checkpoint['schema'], 2);
      expect(checkpoint['cursors'], isNotEmpty);
      expect(
        (await vault.storage.list(
          path: '.anthorum',
        )).where((file) => file.path.contains('sync_state.corrupt-')).length,
        1,
      );

      await broken.close(force: true);
      healthy = await fixedWebDavServer(remoteContent: 'remote note');
      final result = await NextcloudSync(nextcloudConfig(healthy)).sync(vault);

      expect(result.conflicts, 1);
      expect(await note.readAsString(), 'local note');
    },
  );

  test('recovery still transfers files that exist on only one side', () async {
    final remote = <String, RemoteFile>{
      'daily/2026/07/remote.typ': RemoteFile(
        bytes: utf8.encode('remote only'),
        etag: '"remote"',
        modified: DateTime.utc(2030),
      ),
    };
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_recovery_sides_',
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    final local = File('${dir.path}/notes/local.typ');
    await local.parent.create(recursive: true);
    await local.writeAsString('local only');
    await vault.storage.writeText('.anthorum/sync_state.json', '{');

    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

    expect(result.uploaded, greaterThan(0));
    expect(result.downloaded, greaterThan(0));
    expect(result.conflicts, 0);
    expect(utf8.decode(remote['notes/local.typ']!.bytes), 'local only');
  });

  test('which sync stage blocks the root isolate', () async {
    // Phase 2.2. Everything measured so far priced sync components in isolation;
    // this runs a whole sync and attributes root-isolate stalls to the stage
    // reported by onProgress, so the decision to move sync onto the worker (which
    // costs the canReplaceLocal predicate and ~30 root-isolate vault writers) is
    // made against evidence rather than a hunch.
    //
    // A local server means no network latency, so what shows up here is purely
    // the work sync does on the calling isolate. Diagnostic: it prints, and
    // asserts only that it measured something.
    const files = 600;
    final remote = <String, RemoteFile>{
      '_system/tylog.typ': remoteText('helper'),
      for (var index = 0; index < files; index++)
        'notes/${index.toString().padLeft(3, '0')}.typ': remoteText(
          'remote note $index ${List.filled(200, 'body').join(' ')}',
        ),
    };
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_sync_stages_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();

    const frame = Duration(milliseconds: 16);
    var stage = 'start';
    final worst = <String, Duration>{};
    final dropped = <String, int>{};
    var last = DateTime.now();
    final ticker = Timer.periodic(frame, (_) {
      final now = DateTime.now();
      final gap = now.difference(last);
      last = now;
      // Attribute to whatever stage was running when the tick came due.
      final key = stage.startsWith('sync-file') ? 'sync-file' : stage;
      if (gap > (worst[key] ?? Duration.zero)) worst[key] = gap;
      final late = gap - frame;
      if (late > Duration.zero) {
        dropped[key] =
            (dropped[key] ?? 0) + late.inMicroseconds ~/ frame.inMicroseconds;
      }
    });

    await NextcloudSync(
      nextcloudConfig(server),
      onProgress: (next, _) => stage = next,
    ).sync(vault, initialMode: InitialSyncMode.downloadRemote);
    ticker.cancel();

    final ranked = worst.keys.toList()
      ..sort((a, b) => worst[b]!.compareTo(worst[a]!));
    // ignore: avoid_print
    print('SYNC-STAGES files=$files (local server, so no network in these)');
    for (final key in ranked) {
      // ignore: avoid_print
      print(
        '  ${key.padRight(22)} worst ${worst[key]!.inMilliseconds}ms  '
        'dropped ${dropped[key] ?? 0}',
      );
    }

    expect(worst, isNotEmpty, reason: 'no stage was ever observed');

    // The finding this test exists to protect. Measured at 150/300/600/1200
    // files, `sync-file` never leaves the 16 ms timer floor and drops zero
    // frames, while `list-remote` grew with entry count (25/35/51 ms) until
    // its PROPFIND parse moved into a compute() isolate. The
    // per-file loop is I/O-bound with an await at every step, so it does not
    // block the calling isolate — which is why moving NextcloudSync onto the
    // worker was dropped: it would buy nothing and cost the canReplaceLocal
    // predicate plus ~30 root-isolate vault writers.
    //
    // If this ever fails, something synchronous was added to the per-file path
    // and that conclusion needs revisiting.
    // A shared CI runner drops a few frames of its own (3 seen on
    // 2026-12-03 with no sync change); added blocking work drops far more.
    expect(
      dropped['sync-file'] ?? 0,
      lessThanOrEqualTo(Platform.environment.containsKey('CI') ? 6 : 2),
      reason:
          'the per-file loop is dropping frames — it used not to, so '
          'blocking work has been added to it',
    );
  });

  test('sync trace is bounded and never blocks synchronization', () async {
    final server = await fixedWebDavServer(remoteContent: 'remote note');
    final dir = await Directory.systemTemp.createTemp('anthorum_trace_limit_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    final oldLine = '${jsonEncode({'old': List.filled(1024, 'x').join()})}\n';
    await vault.storage.writeText(
      '.anthorum/sync_trace.jsonl',
      List.filled(600, oldLine).join(),
    );

    await NextcloudSync(nextcloudConfig(server)).sync(vault);

    expect(
      (await vault.storage.stat('.anthorum/sync_trace.jsonl'))!.size,
      lessThan(512 * 1024),
    );
    for (final line in (await vault.storage.readText(
      '.anthorum/sync_trace.jsonl',
    )).split('\n')) {
      if (line.isEmpty) continue;
      expect(jsonDecode(line), isA<Map>());
    }

    await vault.storage.delete('.anthorum/sync_trace.jsonl');
    await vault.storage.createDirectory('.anthorum/sync_trace.jsonl');
    final retry = await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(retry.remoteCount, 1);
  });

  test('sync does not depend on a local index cache', () async {
    final server = await fixedWebDavServer(remoteContent: 'remote note');
    final dir = await Directory.systemTemp.createTemp('anthorum_no_index_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    final vault = Vault(dir);
    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

    expect(result.downloaded, 1);
    expect(
      await File('${dir.path}/daily/2026/07/note.typ').readAsString(),
      'remote note',
    );
  });

  test('unchanged files are not re-hashed on the next sync', () async {
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_fastpath_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final storage = _HashCountingStorage(dir);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/a.typ', 'note a');
    await vault.storage.writeText('notes/b.typ', 'note b');
    await NextcloudSync(nextcloudConfig(server)).sync(vault);

    storage.hashCalls = 0;
    final second = await NextcloudSync(nextcloudConfig(server)).sync(vault);

    expect(second.uploaded, 0);
    expect(second.downloaded, 0);
    expect(second.conflicts, 0);
    expect(storage.hashCalls, 0);
  });

  test('a pruned index donor is refetched, not turned into a conflict', () async {
    // Index donors are the one regenerable cache inside the sync allowlist,
    // and the two halves of the mechanism disagree by design: pruneUnusable
    // deletes a donor this build cannot read, and sync cannot tell that from a
    // user deleting a file. On the P30 at 15:47 a schema bump crossed with the
    // desktop republishing and produced a conflict over a cache file.
    const donor = '_system/index/cli-7e1afd3ac405.json';
    final remote = <String, RemoteFile>{donor: remoteText('{"schema":4}')};
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_donor_prune_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText(donor, '{"schema":4}');
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(await loadSyncConflicts(vault), isEmpty);

    // The desktop republishes while this device prunes its unusable copy.
    remote[donor] = remoteText('{"schema":4,"republished":true}');
    await vault.storage.delete(donor);

    final result = await NextcloudSync(
      nextcloudConfig(server),
    ).sync(vault, trigger: 'poll');

    expect(result.conflicts, 0, reason: 'a cache file is never a conflict');
    expect((await loadSyncConflicts(vault)).map((c) => c.path), isEmpty);
    expect(await vault.storage.readText(donor), contains('republished'));
  });

  test('a safe merge with the same server keeps its cursors', () async {
    // Sign in again to the same server and folder (the Mac lost its password
    // at every restart): the copy is already in step, so the merge must not
    // fetch the vault again.
    final dir = await Directory.systemTemp.createTemp('anthorum_reconnect_');
    final vault = Vault(dir);
    await vault.ensureCreated();
    final remote = <String, RemoteFile>{
      '_system/tylog.typ': remoteBytes(
        await vault.storage.readBytes('_system/tylog.typ'),
      ),
      for (var index = 0; index < 40; index++)
        'articles/$index.typ': remoteText('article $index\n' * 50),
    };
    final metrics = WebDavMetrics();
    final getCounts = <String, int>{};
    final server = await webDavServer(
      remote,
      serveArchive: true,
      metrics: metrics,
      getCounts: getCounts,
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    final archives = metrics.archiveGets;
    final gets = metrics.individualGets;
    final before = {...getCounts};

    final result = await NextcloudSync(
      nextcloudConfig(server),
    ).sync(vault, initialMode: InitialSyncMode.safeMerge);

    expect(result.conflicts, 0);
    expect(result.downloaded, 0);
    expect(metrics.archiveGets, archives, reason: 'no whole-vault archive');
    expect(
      metrics.individualGets,
      gets,
      reason: 'no per-file download: $before -> $getCounts',
    );
  });
}

class _SlowReceiptStorage extends LocalVaultStorage {
  _SlowReceiptStorage(super.root);
  bool changeSnapshot = false;
  int? hashStarted;
  int? readStarted;
  @override
  Future<String> hash(String path) async {
    if (path == 'notes/receipt.typ') {
      hashStarted = DateTime.now().millisecondsSinceEpoch;
      final hash = await super.hash(path);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      return hash;
    }
    return super.hash(path);
  }

  @override
  Future<Uint8List> readBytes(String path) async {
    if (path == 'notes/receipt.typ') {
      readStarted = DateTime.now().millisecondsSinceEpoch;
      if (changeSnapshot) {
        changeSnapshot = false;
        await super.writeText(path, 'after!');
      }
      final bytes = await super.readBytes(path);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      return bytes;
    }
    return super.readBytes(path);
  }
}

class _HashCountingStorage extends LocalVaultStorage {
  _HashCountingStorage(super.root);

  int hashCalls = 0;

  @override
  Future<String> hash(String path) {
    hashCalls++;
    return super.hash(path);
  }
}

Future<HttpServer> _missingWebDavServer() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    request.response.statusCode = HttpStatus.notFound;
    await request.response.close();
  });
  return server;
}
