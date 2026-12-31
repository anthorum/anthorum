import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/sync_review.dart';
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

  test(
    'a line the other device deleted stays deleted when both sides changed',
    () async {
      // 2026-12-12: the line merge used to keep every line of both copies,
      // so a line one device deleted came back from the other. The text both
      // sides last agreed on is kept with this device's receipts and is the
      // base of a three-way merge.
      const path = 'notes/shared.typ';
      String source(String body) =>
          '#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(id: "shared", title: "Shared")\n$body';
      final remote = <String, RemoteFile>{};
      final server = await webDavServer(remote);
      final root = await Directory.systemTemp.createTemp('merge-base-');
      addTearDown(() => server.close(force: true));
      addTearDown(() => deleteTempDir(root));
      final vault = Vault(root);
      await vault.ensureCreated();
      await vault.saveNote(path, source('- one\n- gone\n- two'));
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      await NextcloudSync(nextcloudConfig(server)).sync(vault);

      // The other device deleted "- gone" and added a line at the end.
      remote[path] = RemoteFile(
        bytes: utf8.encode(source('- one\n- two\n- peer line')),
        etag: '"peer-note"',
        modified: DateTime.now().toUtc(),
      );
      await vault.saveNote(path, source('- local line\n- one\n- gone\n- two'));
      final result = await NextcloudSync(
        nextcloudConfig(server),
      ).sync(Vault(root));

      final merged = source('- local line\n- one\n- two\n- peer line');
      expect(await vault.storage.readText(path), merged);
      expect(utf8.decode(remote[path]!.bytes), merged);
      expect(result.conflicts, 0);
    },
  );

  test(
    'a pending delete conflict clears when both live sides disappear',
    () async {
      const path = 'notes/deleted.typ';
      final remote = <String, RemoteFile>{path: remoteText('original')};
      final server = await webDavServer(remote);
      addTearDown(() => server.close(force: true));
      final root = await Directory.systemTemp.createTemp('tylog-both-deleted-');
      addTearDown(() => deleteTempDir(root));
      final vault = Vault(root);
      await vault.ensureCreated();
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      await vault.deleteNote(path);
      remote[path] = remoteText('peer edit');
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      final conflict = (await loadSyncConflicts(vault)).single;
      expect(conflict.localExists, isFalse);
      expect(conflict.remoteExists, isTrue);
      remote.remove(path);
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(await loadSyncConflicts(vault), isEmpty);
      expect(await vault.storage.exists(path), isFalse);
      expect(await vault.storage.list(path: '.anthorum/conflicts'), isEmpty);
    },
  );

  test(
    'on Windows a remote name Windows cannot store is skipped, never deleted remotely',
    () async {
      const unstoreablePath = 'notes/a: b.typ';
      final remote = <String, RemoteFile>{
        '_system/tylog.typ': remoteText('helper'),
        unstoreablePath: remoteText('unstoreable note'),
        'notes/ok.typ': remoteText('ok note'),
      };
      final deleteRequests = <String>[];
      final server = await webDavServer(
        remote,
        intercept: (request, path) {
          if (request.method == 'DELETE') deleteRequests.add(path);
          return false;
        },
      );
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_windows_name_',
      );
      final vault = Vault(dir);
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      await vault.ensureCreated();

      final firstResult = await NextcloudSync(
        nextcloudConfig(server),
        isWindows: true,
      ).sync(vault, initialMode: InitialSyncMode.downloadRemote);

      expect(await vault.storage.exists('notes/ok.typ'), isTrue);
      expect(await vault.storage.exists(unstoreablePath), isFalse);
      expect(firstResult.skippedPaths, [unstoreablePath]);

      deleteRequests.clear();
      final secondResult = await NextcloudSync(
        nextcloudConfig(server),
        isWindows: true,
      ).sync(vault);

      expect(deleteRequests, isNot(contains(unstoreablePath)));
      expect(remote, contains(unstoreablePath));
      expect(secondResult.skippedPaths, [unstoreablePath]);
    },
  );

  // 2026-08-19: 110 junk notes deleted on the Mac resurrected from the phone.
  // The cursor proved the phone had synced those exact bytes (etag recorded,
  // local unchanged), yet "local exists, remote missing" always re-uploaded —
  // and the PUT into the deleted parent collection 404-failed the whole run.
  test(
    'a remote deletion of an unchanged file is honored, not resurrected',
    () async {
      final remote = <String, RemoteFile>{
        'notes/junk.typ': RemoteFile(
          bytes: utf8.encode('= Junk note'),
          etag: '"junk-v1"',
          modified: DateTime.now().toUtc(),
        ),
      };
      final server = await webDavServer(remote);
      final dir = await Directory.systemTemp.createTemp('anthorum_remotedel_');
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();

      final first = await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(first.downloaded, greaterThan(0));
      expect(File('${dir.path}/notes/junk.typ').existsSync(), isTrue);

      // Another device deletes the note on the server.
      remote.remove('notes/junk.typ');

      final second = await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(
        File('${dir.path}/notes/junk.typ').existsSync(),
        isFalse,
        reason: 'the remote deletion must propagate, not resurrect',
      );
      expect(second.deletedLocal, 1);
      expect(
        remote.containsKey('notes/junk.typ'),
        isFalse,
        reason: 'nothing may re-upload the deleted note',
      );

      // Steady state afterwards: the cursor is gone, nothing oscillates.
      final third = await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(third.deletedLocal, 0);
      expect(third.uploaded, 0);
      expect(remote.containsKey('notes/junk.typ'), isFalse);
    },
  );

  test('a mass remote wipe is restored, never mirrored locally', () async {
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_remotewipe_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    for (var i = 0; i < 4; i++) {
      final file = File('${dir.path}/notes/note$i.typ');
      await file.parent.create(recursive: true);
      await file.writeAsString('= Note $i');
    }
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    // Settling run: the persisted root etag is captured before the first
    // run's own uploads, and a stale pre-upload etag would let the no-change
    // shortcut skip the recovery run below.
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(remote.keys.where((p) => p.startsWith('notes/')).length, 4);

    // Server-side catastrophe: everything vanishes from the listing. The
    // deletion cursor rule must not turn that into a local wipe.
    remote.clear();

    final recovery = await NextcloudSync(
      nextcloudConfig(server),
    ).sync(vault, trigger: 'poll');
    expect(recovery.deletedLocal, 0);
    for (var i = 0; i < 4; i++) {
      expect(
        File('${dir.path}/notes/note$i.typ').existsSync(),
        isTrue,
        reason: 'a mass remote wipe must restore, not mirror',
      );
    }
    expect(remote.keys.where((p) => p.startsWith('notes/')).length, 4);
  });

  test('local deletion removes an unchanged remote file', () async {
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_delete_remote_',
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/delete.typ', 'delete me');
    await NextcloudSync(nextcloudConfig(server)).sync(vault);

    await vault.storage.delete('notes/delete.typ');
    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

    expect(result.deletedRemote, 1);
    expect(remote.containsKey('notes/delete.typ'), isFalse);
  });

  test('empty local vault listing cannot wipe remote files', () async {
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_empty_local_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/keep.typ', 'keep remote');
    await NextcloudSync(nextcloudConfig(server)).sync(vault);

    for (final path in const [
      'daily',
      'notes',
      'projects',
      'articles',
      'assets',
      'outputs',
      '_system',
    ]) {
      final root = Directory('${dir.path}/$path');
      if (await root.exists()) await root.delete(recursive: true);
    }

    await expectLater(
      NextcloudSync(nextcloudConfig(server)).sync(vault),
      throwsStateError,
    );
    expect(utf8.decode(remote['notes/keep.typ']!.bytes), 'keep remote');
  });

  test('mass local disappearance does not wipe remote files', () async {
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_mass_delete_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    for (var i = 0; i < 20; i++) {
      await vault.storage.writeText('notes/note$i.typ', 'note $i');
    }
    await NextcloudSync(nextcloudConfig(server)).sync(vault);

    // Simulates a flaky listing (or accidental bulk removal): most files gone
    // locally while the remote is unchanged.
    for (var i = 0; i < 15; i++) {
      await vault.storage.delete('notes/note$i.typ');
    }

    await expectLater(
      NextcloudSync(nextcloudConfig(server)).sync(vault),
      throwsA(isA<SyncNeedsReview>()),
    );
    for (var i = 0; i < 20; i++) {
      expect(remote.containsKey('notes/note$i.typ'), isTrue);
    }
  });

  // Changed 2026-08-19: this used to assert the opposite ("remote absence
  // restores the authoritative local file"), which is how 110 junk notes
  // deleted on the Mac resurrected from the phone. With a cursor proving the
  // server had this exact content, absence is a deletion and propagates;
  // without one (a file never synced), restore still wins.
  test(
    'remote absence deletes a cursor-tracked file but restores an untracked one',
    () async {
      final remote = <String, RemoteFile>{};
      final server = await webDavServer(remote);
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_delete_local_',
      );
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      await vault.storage.writeText('notes/delete.typ', 'delete me');
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      // Settling run so the persisted root etag reflects the uploads above.
      await NextcloudSync(nextcloudConfig(server)).sync(vault);

      remote.remove('notes/delete.typ');
      // A file the server never saw: no cursor, so absence means "new local".
      await vault.storage.writeText('notes/fresh.typ', 'never synced');
      final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

      expect(result.deletedLocal, 1);
      expect(
        await vault.storage.exists('notes/delete.typ'),
        isFalse,
        reason: 'cursor-tracked + unchanged + remote gone = remote deletion',
      );
      expect(remote.containsKey('notes/delete.typ'), isFalse);
      expect(
        utf8.decode(remote['notes/fresh.typ']!.bytes),
        'never synced',
        reason: 'an untracked local file is still uploaded, not deleted',
      );
    },
  );

  test('delete versus edit creates a structured conflict', () async {
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_delete_conflict_',
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/delete.typ', 'original');
    await NextcloudSync(nextcloudConfig(server)).sync(vault);

    await vault.storage.delete('notes/delete.typ');
    remote['notes/delete.typ'] = RemoteFile(
      bytes: utf8.encode('remote edit'),
      etag: '"remote-edit"',
      modified: DateTime.now().toUtc(),
    );
    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);
    final conflict = (await loadSyncConflicts(
      vault,
    )).singleWhere((item) => item.path == 'notes/delete.typ');

    expect(result.conflicts, 1);
    expect(conflict.localExists, isFalse);
    expect(conflict.remoteExists, isTrue);
    expect(
      await vault.storage.readText(conflict.remoteSnapshot!),
      'remote edit',
    );
  });

  test('HTTP 412 during remote deletion becomes a conflict', () async {
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote, rejectDelete: true);
    final dir = await Directory.systemTemp.createTemp('anthorum_delete_412_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/delete.typ', 'original');
    await NextcloudSync(nextcloudConfig(server)).sync(vault);

    await vault.storage.delete('notes/delete.typ');
    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

    expect(result.conflicts, 1);
    expect(
      (await loadSyncConflicts(
        vault,
      )).any((item) => item.path == 'notes/delete.typ'),
      isTrue,
    );
  });

  test('an absent donor is refetched, never deleted from the server', () async {
    // The P30 did exactly this: its prune dropped an unusable local replica,
    // and the next sync read the absence as a user deletion and removed the
    // desktop's freshly published donor from Nextcloud - the one file the
    // whole fleet was waiting on.
    const donor = '_system/index/cli-7e1afd3ac405.json';
    final remote = <String, RemoteFile>{
      donor: remoteText('{"schema":4,"from":"desktop"}'),
    };
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_donor_del_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText(donor, '{"schema":4,"from":"desktop"}');
    await NextcloudSync(nextcloudConfig(server)).sync(vault);

    // The prune drops the local replica. The remote is untouched.
    await vault.storage.delete(donor);
    final result = await NextcloudSync(
      nextcloudConfig(server),
    ).sync(vault, trigger: 'resume');

    expect(result.deletedRemote, 0, reason: 'a peer\'s donor is not ours');
    expect(remote.containsKey(donor), isTrue);
    expect(await vault.storage.readText(donor), contains('desktop'));
  });

  test(
    'a conflict whose remote was deleted becomes resolvable instead of stuck',
    () async {
      // Proven on the A24 with `articles/coqui.ai - Site not found GitHub
      // Pages.typ`: recorded with remoteExists: true, then deleted
      // server-side. resolveConflict compared the record against a missing
      // remote and threw 'Nextcloud changed again' on every attempt, while
      // the only code that could repair the record ran solely when the remote
      // still existed. It gated auto-sync indefinitely; the only escape was
      // deleting the record by hand over adb.
      final remote = <String, RemoteFile>{
        'notes/gone.typ': RemoteFile(
          bytes: utf8.encode('remote note'),
          etag: '"remote"',
          modified: DateTime.now().toUtc(),
        ),
      };
      final server = await webDavServer(remote);
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_gone_remote_',
      );
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      await vault.storage.writeText('notes/gone.typ', 'local text');
      await createSyncConflict(
        vault,
        'notes/gone.typ',
        localBytes: utf8.encode('local text'),
        remoteBytes: utf8.encode('remote note'),
      );
      expect((await loadSyncConflicts(vault)).single.remoteExists, isTrue);

      // The remote disappears after the record was written.
      remote.remove('notes/gone.typ');
      await NextcloudSync(nextcloudConfig(server)).sync(vault, trigger: 'poll');

      final repaired = (await loadSyncConflicts(vault)).single;
      expect(
        repaired.remoteExists,
        isFalse,
        reason: 'the record must catch up with the deletion',
      );
      expect(
        repaired.remoteSnapshot,
        isNotNull,
        reason: 'the last known remote content is still restorable',
      );

      // And it now resolves rather than throwing.
      await NextcloudSync(
        nextcloudConfig(server),
      ).resolveConflict(vault, repaired, SyncConflictResolution.keepLocal);
      expect(await loadSyncConflicts(vault), isEmpty);
      expect(await vault.storage.readText('notes/gone.typ'), 'local text');
    },
  );

  test('loadSyncConflicts deletes records for excluded sync paths', () async {
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_excluded_conflicts_',
    );
    addTearDown(() => deleteTempDir(dir));
    final vault = Vault(dir);
    await vault.ensureCreated();

    const excluded = [
      'notes/.DS_Store',
      'assets/nested/._photo.jpg',
      '_system/Thumbs.db',
      'daily/desktop.ini/note.typ',
      'projects/.directory',
      'journal/note.typ',
    ];
    for (final path in [...excluded, 'notes/real.typ']) {
      await vault.storage.writeText(path, 'local content');
      await createSyncConflict(
        vault,
        path,
        localBytes: utf8.encode('local content'),
        remoteBytes: utf8.encode('remote content'),
      );
    }
    final records = (await vault.storage.list(
      path: '.anthorum/conflicts',
    )).where((entry) => entry.path.endsWith('.json')).toList();
    expect(records, hasLength(excluded.length + 1));

    final conflicts = await loadSyncConflicts(vault);

    expect(conflicts.map((conflict) => conflict.path), ['notes/real.typ']);
    for (final entry in records) {
      expect(
        await vault.storage.exists(entry.path),
        entry.path == conflicts.single.recordPath,
      );
    }
    for (final path in excluded) {
      expect(await vault.storage.readText(path), 'local content');
    }
    expect((await loadSyncConflicts(vault)).map((conflict) => conflict.path), [
      'notes/real.typ',
    ]);
  });
}
