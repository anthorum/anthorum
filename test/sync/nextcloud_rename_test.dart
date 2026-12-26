import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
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

  for (final changeMtime in [false, true]) {
    test(
      'moved copy sync transfers nothing (changed mtime: $changeMtime)',
      () async {
        final remote = <String, RemoteFile>{};
        final uploads = <Map<String, Object?>>[];
        final server = await webDavServer(remote, uploads: uploads);
        final base = await Directory.systemTemp.createTemp('moved-sync-');
        addTearDown(() => server.close(force: true));
        addTearDown(() => deleteTempDir(base));
        final original = Vault(Directory('${base.path}/source'));
        await original.ensureCreated();
        await original.saveNote('notes/kept.typ', 'unchanged bytes');
        await NextcloudSync(nextcloudConfig(server)).sync(original);
        await NextcloudSync(nextcloudConfig(server)).sync(original);
        final moved = Vault(Directory('${base.path}/moved'));
        await copyVaultStorage(original.storage, moved.storage);
        await verifyMatchingVaultStorage(original.storage, moved.storage);
        if (changeMtime) {
          for (final item in await moved.storage.list(recursive: true)) {
            if (!item.isDirectory && !item.path.startsWith('.anthorum/')) {
              await File(
                '${base.path}/moved/${item.path}',
              ).setLastModified(DateTime.now().add(const Duration(minutes: 5)));
            }
          }
        }
        uploads.clear();
        final result = await NextcloudSync(nextcloudConfig(server)).sync(moved);
        expect(result.uploaded, 0);
        expect(result.downloaded, 0);
        expect(uploads, isEmpty);
        expect(result.conflicts, 0);
      },
    );
  }

  test(
    'local rename uses one conditional MOVE without retransferring',
    () async {
      final remote = <String, RemoteFile>{};
      final metrics = WebDavMetrics();
      final server = await webDavServer(
        remote,
        includeChecksums: true,
        metrics: metrics,
      );
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_local_rename_',
      );
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      await vault.storage.writeText('notes/old.typ', 'same note');
      await NextcloudSync(nextcloudConfig(server)).sync(vault);

      final bytes = await vault.storage.readBytes('notes/old.typ');
      await vault.storage.writeBytes('notes/new.typ', bytes);
      await vault.storage.delete('notes/old.typ');
      metrics
        ..moves = 0
        ..puts = 0
        ..individualGets = 0;

      final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

      expect(result.renamed, 1);
      expect(result.requiresIndexRefresh, isFalse);
      expect(metrics.moves, 1);
      expect(metrics.puts, 0);
      expect(metrics.individualGets, 0);
      expect(remote, isNot(contains('notes/old.typ')));
      expect(utf8.decode(remote['notes/new.typ']!.bytes), 'same note');
    },
  );

  for (final insensitive in [false, true]) {
    test('NFD local path and NFC remote path are unchanged '
        '(normalization insensitive: $insensitive)', () async {
      const nfd = 'notes/и\u0306.typ';
      final nfc = unorm.nfc(nfd);
      final storage = UnicodeStorage(insensitive: insensitive);
      final vault = Vault.withStorage(storage);
      final remote = <String, RemoteFile>{};
      final metrics = WebDavMetrics();
      final server = await webDavServer(
        remote,
        includeChecksums: true,
        metrics: metrics,
      );
      addTearDown(() => server.close(force: true));
      await vault.ensureCreated();
      await storage.writeText(nfd, 'same note');
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      // Nextcloud canonicalizes the uploaded name; legacy clients persisted NFD.
      final uploaded = remote.remove(nfd) ?? remote.remove(nfc)!;
      remote[nfc] = uploaded;
      final state =
          jsonDecode(await storage.readText('.anthorum/sync_state.json'))
              as Map<String, dynamic>;
      final cursors = state['cursors'] as Map<String, dynamic>;
      cursors[nfd] = cursors.remove(nfc) ?? cursors[nfd];
      if (nfd != nfc) cursors.remove(nfc);
      await storage.writeText('.anthorum/sync_state.json', jsonEncode(state));
      storage.deleted.clear();
      final puts = metrics.puts;
      final gets = metrics.individualGets;
      final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(result.renamed, 0);
      expect(result.uploaded, 0);
      expect(result.downloaded, 0);
      expect(result.deletedLocal, 0);
      expect(result.deletedRemote, 0);
      expect(storage.deleted, isEmpty);
      expect(metrics.puts, puts);
      expect(metrics.individualGets, gets);
      expect(await storage.readText(nfd), 'same note');
      expect(storage.files.keys.where((p) => unorm.nfc(p) == nfc), [nfd]);
      final saved =
          jsonDecode(await storage.readText('.anthorum/sync_state.json'))
              as Map<String, dynamic>;
      expect(saved['cursors'], contains(nfc));
      expect(saved['cursors'], isNot(contains(nfd)));

      // A later remote edit must update the actual NFD file in place.
      remote[nfc] = remoteText('same note plus remote edit');
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(await storage.readText(nfd), 'same note plus remote edit');
      expect(storage.files.keys.where((p) => unorm.nfc(p) == nfc), [nfd]);
      expect(storage.deleted, isEmpty);

      // A genuinely different NFC name must still migrate content and cursor.
      const renamed = 'notes/renamed.typ';
      remote[renamed] = remote.remove(nfc)!;
      final rename = await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(rename.renamed, 1);
      expect(rename.requiresIndexRefresh, isTrue);
      expect(await storage.exists(nfd), isFalse);
      expect(await storage.readText(renamed), 'same note plus remote edit');
      expect(storage.deleted, [nfd]);
    });
  }

  test('remote rename uses checksum and migrates the local cursor', () async {
    final remote = <String, RemoteFile>{};
    final metrics = WebDavMetrics();
    final server = await webDavServer(
      remote,
      includeChecksums: true,
      metrics: metrics,
    );
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_remote_rename_',
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/old.typ', 'same note');
    await NextcloudSync(nextcloudConfig(server)).sync(vault);

    remote['notes/new.typ'] = remote.remove('notes/old.typ')!;
    metrics.individualGets = 0;
    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

    expect(result.renamed, 1);
    expect(metrics.individualGets, 0);
    expect(await vault.storage.exists('notes/old.typ'), isFalse);
    expect(await vault.storage.readText('notes/new.typ'), 'same note');
    final state =
        jsonDecode(await vault.storage.readText('.anthorum/sync_state.json'))
            as Map<String, Object?>;
    final cursors = state['cursors']! as Map<String, dynamic>;
    expect(cursors, contains('notes/new.typ'));
    expect(cursors, isNot(contains('notes/old.typ')));
  });

  test('both sides already renamed is completed idempotently', () async {
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote, includeChecksums: true);
    final dir = await Directory.systemTemp.createTemp('anthorum_both_rename_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/old.typ', 'same note');
    await NextcloudSync(nextcloudConfig(server)).sync(vault);

    await vault.storage.writeBytes(
      'notes/new.typ',
      await vault.storage.readBytes('notes/old.typ'),
    );
    await vault.storage.delete('notes/old.typ');
    remote['notes/new.typ'] = remote.remove('notes/old.typ')!;

    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(result.renamed, 1);
    expect(await vault.storage.exists('notes/old.typ'), isFalse);
    expect(await vault.storage.readText('notes/new.typ'), 'same note');
  });

  test('ambiguous identical renames are not inferred', () async {
    final remote = <String, RemoteFile>{};
    final metrics = WebDavMetrics();
    final server = await webDavServer(remote, metrics: metrics);
    final dir = await Directory.systemTemp.createTemp('anthorum_ambiguous_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    for (final path in const ['notes/a.typ', 'notes/b.typ']) {
      await vault.storage.writeText(path, 'duplicate');
    }
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    for (final pair in const [
      ('notes/a.typ', 'notes/c.typ'),
      ('notes/b.typ', 'notes/d.typ'),
    ]) {
      await vault.storage.writeBytes(
        pair.$2,
        await vault.storage.readBytes(pair.$1),
      );
      await vault.storage.delete(pair.$1);
    }
    metrics.moves = 0;

    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(result.renamed, 0);
    expect(result.conflicts, 2);
    expect(metrics.moves, 0);
    for (final path in const ['notes/a.typ', 'notes/b.typ']) {
      expect(remote, contains(path));
    }
    for (final path in const ['notes/c.typ', 'notes/d.typ']) {
      expect(remote, contains(path));
    }
  });

  test('a copy is uploaded and is not treated as a rename', () async {
    final remote = <String, RemoteFile>{};
    final metrics = WebDavMetrics();
    final server = await webDavServer(remote, metrics: metrics);
    final dir = await Directory.systemTemp.createTemp('anthorum_copy_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/original.typ', 'same note');
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    await vault.storage.writeBytes(
      'notes/copy.typ',
      await vault.storage.readBytes('notes/original.typ'),
    );
    metrics
      ..moves = 0
      ..puts = 0;

    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(result.renamed, 0);
    expect(metrics.moves, 0);
    expect(metrics.puts, 1);
    expect(remote, contains('notes/original.typ'));
    expect(remote, contains('notes/copy.typ'));
  });

  test('rename plus edit preserves both versions without MOVE', () async {
    final remote = <String, RemoteFile>{};
    final metrics = WebDavMetrics();
    final server = await webDavServer(remote, metrics: metrics);
    final dir = await Directory.systemTemp.createTemp('anthorum_rename_edit_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/old.typ', 'old body');
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    await vault.storage.delete('notes/old.typ');
    await vault.storage.writeText('notes/new.typ', 'edited body');
    metrics
      ..moves = 0
      ..puts = 0;

    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(result.renamed, 0);
    expect(result.conflicts, 1);
    expect(metrics.moves, 0);
    expect(metrics.puts, 1);
    expect(utf8.decode(remote['notes/old.typ']!.bytes), 'old body');
    expect(utf8.decode(remote['notes/new.typ']!.bytes), 'edited body');
  });

  test('a conditional MOVE race preserves both sides for Retry', () async {
    final remote = <String, RemoteFile>{};
    final metrics = WebDavMetrics();
    final server = await webDavServer(
      remote,
      rejectMove: true,
      metrics: metrics,
    );
    final dir = await Directory.systemTemp.createTemp('anthorum_move_race_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/old.typ', 'same note');
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    await vault.storage.writeBytes(
      'notes/new.typ',
      await vault.storage.readBytes('notes/old.typ'),
    );
    await vault.storage.delete('notes/old.typ');

    await expectLater(
      NextcloudSync(nextcloudConfig(server)).sync(vault),
      throwsA(anything),
    );
    expect(metrics.moves, 1);
    expect(remote, contains('notes/old.typ'));
    expect(remote, isNot(contains('notes/new.typ')));
    expect(await vault.storage.readText('notes/new.typ'), 'same note');
  });
}
