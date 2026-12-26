import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/anthorum_core.dart' show renameVaultHelper;
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:anthorum/database/note_persistence.dart';
import 'package:anthorum/database/revision_publisher.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/nextcloud_sync/chunked_upload.dart';
import 'package:anthorum/sync_versions.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/vault_registry.dart';
import '../support/temp_dir.dart';

void main() {
  test('worker heartbeats are device bookkeeping, not vault content', () {
    expect(isDeviceScopedVaultPath('_system/workers/mac.local.json'), isTrue);
    expect(isDeviceScopedVaultPath('notes/a.typ'), isFalse);
  });

  for (final changeMtime in [false, true]) {
    test(
      'moved copy sync transfers nothing (changed mtime: $changeMtime)',
      () async {
        final remote = <String, _MutableRemoteFile>{};
        final uploads = <Map<String, Object?>>[];
        final server = await _mutableWebDavServer(remote, uploads: uploads);
        final base = await Directory.systemTemp.createTemp('moved-sync-');
        addTearDown(() => server.close(force: true));
        addTearDown(() => deleteTempDir(base));
        final original = Vault(Directory('${base.path}/source'));
        await original.ensureCreated();
        await original.saveNote('notes/kept.typ', 'unchanged bytes');
        await NextcloudSync(_config(server)).sync(original);
        await NextcloudSync(_config(server)).sync(original);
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
        final result = await NextcloudSync(_config(server)).sync(moved);
        expect(result.uploaded, 0);
        expect(result.downloaded, 0);
        expect(uploads, isEmpty);
        expect(result.conflicts, 0);
      },
    );
  }

  test('a vault converted elsewhere: the format comes first, and nothing else '
      'is sent or written', () async {
    final remote = <String, _MutableRemoteFile>{};
    final uploads = <Map<String, Object?>>[];
    final server = await _mutableWebDavServer(remote, uploads: uploads);
    addTearDown(() => server.close(force: true));
    final root = await Directory.systemTemp.createTemp('newer-format-');
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    await vault.ensureCreated();
    // Before the format in the alphabet, so order alone would write it.
    await vault.saveNote('daily/2026/01/2026-01-01.typ', 'mine');
    await NextcloudSync(_config(server)).sync(vault);
    // Written by another program, so only the listing finds it.
    File('${root.path}/daily/2026/01/2026-01-03.typ').writeAsStringSync('new');
    void put(String path, String text) => remote[path] = _MutableRemoteFile(
      bytes: utf8.encode(text),
      etag: '"new-$path"',
      modified: DateTime.utc(2027),
    );
    put('daily/2026/01/2026-01-02.typ', 'in the new format');
    put(vaultFormatPath, '{"format": ${vaultFormat + 1}}');
    uploads.clear();

    Future<void> refused() => expectLater(
      NextcloudSync(_config(server)).sync(vault),
      throwsA(isA<NewerVaultFormat>()),
    );
    await refused();
    await refused();
    expect(uploads, isEmpty);
    expect(await vault.storage.exists('daily/2026/01/2026-01-02.typ'), isFalse);
  });

  test('A24 interleaved engines never conflict with their own upload', () async {
    const path = 'notes/typing.typ';
    var armed = false;
    final uploaded = Completer<void>();
    final release = Completer<void>();
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(
      remote,
      omitPutEtag: true,
      onAfterPut: (p) async {
        if (armed && p == path) {
          armed = false;
          uploaded.complete();
          await release.future;
        }
      },
    );
    final root = await Directory.systemTemp.createTemp('a24-sync-');
    addTearDown(() => server.close(force: true));
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    await vault.ensureCreated();
    await vault.saveNote(
      path,
      '#show: tylog.note.with(id: "typing", title: "Typing")\n#tylog.task(id: "t", text: "")',
    );
    await NextcloudSync(_config(server)).sync(vault);
    await NextcloudSync(_config(server)).sync(vault);
    await vault.saveNote(
      path,
      '#show: tylog.note.with(id: "typing", title: "Typing")\n#tylog.task(id: "t", text: "z")',
    );
    armed = true;
    final startup = NextcloudSync(
      _config(server),
    ).sync(vault, trigger: 'startup');
    await uploaded.future;
    await vault.saveNote(
      path,
      '#show: tylog.note.with(id: "typing", title: "Typing")\n#tylog.task(id: "t", text: "zzprobe")',
    );
    var pollStarted = false;
    final poll = NextcloudSync(
      _config(server),
      onProgress: (_, _) {
        pollStarted = true;
      },
    ).sync(Vault(root), trigger: 'poll');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final overlapped = pollStarted;
    release.complete();
    final results = await Future.wait([startup, poll]);
    expect(overlapped, isFalse);
    expect(pollStarted, isTrue);
    expect(results.map((r) => r.conflicts), everyElement(0));
    expect(utf8.decode(remote[path]!.bytes), contains('zzprobe'));
    expect(await loadSyncConflicts(vault), isEmpty);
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
        final remote = <String, _MutableRemoteFile>{};
        final server = await _mutableWebDavServer(remote);
        final root = await Directory.systemTemp.createTemp('a24-history-');
        addTearDown(() => server.close(force: true));
        addTearDown(() => deleteTempDir(root));
        final vault = Vault(root);
        await vault.ensureCreated();
        await vault.saveNote(path, source('z'));
        await NextcloudSync(_config(server)).sync(vault);
        final earlier = remote[path]!;
        await vault.saveNote(path, source('zz'));
        await NextcloudSync(_config(server)).sync(vault);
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
        final result = await NextcloudSync(_config(server)).sync(Vault(root));
        expect(result.conflicts, legacy ? 1 : 0);
        expect(
          ((await _traceEvents(vault)).last['decisions'] as List)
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
      final remote = <String, _MutableRemoteFile>{};
      final server = await _mutableWebDavServer(remote);
      final root = await Directory.systemTemp.createTemp('peer-revision-');
      addTearDown(() => server.close(force: true));
      addTearDown(() => deleteTempDir(root));
      final vault = Vault(root);
      await vault.ensureCreated();
      await vault.saveNote(path, source('- one\n- two'));
      await NextcloudSync(_config(server)).sync(vault);
      await NextcloudSync(_config(server)).sync(vault);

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
          remote[revisionPath] = _MutableRemoteFile(
            bytes: bytes,
            etag: '"peer-${revisionPath.hashCode}"',
            modified: DateTime.now().toUtc(),
          );
        },
      );
      await NextcloudSync(_config(server)).sync(Vault(root));
      expect(
        (await vault.storage.list(
          path: '_system/revisions',
        )).where((e) => !e.isDirectory),
        isNotEmpty,
      );

      remote[path] = _MutableRemoteFile(
        bytes: utf8.encode(peerText),
        etag: '"peer-note"',
        modified: DateTime.now().toUtc(),
      );
      // This device still holds the old text and writes to it.
      await vault.saveNote(path, source('- one\n- two\n- local line'));
      final result = await NextcloudSync(_config(server)).sync(Vault(root));

      // Both sides only added a line, so the two are merged (keeping the
      // peer's line is the point of AU.1) rather than the peer's text being
      // overwritten as if it were ours.
      final merged = source('- one\n- peer line\n- two\n- local line');
      expect(utf8.decode(remote[path]!.bytes), merged);
      expect(await vault.storage.readText(path), merged);
      expect(result.conflicts, 0);
      expect(
        ((await _traceEvents(vault)).last['decisions'] as List)
            .cast<Map>()
            .singleWhere((d) => d['path'] == path)['reason'],
        'auto-merged-lines',
      );
    },
  );

  test('a converted vault reaches the other device, with its edits', () async {
    // RN.1: the Mac changes `tylog.` to `anthorum.` in every note while the
    // phone still has an edit of its own, made before or after that.
    String old(String id, String body) =>
        '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(id: "$id", title: "$id")\n'
        '- see #tylog.ref-note("n0")[n0]\n$body';
    addTearDown(() => helperName = oldHelperName);
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote);
    addTearDown(() => server.close(force: true));
    final mac = await Directory.systemTemp.createTemp('rename-mac-');
    final phone = await Directory.systemTemp.createTemp('rename-phone-');
    addTearDown(() => deleteTempDir(mac));
    addTearDown(() => deleteTempDir(phone));
    Future<SyncResult> sync(Directory root) =>
        NextcloudSync(_config(server)).sync(Vault(root));

    final macVault = Vault(mac);
    await macVault.ensureCreated();
    await File('${mac.path}/$helperNamePath').delete();
    for (var i = 0; i < 20; i++) {
      await macVault.storage.writeText('notes/n$i.typ', old('n$i', 'text\n'));
    }
    await sync(mac);
    await sync(mac);
    await sync(phone);
    await sync(phone);
    final phoneVault = Vault(phone);
    expect(
      await phoneVault.storage.readText('notes/n3.typ'),
      old('n3', 'text\n'),
    );

    // Edited on the phone and already on the server before the Mac syncs.
    await phoneVault.storage.writeText(
      'notes/n3.typ',
      old('n3', 'text\n- phone #tylog.tag("a")\n'),
    );
    await sync(phone);
    await renameVaultHelper(mac, backup: Directory('${mac.path}-backup'));
    addTearDown(() => deleteTempDir(Directory('${mac.path}-backup')));
    // Edited on the phone, offline while the Mac uploads.
    await phoneVault.storage.writeText(
      'notes/n4.typ',
      old('n4', 'text\n- offline #tylog.tag("b")\n'),
    );
    var conflicts = 0;
    for (final root in [mac, phone, mac, phone]) {
      conflicts += (await sync(root)).conflicts;
    }
    expect(conflicts, 0);

    for (var i = 0; i < 20; i++) {
      final text = await macVault.storage.readText('notes/n$i.typ');
      expect(text, isNot(contains('tylog')), reason: 'n$i');
      expect(await phoneVault.storage.readText('notes/n$i.typ'), text);
      expect(utf8.decode(remote['notes/n$i.typ']!.bytes), text);
    }
    expect(
      await macVault.storage.readText('notes/n3.typ'),
      contains('- phone #anthorum.tag("a")'),
    );
    expect(
      await macVault.storage.readText('notes/n4.typ'),
      contains('- offline #anthorum.tag("b")'),
    );
    expect(await phoneVault.storage.exists(helperNamePath), isTrue);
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
      final remote = <String, _MutableRemoteFile>{};
      final server = await _mutableWebDavServer(remote);
      final root = await Directory.systemTemp.createTemp('merge-base-');
      addTearDown(() => server.close(force: true));
      addTearDown(() => deleteTempDir(root));
      final vault = Vault(root);
      await vault.ensureCreated();
      await vault.saveNote(path, source('- one\n- gone\n- two'));
      await NextcloudSync(_config(server)).sync(vault);
      await NextcloudSync(_config(server)).sync(vault);

      // The other device deleted "- gone" and added a line at the end.
      remote[path] = _MutableRemoteFile(
        bytes: utf8.encode(source('- one\n- two\n- peer line')),
        etag: '"peer-note"',
        modified: DateTime.now().toUtc(),
      );
      await vault.saveNote(path, source('- local line\n- one\n- gone\n- two'));
      final result = await NextcloudSync(_config(server)).sync(Vault(root));

      final merged = source('- local line\n- one\n- two\n- peer line');
      expect(await vault.storage.readText(path), merged);
      expect(utf8.decode(remote[path]!.bytes), merged);
      expect(result.conflicts, 0);
    },
  );

  test(
    "the app's own files never ask, also when already in conflict",
    () async {
      // 2026-12-22: a reading list, a status report and a log sat as conflicts
      // on the Mac for days; nobody can choose between two copies of those.
      const reading = '_system/reading/70c6e02622a6d63c.json';
      const status = '_system/screenshots/status.json';
      const log = '_system/decisions/mcp.jsonl';
      const template = '_system/templates/mine.typ';
      String opened(String at) =>
          '{"schema":1,"recent":[{"path":"daily/a.typ","openedAt":"$at"}]}';
      const old = '{"at":"2026-12-01T10:00:00Z","item":"a"}';
      const mine = '{"at":"2026-12-03T10:00:00Z","item":"mine"}';
      const theirs = '{"at":"2026-12-02T10:00:00Z","item":"theirs"}';
      final local = {
        reading: opened('2026-12-18T14:54:09.826679'),
        status: '{"last_run":"2026-12-19T13:34:03+00:00","total":95}',
        log: '$old\n$mine\n',
        template: 'my template',
      };
      final server = {
        reading: opened('2026-12-18T15:19:51.941226'),
        status: '{"last_run":"2026-12-14T13:34:03+00:00","total":3651}',
        log: '$old\n$theirs\n',
        template: 'their template',
      };
      final remote = <String, _MutableRemoteFile>{};
      final dav = await _mutableWebDavServer(remote);
      final root = await Directory.systemTemp.createTemp('app-state-');
      addTearDown(() => dav.close(force: true));
      addTearDown(() => deleteTempDir(root));
      final vault = Vault(root);
      await vault.ensureCreated();
      await NextcloudSync(_config(dav)).sync(vault);
      for (final MapEntry(key: path, value: text) in local.entries) {
        await vault.storage.createDirectory(
          path.substring(0, path.lastIndexOf('/')),
        );
        await vault.storage.writeText(path, text);
        remote[path] = _MutableRemoteFile(
          bytes: utf8.encode(server[path]!),
          etag: '"other-${path.hashCode}"',
          modified: DateTime.now().toUtc(),
        );
        // As an older build left it: a record that waits for a choice.
        await createSyncConflict(
          vault,
          path,
          localBytes: utf8.encode(text),
          remoteBytes: utf8.encode(server[path]!),
        );
      }
      await NextcloudSync(_config(dav)).sync(Vault(root));

      final expected = {
        reading: server[reading],
        status: local[status],
        log: '$old\n$theirs\n$mine\n',
      };
      for (final MapEntry(key: path, value: text) in expected.entries) {
        expect(await vault.storage.readText(path), text, reason: path);
        expect(utf8.decode(remote[path]!.bytes), text, reason: path);
      }
      // Removed here by the app while its conflict waited (the Mac's old link
      // records): the other copy comes back instead of asking.
      const record = '_system/enrich/mentions/daily/2026/12/2026-12-17.json';
      await vault.storage.createDirectory(
        '_system/enrich/mentions/daily/2026/12',
      );
      await vault.storage.writeText(record, '{"note":"a","prompt":8}');
      await NextcloudSync(_config(dav)).sync(Vault(root));
      await vault.storage.delete(record);
      remote[record] = _MutableRemoteFile(
        bytes: utf8.encode('{"note":"b","prompt":8}'),
        etag: '"other-record"',
        modified: DateTime.now().toUtc(),
      );
      await createSyncConflict(
        vault,
        record,
        localBytes: utf8.encode('{"note":"a","prompt":8}'),
        remoteBytes: utf8.encode('{"note":"b","prompt":8}'),
      );
      await NextcloudSync(_config(dav)).sync(Vault(root));
      expect(await vault.storage.readText(record), '{"note":"b","prompt":8}');

      // A template is written by a person, so it still asks.
      expect((await loadSyncConflicts(vault)).map((c) => c.path), [template]);
    },
  );

  test("an agent's record both sides changed takes the server's copy", () async {
    // 2026-12-20: a phone got news items from a Mac that had stopped
    // syncing, while the bot kept updating them on Nextcloud: 117 "both
    // copies changed" stops. The bot owns them; the server copy is newer.
    const path = 'notes/records/news-item/amadora-1783.typ';
    String record(String status, {String owner = 'amadora-news'}) =>
        '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(\n  id: "amadora-1783",\n  kind: "news-item",\n'
        '  properties: ("status": "$status", "owner": "$owner",),\n)\n\nText\n';
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote);
    final root = await Directory.systemTemp.createTemp('agent-record-');
    addTearDown(() => server.close(force: true));
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    await vault.ensureCreated();
    await vault.storage.createDirectory('notes/records/news-item');
    await vault.storage.writeText(path, record('pending'));
    await NextcloudSync(_config(server)).sync(vault);
    await NextcloudSync(_config(server)).sync(vault);

    remote[path] = _MutableRemoteFile(
      bytes: utf8.encode(record('published')),
      etag: '"bot"',
      modified: DateTime.now().toUtc(),
    );
    await vault.storage.writeText(path, record('queued'));
    var result = await NextcloudSync(_config(server)).sync(Vault(root));
    expect(result.conflicts, 0);
    expect(await vault.storage.readText(path), record('published'));
    expect(
      ((await _traceEvents(vault)).last['decisions'] as List)
          .cast<Map>()
          .singleWhere((d) => d['path'] == path)['reason'],
      'auto-resolved-agent-record',
    );

    // A record a person took over (another owner) still asks.
    remote[path] = _MutableRemoteFile(
      bytes: utf8.encode(record('skipped')),
      etag: '"bot-2"',
      modified: DateTime.now().toUtc(),
    );
    await vault.storage.writeText(path, record('pending', owner: 'me'));
    result = await NextcloudSync(_config(server)).sync(Vault(root));
    expect(result.conflicts, 1);
  });

  test('A24 lost push checkpoint recognises the last PUT bytes', () async {
    const path = 'notes/receipt.typ';
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote, omitPutEtag: true);
    final root = await Directory.systemTemp.createTemp('a24-receipt-');
    addTearDown(() => server.close(force: true));
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    await vault.ensureCreated();
    await vault.storage.writeText(path, 'uploaded text');
    await NextcloudSync(_config(server)).sync(vault, pushOnly: true);
    await vault.storage.delete('.anthorum/sync_state.json');
    await vault.storage.writeText(path, 'continued typing');
    final result = await NextcloudSync(_config(server)).sync(Vault(root));
    expect(result.conflicts, 0);
    expect(utf8.decode(remote[path]!.bytes), 'continued typing');
  });

  test('sync drops orphan receipts but retains missing cursor paths', () async {
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote);
    final root = await Directory.systemTemp.createTemp(
      'tylog-receipt-cleanup-',
    );
    addTearDown(() => server.close(force: true));
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    await vault.ensureCreated();
    await vault.saveNote('notes/kept.typ', 'kept');
    await NextcloudSync(_config(server)).sync(vault);
    await vault.deleteNote('notes/kept.typ');
    await vault.rememberLocalRevision('notes/kept.typ', 'a' * 64);
    await vault.rememberLocalRevision('notes/gone.typ', 'b' * 64);
    await NextcloudSync(_config(server)).sync(vault, pushOnly: true);
    expect(await vault.hasLocalRevision('notes/gone.typ', 'b' * 64), isFalse);
    expect(await vault.hasLocalRevision('notes/kept.typ', 'a' * 64), isTrue);
  });

  test('confirmed upload remains safe after 32 newer local hashes', () async {
    const path = 'notes/receipt.typ';
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote);
    final root = await Directory.systemTemp.createTemp('tylog-receipt-upload-');
    addTearDown(() => server.close(force: true));
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    await vault.ensureCreated();
    await vault.saveNote(path, 'uploaded text');
    await NextcloudSync(_config(server)).sync(vault);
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
    remote[path] = _MutableRemoteFile(
      bytes: uploaded.bytes,
      etag: 'new-etag',
      modified: DateTime.now().toUtc().add(const Duration(days: 1)),
    );
    final result = await NextcloudSync(_config(server)).sync(Vault(root));
    expect(result.conflicts, 0);
    expect(utf8.decode(remote[path]!.bytes), contains('local version 33'));
  });

  group('soak', () {
    test(
      'three devices converge without losing written content',
      () async {
        const seed = 708;
        final random = Random(seed);
        final rounds = Platform.environment['SOAK'] == '1' ? 300 : 30;
        final remote = <String, _MutableRemoteFile>{};
        var failAfter = -1;
        var injectedErrors = 0;
        final server = await _mutableWebDavServer(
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
          await NextcloudSync(_config(server)).sync(vault);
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
              _config(server),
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
            final result = await NextcloudSync(_config(server)).sync(vault);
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
                await NextcloudSync(_config(server)).resolveConflict(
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
    'a pending delete conflict clears when both live sides disappear',
    () async {
      const path = 'notes/deleted.typ';
      final remote = <String, _MutableRemoteFile>{
        path: _remoteText('original'),
      };
      final server = await _mutableWebDavServer(remote);
      addTearDown(() => server.close(force: true));
      final root = await Directory.systemTemp.createTemp('tylog-both-deleted-');
      addTearDown(() => deleteTempDir(root));
      final vault = Vault(root);
      await vault.ensureCreated();
      await NextcloudSync(_config(server)).sync(vault);
      await vault.deleteNote(path);
      remote[path] = _remoteText('peer edit');
      await NextcloudSync(_config(server)).sync(vault);
      final conflict = (await loadSyncConflicts(vault)).single;
      expect(conflict.localExists, isFalse);
      expect(conflict.remoteExists, isTrue);
      remote.remove(path);
      await NextcloudSync(_config(server)).sync(vault);
      expect(await loadSyncConflicts(vault), isEmpty);
      expect(await vault.storage.exists(path), isFalse);
      expect(await vault.storage.list(path: '.anthorum/conflicts'), isEmpty);
    },
  );

  test('conflict replacement treats NFC and NFD as the same path', () async {
    final root = await Directory.systemTemp.createTemp(
      'tylog-conflict-unicode-',
    );
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    await vault.ensureCreated();
    const nfd = 'notes/cafe\u0301.typ';
    await createSyncConflict(
      vault,
      nfd,
      localBytes: utf8.encode('first'),
      remoteBytes: utf8.encode('remote'),
    );
    await createSyncConflict(
      vault,
      unorm.nfc(nfd),
      localBytes: utf8.encode('second'),
      remoteBytes: utf8.encode('remote'),
    );
    final conflicts = await loadSyncConflicts(vault);
    expect(conflicts, hasLength(1));
    expect(
      await vault.storage.readText(conflicts.single.localSnapshot!),
      'second',
    );
    expect(await vault.storage.list(path: '.anthorum/conflicts'), hasLength(3));
  });

  test(
    '20 autosaves materialize one revision and upload once per push',
    () async {
      final database = AnthorumDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final remote = <String, _MutableRemoteFile>{};
      final uploads = <Map<String, Object?>>[];
      final server = await _mutableWebDavServer(remote, uploads: uploads);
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
        await NextcloudSync(_config(server)).sync(vault, pushOnly: true);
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

  for (final interrupted in [false, true]) {
    test(
      '25 MB chunk upload resumes=$interrupted, streams, and normalizes etag',
      () async {
        final remote = <String, _MutableRemoteFile>{};
        final chunks = <Map<String, Object?>>[];
        final metrics = _WebDavMetrics();
        final server = await _mutableWebDavServer(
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
        await NextcloudSync(_config(server)).sync(vault);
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
        final unchanged = await NextcloudSync(_config(server)).sync(vault);
        expect(unchanged.uploaded, 0);
        expect(unchanged.downloaded, 0);
        expect(chunks, isEmpty);
        expect(metrics.puts, putsBefore);
        // Editing the attachment exercises If-Match on MOVE.
        payload[0] = 43;
        await storage.writeBytes(path, payload);
        vault.restoreWriteMarkers(path, stale: true, pendingSync: true);
        final oldEtag = remote[path]!.etag;
        await NextcloudSync(_config(server)).sync(vault, pushOnly: true);
        expect(chunks.last['ifMatch'], oldEtag);
        expect(remote[path]!.bytes, orderedEquals(payload));
      },
    );
  }

  test('small files still use one PUT', () async {
    final remote = <String, _MutableRemoteFile>{};
    final chunks = <Map<String, Object?>>[];
    final requests = <Map<String, Object?>>[];
    final server = await _mutableWebDavServer(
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
    await NextcloudSync(_config(server)).sync(vault);
    expect(requests.where((r) => r['path'] == 'notes/small.typ'), hasLength(1));
    expect(chunks, isEmpty);
  });

  test(
    'receipts predate both slow hashes and changed upload snapshot reads',
    () async {
      final root = await Directory.systemTemp.createTemp('tylog-read-receipt-');
      final remote = <String, _MutableRemoteFile>{};
      final server = await _mutableWebDavServer(remote);
      addTearDown(() async {
        await server.close(force: true);
        await root.delete(recursive: true);
      });
      final storage = _SlowReceiptStorage(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      await storage.writeText('notes/receipt.typ', 'before');
      storage.changeSnapshot = true;
      await NextcloudSync(_config(server)).sync(vault);
      var state =
          jsonDecode(await storage.readText('.anthorum/sync_state.json'))
              as Map;
      expect(
        state['cursors']['notes/receipt.typ']['recordedAt'],
        lessThanOrEqualTo(storage.readStarted!),
      );
      storage.hashStarted = null;
      await NextcloudSync(
        _config(server),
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

  test(
    'conflict resolution retains the uploaded hash when autosave lands during PUT',
    () async {
      const path = 'notes/resolve-race.typ';
      final root = await Directory.systemTemp.createTemp('tylog-resolve-race-');
      final vault = Vault(root);
      final remote = <String, _MutableRemoteFile>{};
      var armed = false;
      final server = await _mutableWebDavServer(
        remote,
        onAfterPut: (uploaded) async {
          if (armed && uploaded == path) {
            armed = false;
            await vault.storage.writeText(path, 'late autosave');
          }
        },
      );
      addTearDown(() async {
        await server.close(force: true);
        await root.delete(recursive: true);
      });
      await vault.ensureCreated();
      await vault.storage.writeText(path, 'baseline');
      await NextcloudSync(_config(server)).sync(vault);
      await vault.storage.writeText(path, 'local choice');
      remote[path] = _remoteText('peer choice');
      await NextcloudSync(_config(server)).sync(vault);
      final conflict = (await loadSyncConflicts(vault)).single;
      armed = true;
      await NextcloudSync(
        _config(server),
      ).resolveConflict(vault, conflict, SyncConflictResolution.keepLocal);
      final state =
          jsonDecode(await vault.storage.readText('.anthorum/sync_state.json'))
              as Map;
      final cursor = state['cursors'][path] as Map;
      expect(cursor['recordedAt'], isNull);
      expect(
        cursor['localSha256'],
        sha256.convert(utf8.encode('local choice')).toString(),
      );
      expect(await vault.storage.readText(path), 'late autosave');
      await NextcloudSync(_config(server)).sync(vault);
      expect(utf8.decode(remote[path]!.bytes), 'late autosave');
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

  test('empty daily and matching revision IDs silently adopt remote', () async {
    const daily = 'daily/2026/10/2026-10-05.typ';
    final id = 'note-${List.filled(64, 'a').join()}';
    final revisionPath = '_system/revisions/$id.json';
    final remoteDaily = '#import "/_system/tylog.typ" as tylog\nUser text\n';
    final remoteRevision = jsonEncode({
      'revision': {'id': id, 'createdAtMs': 2},
    });
    for (final local in [emptyDailyTemplate(daily)!, '']) {
      final remote = <String, _MutableRemoteFile>{
        daily: _MutableRemoteFile(
          bytes: utf8.encode(remoteDaily),
          etag: '"daily"',
          modified: DateTime.now().toUtc(),
        ),
        revisionPath: _MutableRemoteFile(
          bytes: utf8.encode(remoteRevision),
          etag: '"revision"',
          modified: DateTime.now().toUtc(),
        ),
        'notes/.DS_Store': _MutableRemoteFile(
          bytes: [1],
          etag: '"junk"',
          modified: DateTime.now().toUtc(),
        ),
      };
      final server = await _mutableWebDavServer(remote);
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
      final result = await NextcloudSync(_config(server)).sync(vault);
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
      final repaired = await NextcloudSync(_config(server)).sync(vault);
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
        final remote = {path: _remoteText(r1)};
        final uploads = <Map<String, Object?>>[];
        final metrics = _WebDavMetrics();
        final server = await _mutableWebDavServer(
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
        await NextcloudSync(_config(server)).sync(vault);
        await createSyncConflict(
          vault,
          path,
          localBytes: utf8.encode(r1),
          remoteBytes: utf8.encode(r1),
        );
        await vault.storage.writeText(path, r2);
        final result = await NextcloudSync(_config(server)).sync(vault);
        expect(result.uploaded, greaterThan(0));
        expect(utf8.decode(remote[path]!.bytes), r2);
        expect(await vault.readText(path), r2);
        expect(await loadSyncConflicts(vault), isEmpty);
        expect(await vault.storage.list(path: '.anthorum/conflicts'), isEmpty);
        expect(
          ((await _traceEvents(vault)).last['decisions'] as List)
              .cast<Map>()
              .singleWhere((d) => d['path'] == path)['action'],
          'upload',
        );
        expect(uploads.last['ifMatch'], isNotNull);
        final stages = <String>[];
        metrics.individualGets = 0;
        metrics.depthZeroPropfinds = 0;
        final poll = await NextcloudSync(
          _config(server),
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
    'startup with an unchanged remote defers the local walk to the next poll',
    () async {
      final root = await Directory.systemTemp.createTemp('startup_defer_');
      final remote = <String, _MutableRemoteFile>{};
      final uploads = <Map<String, Object?>>[];
      final server = await _mutableWebDavServer(remote, uploads: uploads);
      addTearDown(() async {
        await server.close(force: true);
        await root.delete(recursive: true);
      });
      final vault = Vault(root);
      await vault.ensureCreated();
      await vault.storage.writeText('notes/a.typ', '= A\n');
      await NextcloudSync(_config(server)).sync(vault);
      await NextcloudSync(_config(server)).sync(vault, trigger: 'poll');
      // An edit the last session never uploaded, seen by a fresh process.
      await File('${root.path}/notes/a.typ').writeAsString('= A edited\n');
      final restarted = Vault(root);
      final stages = <String>[];
      final startup = await NextcloudSync(
        _config(server),
        onProgress: (stage, _) => stages.add(stage),
      ).sync(restarted, trigger: 'startup');
      expect(stages, contains('probe-root'));
      expect(startup.uploaded, 0);
      final poll = await NextcloudSync(
        _config(server),
      ).sync(restarted, trigger: 'poll');
      expect(poll.uploaded, 1);
      expect(utf8.decode(remote['notes/a.typ']!.bytes), '= A edited\n');
    },
  );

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
      final remote = {path: _remoteText(content)};
      final server = await _mutableWebDavServer(remote);
      addTearDown(() async {
        await server.close(force: true);
        await root.delete(recursive: true);
      });
      final storage = _MidSyncWriteStorage(root);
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
      final result = await NextcloudSync(_config(server)).sync(vault);
      expect(result.conflicts, 0);
      expect(await loadSyncConflicts(vault), isEmpty);
      expect(
        ((await _traceEvents(vault)).last['decisions'] as List)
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
      final remote = <String, _MutableRemoteFile>{};
      final server = await _mutableWebDavServer(
        remote,
        onBeforePut: (putPath) {
          if (putPath == path) remote[path] = _remoteText(content);
        },
      );
      addTearDown(() async {
        await server.close(force: true);
        await root.delete(recursive: true);
      });
      final vault = Vault(root);
      await vault.ensureCreated();
      await vault.storage.writeText(path, content);
      final result = await NextcloudSync(_config(server)).sync(vault);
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
      final remote = {path: _remoteText(remoteContent)};
      final server = await _mutableWebDavServer(
        remote,
        onBeforePut: (putPath) {
          if (scenario == 'etag-race' && putPath == path) {
            remote[path] = _MutableRemoteFile(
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
      final result = await NextcloudSync(_config(server)).sync(vault);
      final resolves = scenario == 'same-id' || scenario == 'remote-descendant';
      expect(await vault.readText(path), resolves ? remoteContent : local);
      expect(await loadSyncConflicts(vault), resolves ? isEmpty : hasLength(1));
      expect(result.downloaded, resolves ? 1 : 0);
      final decision = ((await _traceEvents(vault)).last['decisions'] as List)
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
      final remote = {path: _remoteText('retained remote envelope')};
      var server = await _mutableWebDavServer(remote);
      final offlineConfig = _config(server);
      await server.close(force: true);
      await expectLater(
        NextcloudSync(offlineConfig).sync(vault),
        throwsA(anything),
      );
      expect(await loadSyncConflicts(vault), hasLength(1));
      server = await _mutableWebDavServer(remote);
      addTearDown(() => server.close(force: true));
      await NextcloudSync(_config(server)).sync(vault);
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
      final server = await _mutableWebDavServer({path: _remoteText(content)});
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
      final result = await NextcloudSync(_config(server)).sync(vault);
      expect(result.downloaded, 0);
      expect(await loadSyncConflicts(vault), isEmpty);
    },
  );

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
      final remote = <String, _MutableRemoteFile>{};
      var outage = false;
      var puts = 0;
      late _MutableRemoteFile originalExisting;
      var intercepted = 0;
      final originalTimeout = NextcloudSync.propfindBodyTimeout;
      NextcloudSync.propfindBodyTimeout = const Duration(milliseconds: 100);
      addTearDown(() => NextcloudSync.propfindBodyTimeout = originalTimeout);
      final server = await _mutableWebDavServer(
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
      await NextcloudSync(_config(server)).sync(vault);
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
      remote['notes/from-peer.typ'] = _MutableRemoteFile(
        bytes: utf8.encode('peer text'),
        etag: '"peer"',
        modified: DateTime.now().toUtc(),
      );
      outage = true;
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          await runZoned(
            () => NextcloudSync(_config(server)).sync(vault, trigger: 'poll'),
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
      await NextcloudSync(_config(server)).sync(vault, trigger: 'resume');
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
      final remote = <String, _MutableRemoteFile>{};
      late Vault vault;
      var editDuringGet = false;
      final unsynced = utf8.encode('user text saved during the GET');
      final server = await _mutableWebDavServer(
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
      await NextcloudSync(_config(server)).sync(vault);
      final other = utf8.encode('peer change');
      remote[path] = _MutableRemoteFile(
        bytes: other,
        etag: '"peer"',
        modified: DateTime.now().toUtc(),
      );
      editDuringGet = true;
      await expectLater(
        NextcloudSync(_config(server)).sync(vault),
        throwsA(isA<SyncDeferred>()),
      );
      expect(editDuringGet, isFalse);
      expect(await vault.storage.readBytes(path), unsynced);
      // The next pass sees two changed texts and asks.
      await NextcloudSync(_config(server)).sync(vault);
      await NextcloudSync(_config(server)).resolveConflict(
        vault,
        (await loadSyncConflicts(vault)).single,
        SyncConflictResolution.keepRemote,
      );
      expect(await vault.storage.readBytes(path), other);
      remote.remove(path);
      await expectLater(
        NextcloudSync(
          _config(server),
          canReplaceLocal: (_) => false,
        ).sync(vault),
        throwsA(isA<SyncDeferred>()),
      );
      expect(await vault.storage.readBytes(path), other);
      final deleted = await NextcloudSync(_config(server)).sync(vault);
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
      // The delete keeps a copy too, for Older versions, and only one: the
      // deferred run above took none.
      expect(snapshots.where((b) => listEquals(b, other)), hasLength(1));
    },
  );

  test('sync prunes only old sync undo directories', () async {
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote);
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
    await NextcloudSync(_config(server)).sync(vault);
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

  group('seamless sync', () {
    Future<
      ({
        Vault vault,
        HttpServer server,
        Map<String, _MutableRemoteFile> remote,
        _WebDavMetrics metrics,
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
        'daily/2026/10/day.typ': _remoteText('base daily'),
        'notes/other.typ': _remoteText('base other'),
        'notes/keeper.typ': _remoteText('keeper'),
      };
      final metrics = _WebDavMetrics();
      final folderEtags = <String, String>{};
      final uploads = <Map<String, Object?>>[];
      final server = await _mutableWebDavServer(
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
      await NextcloudSync(_config(server)).sync(vault);
      await NextcloudSync(_config(server)).sync(vault);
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
        _config(s.server),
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
        _config(s.server),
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
        s.remote[path] = _remoteText('peer replacement');
        final download = await NextcloudSync(_config(s.server)).sync(s.vault);
        expect(download.downloaded, 1);
        expect(await s.vault.storage.exists('.anthorum/undo'), isFalse);
        s.remote.remove(path);
        final deletion = await NextcloudSync(_config(s.server)).sync(s.vault);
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
        s.remote[path] = _remoteText('base other\npeer appended\n');
        final result = await NextcloudSync(_config(s.server)).sync(s.vault);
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
        _config(s.server),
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
      final result = await NextcloudSync(_config(s.server)).sync(s.vault);
      expect(result.downloaded, 0);
      expect(s.metrics.propfinds, 1);
      expect(s.metrics.depthZeroPropfinds, 1);
      expect(s.metrics.individualGets, 0);
    });

    test('idle poll after own upload only probes root', () async {
      final s = await synced();
      await s.vault.saveNote('daily/2026/10/day.typ', 'local daily');
      await NextcloudSync(_config(s.server)).sync(s.vault, pushOnly: true);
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
      await NextcloudSync(_config(s.server)).sync(s.vault, trigger: 'poll');
      expect(s.metrics.propfinds, 1);
      expect(s.metrics.depthZeroPropfinds, 1);
      expect(s.metrics.listedFolders, isEmpty);
      expect(storage.recursiveLists, 0);
    });

    test('own index upload leaves the next poll at one root probe', () async {
      final s = await synced();
      await s.vault.storage.writeText('_system/index/own.json', '{"schema":4}');
      await NextcloudSync(_config(s.server)).sync(s.vault);
      s.metrics.propfinds = 0;
      s.metrics.depthZeroPropfinds = 0;
      s.metrics.listedFolders.clear();
      await NextcloudSync(_config(s.server)).sync(s.vault, trigger: 'poll');
      expect(s.metrics.propfinds, 1);
      expect(s.metrics.depthZeroPropfinds, 1);
      expect(s.metrics.listedFolders, isEmpty);
      final trace = (await _traceEvents(s.vault)).last;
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
        s.remote[path] = _remoteText('remote new file');
        await NextcloudSync(_config(s.server)).sync(s.vault);
        final conflict = (await loadSyncConflicts(s.vault)).single;
        expect(conflict.path, path);
        final state =
            jsonDecode(
                  await s.vault.storage.readText('.anthorum/sync_state.json'),
                )
                as Map;
        expect((state['cursors'] as Map).containsKey(path), isFalse);
        s.remote.remove(path);
        s.remote['daily/2026/10/day.typ'] = _remoteText('unrelated change');
        final storage = s.vault.storage as _ListCountingStorage;
        storage.recursiveLists = 0;
        await NextcloudSync(_config(s.server)).sync(s.vault, trigger: 'poll');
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
        s.remote[path] = _remoteText('remote disagreement');
        await NextcloudSync(_config(s.server), isWindows: false).sync(s.vault);
        expect((await loadSyncConflicts(s.vault)).single.path, path);
        s.metrics.propfinds = 0;
        s.metrics.depthZeroPropfinds = 0;
        s.metrics.listedFolders.clear();
        final storage = s.vault.storage as _ListCountingStorage;
        storage.recursiveLists = 0;
        await NextcloudSync(
          _config(s.server),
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
          _config(s.server),
          isWindows: false,
        ).sync(s.vault, trigger: 'poll');
        expect(s.metrics.propfinds, 1);
        expect(s.metrics.depthZeroPropfinds, 1);
        expect(s.metrics.listedFolders, isEmpty);
        expect(storage.recursiveLists, 1);

        // An unrelated edit must not re-list the unchanged conflicted folder
        // or mistake the old cursor for the conflict's current remote version.
        s.remote['daily/2026/10/day.typ'] = _remoteText('changed daily');
        await NextcloudSync(
          _config(s.server),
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
        s.remote[path] = _remoteText('remote changed again');
        await NextcloudSync(
          _config(s.server),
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
          _config(s.server),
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
          s.remote[path] = _remoteText('{"status":"queued"}');
          await NextcloudSync(_config(s.server)).sync(s.vault);
          final file = File(
            '${(s.vault.storage as _ListCountingStorage).root.path}/$path',
          );
          if (localOnly) {
            await s.vault.storage.writeText(path, '{"status":"local"}');
            await file.setLastModified(DateTime.utc(2020));
          } else {
            await file.setLastModified(DateTime.utc(2040));
            s.remote[path] = _remoteText('{"status":"remote"}');
          }
          final result = await NextcloudSync(_config(s.server)).sync(s.vault);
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
      late Map<String, _MutableRemoteFile> remote;
      final s = await synced(
        onBeforePut: (uploadedPath) {
          if (fail && uploadedPath == path) {
            remote[path] = _remoteText('{"status":"raced"}');
          }
        },
      );
      remote = s.remote;
      await s.vault.storage.writeText(path, '{"status":"local"}');
      remote[path] = _MutableRemoteFile(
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
        NextcloudSync(_config(s.server)).sync(s.vault),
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
          s.remote[path] = _remoteText('{"status":"queued"}');
          await NextcloudSync(
            _config(s.server),
            isWindows: false,
          ).sync(s.vault);
          final stat = await s.vault.storage.stat(path);
          s.remote[path] = _MutableRemoteFile(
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
            _config(s.server),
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
      s.remote['daily/2026/10/day.typ'] = _remoteText('changed daily');
      final result = await NextcloudSync(
        _config(s.server),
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
          _config(s.server),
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
        late Map<String, _MutableRemoteFile> remote;
        var armed = false;
        const path = 'daily/2026/10/day.typ';
        final s = await synced(
          omitPutEtag: true,
          onAfterPut: (uploadedPath) {
            if (armed && uploadedPath == path) {
              armed = false;
              remote[path] = _remoteText('peer edit after upload');
            }
          },
        );
        remote = s.remote;
        armed = true;
        await s.vault.saveNote(path, 'local upload');
        await NextcloudSync(_config(s.server)).sync(s.vault, pushOnly: true);
        final state =
            jsonDecode(
                  await s.vault.storage.readText('.anthorum/sync_state.json'),
                )
                as Map;
        expect(state['cursors'][path]['remoteEtag'], isNull);
        expect(s.metrics.listedFolders, isNotEmpty);
        final result = await NextcloudSync(_config(s.server)).sync(s.vault);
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
        final storage = _UnicodeStorage(insensitive: false);
        final vault = Vault.withStorage(storage);
        final remote = <String, _MutableRemoteFile>{};
        final metrics = _WebDavMetrics();
        final server = await _mutableWebDavServer(remote, metrics: metrics);
        addTearDown(() => server.close(force: true));
        await vault.ensureCreated();
        await vault.saveNote(nfc, 'original note');
        await NextcloudSync(_config(server)).sync(vault);
        final original = remote[nfc]!;
        metrics.puts = 0;
        await vault.saveNote(nfd, 'different local note');
        await expectLater(
          NextcloudSync(_config(server)).sync(vault, pushOnly: pushOnly),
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
        s.remote['daily/2026/10/day.typ'] = _remoteText(
          'remote independent edit',
        );
        final result = await NextcloudSync(
          _config(s.server),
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
      await NextcloudSync(_config(s.server)).sync(vault, pushOnly: true);
      expect(vault.hasPendingSyncWrites, isTrue);
      expect(
        utf8.decode(s.remote['daily/2026/10/day.typ']!.bytes),
        'first local edit',
      );
      await NextcloudSync(_config(s.server)).sync(vault, pushOnly: true);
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
        s.remote['daily/2026/10/day.typ'] = _remoteText('changed daily');
        final result = await NextcloudSync(
          _config(s.server),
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
      await NextcloudSync(_config(s.server)).sync(s.vault);
      expect(s.metrics.propfinds, 1);
      expect(s.metrics.depthInfinityPropfinds, 1);
    });

    test(
      'new-file PUT cannot overwrite a concurrently created remote',
      () async {
        final s = await synced();
        await s.vault.saveNote('notes/new.typ', 'local creation');
        s.remote['notes/new.typ'] = _remoteText('remote creation');
        final result = await NextcloudSync(
          _config(s.server),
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
        s.remote['notes/other.typ'] = _remoteText('peer edit');
        s.remote['notes/new.typ'] = _remoteText('peer creation');
        final result = await NextcloudSync(
          _config(s.server),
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
        final remote = <String, _MutableRemoteFile>{
          '_system/workers/mac.json': _remoteText('{"heartbeat":1}'),
        };
        final server = await _mutableWebDavServer(remote);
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
        await NextcloudSync(_config(server)).sync(vault);
        await NextcloudSync(_config(server)).sync(vault, trigger: 'poll');

        remote['_system/workers/mac.json'] = _remoteText('{"heartbeat":2}');
        storage.recursiveLists = 0;
        final result = await NextcloudSync(
          _config(server),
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
          s.remote[path] = _remoteText('{"revision":"old"}');
          await NextcloudSync(_config(s.server)).sync(s.vault);
          await s.vault.storage.delete(path);
          s.remote[path] = _remoteText('{"revision":"new"}');
          if (staleRecord) {
            await createSyncConflict(
              s.vault,
              path,
              localBytes: const [],
              remoteBytes: utf8.encode('{"revision":"old"}'),
            );
            expect(await loadSyncConflicts(s.vault), hasLength(1));
          }
          final result = await NextcloudSync(_config(s.server)).sync(s.vault);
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
            _config(s.server),
            isWindows: false,
          ).pollIsUnchanged(s.vault, dirty: false),
          isFalse,
        );
        final result = await NextcloudSync(
          _config(s.server),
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
            _config(s.server),
          ).sync(s.vault, trigger: 'poll');
          expect(cleanPoll.uploaded, 0);
          expect(storage.recursiveLists, 0);
          if (trigger == 'poll') {
            s.vault.lastFullSyncScan = DateTime.now().subtract(
              const Duration(minutes: 10),
            );
            expect(
              await NextcloudSync(
                _config(s.server),
              ).pollIsUnchanged(s.vault, dirty: false),
              isFalse,
            );
          }
          final result = await NextcloudSync(
            _config(s.server),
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
      final result = await NextcloudSync(_config(s.server)).sync(s.vault);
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
        s.remote['notes/other.typ'] = _remoteText('peer edit');
        final result = await NextcloudSync(
          _config(s.server),
        ).sync(s.vault, trigger: 'poll');
        expect(result.deletedRemote, 0);
        expect(s.remote.containsKey('notes/other.typ'), isTrue);
        expect(s.vault.syncScanIsFresh, isFalse);
        final next = await NextcloudSync(
          _config(s.server),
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
      await NextcloudSync(_config(s.server)).sync(s.vault, trigger: 'poll');
      expect(storage.recursiveLists, 1);
    });

    for (final pollBetween in [false, true]) {
      test('a pushed new page deleted on the server leaves on the next poll '
          '(A24 W45.21, poll between: $pollBetween)', () async {
        final s = await synced();
        const path = 'notes/fresh.typ';
        await s.vault.saveNote(path, 'new page');
        final push = await NextcloudSync(
          _config(s.server),
        ).sync(s.vault, trigger: 'autosave', pushOnly: true);
        expect(push.uploaded, 1);
        if (pollBetween) {
          await NextcloudSync(_config(s.server)).sync(s.vault, trigger: 'poll');
        }
        s.remote.remove(path);
        final poll = await NextcloudSync(
          _config(s.server),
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
      s.remote['daily/2026/10/day.typ'] = _remoteText('changed daily');
      final result = await NextcloudSync(
        _config(s.server),
        isWindows: false,
      ).sync(s.vault);
      expect(s.metrics.listedFolders, isNot(contains('notes/')));
      expect(result.deletedLocal, 0);
      expect(await s.vault.readText('notes/other.typ'), 'base other');
      s.folderEtags.clear();
      s.remote['daily/2026/10/day.typ'] = _remoteText('changed again');
      final next = await NextcloudSync(
        _config(s.server),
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
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_selfupload_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await NextcloudSync(_config(server)).sync(vault);

    Future<File> write(String relative, String body) async {
      final file = File('${dir.path}/$relative');
      await file.parent.create(recursive: true);
      await file.writeAsString(body);
      return file;
    }

    await write('_system/reading/device-a.json', '{"schema":1,"notes":{}}');
    await write('${Vault.indexDonorsPath}/device-a.json', '{"schema":1}');
    final bookkeeping = await NextcloudSync(_config(server)).sync(vault);

    expect(bookkeeping.uploaded, 2, reason: 'both files reached the server');
    expect(bookkeeping.uploadedContent, 0);
    expect(bookkeeping.requiresIndexRefresh, isFalse);

    await write('notes/dropped-in.typ', 'added outside the app');
    final content = await NextcloudSync(_config(server)).sync(vault);

    expect(content.uploadedContent, greaterThan(0));
    expect(content.requiresIndexRefresh, isFalse);

    // The same asymmetry on the way in: a peer's donor and reading file arrive
    // constantly (one per device, rewritten after every scan), and pulling them
    // says nothing about vault content either. The reading file still has to be
    // reloaded — just without dragging a rescan along.
    remote['_system/index/device-b.json'] = _MutableRemoteFile(
      bytes: utf8.encode('{"schema":1,"peer":true}'),
      etag: '"peer-donor"',
      modified: DateTime.now().toUtc().add(const Duration(seconds: 1)),
    );
    remote['_system/reading/device-b.json'] = _MutableRemoteFile(
      bytes: utf8.encode('{"schema":1,"recent":[]}'),
      etag: '"peer-reading"',
      modified: DateTime.now().toUtc().add(const Duration(seconds: 1)),
    );
    final peer = await NextcloudSync(_config(server)).sync(vault);

    expect(peer.downloaded, 2);
    expect(peer.downloadedContent, 0);
    expect(peer.downloadedReadingState, isTrue);
    expect(peer.requiresIndexRefresh, isFalse);
  });

  test('Nextcloud config accepts local debug secret schema', () {
    final config = NextcloudConfig.fromJson({
      'url': 'https://cloud.example/',
      'username': 'alice',
      'password': 'secret',
    });

    expect(config.serverUrl, 'https://cloud.example/');
    expect(config.rootUri.toString(), contains('/remote.php/dav/files/alice/'));
  });

  test('Nextcloud root URL uses embedded WebDAV endpoint', () {
    const config = NextcloudConfig(
      serverUrl: 'https://cloud.example/',
      username: 'alice',
      password: 'secret',
    );

    expect(
      config.rootUri.toString(),
      'https://cloud.example/remote.php/dav/files/alice/TyLogVault/',
    );
  });

  test('Nextcloud direct WebDAV URL is accepted', () {
    const config = NextcloudConfig(
      serverUrl: 'https://cloud.example/remote.php/dav/files/alice/TyLogVault',
      username: 'alice',
      password: 'secret',
    );

    expect(
      config.rootUri.toString(),
      'https://cloud.example/remote.php/dav/files/alice/TyLogVault/',
    );
  });

  test('generic WebDAV uses the configured URL as its root', () {
    const config = NextcloudConfig(
      serverUrl: 'https://dav.example.test/remote.php/dav/files/alice',
      username: 'alice',
      password: 'secret',
      kind: 'webdav',
    );

    expect(config.isReady, isTrue);
    expect(
      config.rootUri.toString(),
      'https://dav.example.test/remote.php/dav/files/alice/',
    );
    expect(NextcloudConfig.fromJson(config.toJson()).kind, 'webdav');
  });

  test('plain WebDAV URL lists and syncs the fixture vault', () async {
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote, root: '/dav/vault/');
    final sourceDir = await Directory.systemTemp.createTemp('webdav-source-');
    final peerDir = await Directory.systemTemp.createTemp('webdav-peer-');
    addTearDown(() => server.close(force: true));
    addTearDown(() => deleteTempDir(sourceDir));
    addTearDown(() => deleteTempDir(peerDir));
    final source = Vault(sourceDir);
    await source.ensureCreated();
    await source.saveNote('notes/plain.typ', 'plain WebDAV');

    await NextcloudSync(_webdavConfig(server)).sync(source);
    final peer = Vault(peerDir);
    await peer.ensureCreated();
    await NextcloudSync(_webdavConfig(server)).sync(peer);

    expect(await peer.storage.readText('notes/plain.typ'), 'plain WebDAV');
  });

  test(
    'generic WebDAV sends a large file with one PUT (no chunking endpoint)',
    () async {
      final remote = <String, _MutableRemoteFile>{};
      var largePuts = 0;
      final server = await _mutableWebDavServer(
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

      await NextcloudSync(_webdavConfig(server)).sync(vault);

      expect(largePuts, 1);
    },
  );

  test('Nextcloud remote folder is persisted and used', () {
    const config = NextcloudConfig(
      serverUrl: 'https://cloud.example/',
      username: 'alice',
      password: 'secret',
      remoteFolder: 'Research/TyLog',
    );

    final restored = NextcloudConfig.fromJson(config.toJson());
    expect(restored.remoteFolder, 'Research/TyLog');
    expect(
      restored.rootUri.toString(),
      'https://cloud.example/remote.php/dav/files/alice/Research/TyLog/',
    );
  });

  test('initial setup maps all local and cloud combinations', () {
    expect(
      initialSyncModeFor(localHasData: false, remoteHasData: false),
      InitialSyncMode.safeMerge,
    );
    expect(
      initialSyncModeFor(localHasData: true, remoteHasData: false),
      InitialSyncMode.uploadLocal,
    );
    expect(
      initialSyncModeFor(localHasData: false, remoteHasData: true),
      InitialSyncMode.downloadRemote,
    );
    expect(
      initialSyncModeFor(localHasData: true, remoteHasData: true),
      InitialSyncMode.safeMerge,
    );
  });

  test(
    'setup inspection distinguishes local and remote vault states',
    () async {
      final dir = await Directory.systemTemp.createTemp('anthorum_preflight_');
      final remote = <String, _MutableRemoteFile>{};
      final server = await _mutableWebDavServer(remote);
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
        (await NextcloudSync(_config(missingServer)).inspectRemoteVault()).kind,
        RemoteVaultKind.missing,
      );
      expect(
        (await NextcloudSync(_config(server)).inspectRemoteVault()).kind,
        RemoteVaultKind.empty,
      );

      remote['other.txt'] = _remoteText('unrelated');
      expect(
        (await NextcloudSync(_config(server)).inspectRemoteVault()).kind,
        RemoteVaultKind.nonVault,
      );

      remote
        ..clear()
        ..['_system/tylog.typ'] = _remoteText('helper')
        ..['notes/cloud.typ'] = _remoteText('cloud note');
      final valid = await NextcloudSync(_config(server)).inspectRemoteVault();
      expect(valid.kind, RemoteVaultKind.validVault);
      expect(valid.userFileCount, 1);

      await vault.storage.writeText(starter, 'edited starter');
      expect((await inspectLocalSync(vault)).userFileCount, 1);
    },
  );

  test(
    'initial sync modes cover the four local and cloud combinations',
    () async {
      Future<({Vault vault, Directory dir, String starter})> freshVault(
        String name,
      ) async {
        final dir = await Directory.systemTemp.createTemp(name);
        final vault = Vault(dir);
        await vault.ensureCreated();
        final starter = await vault.todayNote(DateTime(2026, 7, 14));
        await vault.storage.writeText(starter, emptyDailyTemplate(starter)!);
        return (vault: vault, dir: dir, starter: starter);
      }

      final empty = await freshVault('anthorum_initial_empty_');
      final emptyRemote = <String, _MutableRemoteFile>{};
      final emptyServer = await _mutableWebDavServer(emptyRemote);
      final localOnly = await freshVault('anthorum_initial_upload_');
      await localOnly.vault.storage.writeText('notes/local.typ', 'local note');
      final uploadRemote = <String, _MutableRemoteFile>{
        '_system/tylog.typ': _remoteBytes(
          await localOnly.vault.storage.readBytes('_system/tylog.typ'),
        ),
      };
      final uploadServer = await _mutableWebDavServer(uploadRemote);
      final cloudOnly = await freshVault('anthorum_initial_download_');
      final helper = await cloudOnly.vault.storage.readBytes(
        '_system/tylog.typ',
      );
      final downloadRemote = <String, _MutableRemoteFile>{
        '_system/tylog.typ': _remoteBytes(helper),
        'notes/cloud.typ': _remoteText('cloud note'),
      };
      final downloadServer = await _mutableWebDavServer(downloadRemote);
      final both = await freshVault('anthorum_initial_merge_');
      await both.vault.storage.writeText('notes/local.typ', 'local only');
      await both.vault.storage.writeText('notes/both.typ', 'local version');
      final mergeHelper = await both.vault.storage.readBytes(
        '_system/tylog.typ',
      );
      final mergeRemote = <String, _MutableRemoteFile>{
        '_system/tylog.typ': _remoteBytes(mergeHelper),
        'notes/cloud.typ': _remoteText('cloud only'),
        'notes/both.typ': _remoteText('cloud version'),
      };
      final mergeServer = await _mutableWebDavServer(mergeRemote);
      addTearDown(() async {
        for (final server in [
          emptyServer,
          uploadServer,
          downloadServer,
          mergeServer,
        ]) {
          await server.close(force: true);
        }
        for (final dir in [empty.dir, localOnly.dir, cloudOnly.dir, both.dir]) {
          await dir.delete(recursive: true);
        }
      });

      final created = await NextcloudSync(
        _config(emptyServer),
      ).sync(empty.vault, initialMode: InitialSyncMode.safeMerge);
      expect(created.deletedLocal + created.deletedRemote, 0);
      expect(emptyRemote, contains('_system/tylog.typ'));

      final uploaded = await NextcloudSync(
        _config(uploadServer),
      ).sync(localOnly.vault, initialMode: InitialSyncMode.uploadLocal);
      expect(uploaded.deletedLocal + uploaded.deletedRemote, 0);
      expect(utf8.decode(uploadRemote['notes/local.typ']!.bytes), 'local note');

      final downloaded = await NextcloudSync(
        _config(downloadServer),
      ).sync(cloudOnly.vault, initialMode: InitialSyncMode.downloadRemote);
      expect(downloaded.deletedRemote, 0);
      expect(
        await cloudOnly.vault.storage.readText('notes/cloud.typ'),
        'cloud note',
      );
      expect(await cloudOnly.vault.storage.exists(cloudOnly.starter), isFalse);

      final merged = await NextcloudSync(
        _config(mergeServer),
      ).sync(both.vault, initialMode: InitialSyncMode.safeMerge);
      expect(merged.conflicts, 1);
      expect(merged.deletedLocal + merged.deletedRemote, 0);
      expect(
        await both.vault.storage.readText('notes/cloud.typ'),
        'cloud only',
      );
      expect(utf8.decode(mergeRemote['notes/local.typ']!.bytes), 'local only');
      expect(
        (await loadSyncConflicts(both.vault)).single.path,
        'notes/both.typ',
      );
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
    final remote = <String, _MutableRemoteFile>{
      '_system/tylog.typ': _remoteText('helper'),
      for (var index = 0; index < 30; index++)
        'notes/${index.toString().padLeft(2, '0')}.typ': _remoteText(
          'remote $index',
        ),
    };
    final server = await _mutableWebDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_cadence_');
    final storage = _CheckpointCountingStorage(dir);
    final vault = Vault.withStorage(storage);
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    await vault.ensureCreated();

    await NextcloudSync(
      _config(server),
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

  test(
    'interrupted initial sync checkpoints and resumes completed files',
    () async {
      final remote = <String, _MutableRemoteFile>{
        '_system/tylog.typ': _remoteText('helper'),
        for (var index = 0; index < 14; index++)
          'notes/${index.toString().padLeft(2, '0')}.typ': _remoteText(
            'remote $index',
          ),
      };
      final gets = <String, int>{};
      final server = await _mutableWebDavServer(
        remote,
        interruptGetOnce: 'notes/11.typ',
        getCounts: gets,
      );
      // Disable transient retries so the interruption aborts this run and the
      // checkpoint/resume path is what gets exercised.
      NextcloudSync.connectionRetryDelays = const [];
      final changed = <String>[];
      final dir = await Directory.systemTemp.createTemp('anthorum_checkpoint_');
      final storage = _CheckpointCountingStorage(dir);
      final vault = Vault.withStorage(storage);
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      await vault.ensureCreated();
      await vault.todayNote(DateTime(2026, 7, 14));

      await expectLater(
        NextcloudSync(
          _config(server),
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

      await NextcloudSync(_config(server)).sync(vault, trigger: 'retry');

      expect(gets['notes/00.typ'], 1);
      expect(gets['notes/10.typ'], 1);
      expect(gets['notes/11.typ'], 2);
      expect(await vault.storage.readText('notes/13.typ'), 'remote 13');
    },
  );

  test('steady-state second sync writes sync_state.json zero times', () async {
    // Empty remote: the first sync uploads the vault's own starter
    // content (including the real `_system/tylog.typ`, not a stand-in),
    // so nothing conflicts and the second sync is genuinely steady-state.
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_dirty_gate_');
    final storage = _CheckpointCountingStorage(dir);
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
    await NextcloudSync(_config(server)).sync(vault);
    await NextcloudSync(_config(server)).sync(vault, trigger: 'poll');
    storage.checkpointWrites = 0;

    final result = await NextcloudSync(
      _config(server),
    ).sync(vault, trigger: 'poll');

    expect(result.uploaded, 0);
    expect(result.downloaded, 0);
    expect(result.conflicts, 0);
    expect(storage.checkpointWrites, 0);
  });

  test(
    'no-change shortcut probes the root etag instead of listing the tree',
    () async {
      final remote = <String, _MutableRemoteFile>{
        'notes/a.typ': _remoteText('note a'),
      };
      final metrics = _WebDavMetrics();
      final server = await _mutableWebDavServer(remote, metrics: metrics);
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_shortcut_noop_',
      );
      final storage = _CheckpointCountingStorage(dir);
      final vault = Vault.withStorage(storage);
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      await vault.ensureCreated();
      // Bootstrap, then one settling run so the persisted root etag reflects
      // the bootstrap's own uploads (see comment in the checkpoint test above).
      await NextcloudSync(_config(server)).sync(vault);
      await NextcloudSync(_config(server)).sync(vault, trigger: 'poll');

      metrics
        ..depthZeroPropfinds = 0
        ..depthInfinityPropfinds = 0;
      storage.checkpointWrites = 0;

      final result = await NextcloudSync(
        _config(server),
      ).sync(vault, trigger: 'poll');

      expect(metrics.depthZeroPropfinds, 1);
      expect(metrics.depthInfinityPropfinds, 0);
      expect(storage.checkpointWrites, 0);
      expect(result.uploaded, 0);
      expect(result.downloaded, 0);
      expect(result.skipped, 0);
      expect(result.conflicts, 0);
      final events = await _traceEvents(vault);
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
      final remote = <String, _MutableRemoteFile>{
        'notes/a.typ': _remoteText('note a'),
      };
      final metrics = _WebDavMetrics();
      final server = await _mutableWebDavServer(remote, metrics: metrics);
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_shortcut_remote_change_',
      );
      final vault = Vault(dir);
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      await vault.ensureCreated();
      await NextcloudSync(_config(server), isWindows: false).sync(vault);

      // Simulates another client editing the file directly: the collection
      // etag (derived from current file state) changes along with it, so
      // the probe must catch this without us bumping anything by hand.
      remote['notes/a.typ'] = _remoteText('note a v2');
      metrics
        ..depthZeroPropfinds = 0
        ..depthInfinityPropfinds = 0;

      final result = await NextcloudSync(
        _config(server),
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
      final remote = <String, _MutableRemoteFile>{
        'notes/a.typ': _remoteText('note a'),
      };
      final metrics = _WebDavMetrics();
      final server = await _mutableWebDavServer(remote, metrics: metrics);
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_shortcut_local_change_',
      );
      final vault = Vault(dir);
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      await vault.ensureCreated();
      await NextcloudSync(_config(server), isWindows: false).sync(vault);

      // The remote is untouched (the probe would match) but the local file
      // changed; the shortcut must still fall through to a full run rather
      // than risk skipping a real edit.
      await vault.storage.writeText('notes/a.typ', 'edited locally');
      metrics
        ..depthZeroPropfinds = 0
        ..depthInfinityPropfinds = 0;

      final result = await NextcloudSync(
        _config(server),
        isWindows: false,
      ).sync(vault, trigger: 'resume');

      expect(metrics.depthZeroPropfinds, 1);
      expect(metrics.depthInfinityPropfinds, 0);
      expect(metrics.listedFolders, contains('notes/'));
      expect(result.uploaded, 1);
      expect(utf8.decode(remote['notes/a.typ']!.bytes), 'edited locally');
    },
  );

  test(
    'a download never overwrites a local file changed outside the app',
    () async {
      final remote = <String, _MutableRemoteFile>{
        'notes/a.typ': _remoteText('note a'),
      };
      final metrics = _WebDavMetrics();
      final server = await _mutableWebDavServer(remote, metrics: metrics);
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_outside_write_',
      );
      final vault = Vault(dir);
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      await vault.ensureCreated();
      await NextcloudSync(_config(server)).sync(vault);

      // A peer wrote the file directly (e.g. another app), keeping the file's
      // size and last-modified time so a cached local scan sees it unchanged.
      final file = File('${dir.path}/notes/a.typ');
      final stamp = await file.lastModified();
      await file.writeAsString('note b');
      await file.setLastModified(stamp);

      // The remote now also changed to a third version.
      remote['notes/a.typ'] = _remoteText('note c');
      metrics
        ..depthZeroPropfinds = 0
        ..depthInfinityPropfinds = 0;

      final result = await NextcloudSync(
        _config(server),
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
      final remote = <String, _MutableRemoteFile>{
        '_system/tylog.typ': _remoteText('helper'),
        'notes/cloud.typ': _remoteText('cloud note'),
        '_system/reading/a7b7c8e38457f660.json': _remoteText(body),
      };
      final server = await _mutableWebDavServer(remote, gzipGets: true);
      final dir = await Directory.systemTemp.createTemp('anthorum_gzip_');
      final vault = Vault(dir);
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      await vault.ensureCreated();

      final result = await NextcloudSync(
        _config(server),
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
        final next = await NextcloudSync(_config(server)).sync(vault);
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
    final remote = <String, _MutableRemoteFile>{
      '_system/tylog.typ': _remoteText('helper'),
      'notes/locked.typ': _remoteText('locked note'),
    };
    final server = await _mutableWebDavServer(
      remote,
      lockGetOnce: 'notes/locked.typ',
    );
    final dir = await Directory.systemTemp.createTemp('anthorum_locked_');
    final vault = Vault(dir);
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    await vault.ensureCreated();

    final result = await NextcloudSync(
      _config(server),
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
    final remote = <String, _MutableRemoteFile>{
      '_system/tylog.typ': _remoteText('helper'),
      'notes/locked.typ': _remoteText('locked note'),
    };
    final server = await _mutableWebDavServer(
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
        _config(server),
      ).sync(vault, initialMode: InitialSyncMode.downloadRemote),
      throwsA(
        isA<WebDavStatusException>().having((e) => e.statusCode, 'status', 502),
      ),
    );
    expect(await vault.storage.exists('notes/locked.typ'), isFalse);

    final result = await NextcloudSync(
      _config(server),
    ).sync(vault, initialMode: InitialSyncMode.downloadRemote);

    expect(result.downloaded, remote.length);
    expect(await vault.storage.readText('notes/locked.typ'), 'locked note');
  });

  test(
    'on Windows a remote name Windows cannot store is skipped, never deleted remotely',
    () async {
      const unstoreablePath = 'notes/a: b.typ';
      final remote = <String, _MutableRemoteFile>{
        '_system/tylog.typ': _remoteText('helper'),
        unstoreablePath: _remoteText('unstoreable note'),
        'notes/ok.typ': _remoteText('ok note'),
      };
      final deleteRequests = <String>[];
      final server = await _mutableWebDavServer(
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
        _config(server),
        isWindows: true,
      ).sync(vault, initialMode: InitialSyncMode.downloadRemote);

      expect(await vault.storage.exists('notes/ok.typ'), isTrue);
      expect(await vault.storage.exists(unstoreablePath), isFalse);
      expect(firstResult.skippedPaths, [unstoreablePath]);

      deleteRequests.clear();
      final secondResult = await NextcloudSync(
        _config(server),
        isWindows: true,
      ).sync(vault);

      expect(deleteRequests, isNot(contains(unstoreablePath)));
      expect(remote, contains(unstoreablePath));
      expect(secondResult.skippedPaths, [unstoreablePath]);
    },
  );

  test('a transient abort during folder preparation is retried', () async {
    final remote = <String, _MutableRemoteFile>{
      '_system/tylog.typ': _remoteText('helper'),
      'notes/cloud.typ': _remoteText('cloud note'),
    };
    final server = await _mutableWebDavServer(remote, interruptMkcolOnce: true);
    final dir = await Directory.systemTemp.createTemp('anthorum_mkcol_abort_');
    final vault = Vault(dir);
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    await vault.ensureCreated();

    final result = await NextcloudSync(
      _config(server),
    ).sync(vault, initialMode: InitialSyncMode.downloadRemote);

    expect(result.downloaded, remote.length);
    expect(await vault.storage.readText('notes/cloud.typ'), 'cloud note');
  });

  test(
    'a transient mid-transfer abort is retried within the same run',
    () async {
      final remote = <String, _MutableRemoteFile>{
        '_system/tylog.typ': _remoteText('helper'),
        for (var index = 0; index < 5; index++)
          'notes/$index.typ': _remoteText('remote $index'),
      };
      final gets = <String, int>{};
      final server = await _mutableWebDavServer(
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
        _config(server),
      ).sync(vault, initialMode: InitialSyncMode.downloadRemote);

      expect(result.downloaded, remote.length);
      expect(gets['notes/3.typ'], 2);
      expect(await vault.storage.readText('notes/3.typ'), 'remote 3');
    },
  );

  test(
    'resumed bootstrap with many cursor-less files uses the ZIP archive',
    () async {
      final remote = <String, _MutableRemoteFile>{
        '_system/tylog.typ': _remoteText('helper'),
      };
      final metrics = _WebDavMetrics();
      final server = await _mutableWebDavServer(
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
        _config(server),
      ).sync(vault, initialMode: InitialSyncMode.safeMerge);
      final getsAfterBootstrap = metrics.individualGets;

      // The bulk of the vault arrives later (interrupted bootstrap on another
      // run, or another device uploaded) — a plain startup sync should fetch it
      // as one archive instead of a per-file GET crawl.
      for (var index = 0; index < 40; index++) {
        remote['articles/$index.typ'] = _remoteText('article $index\n' * 50);
      }
      final result = await NextcloudSync(_config(server)).sync(vault);

      expect(result.downloaded, 40);
      expect(metrics.archiveGets, 1);
      expect(metrics.individualGets, getsAfterBootstrap);
      expect(
        await vault.storage.readText('articles/39.typ'),
        'article 39\n' * 50,
      );
    },
  );

  test('a conflict between two programs on this device waits for the person, '
      'and the server gets nothing until then', () async {
    const path = 'notes/plan.typ';
    final remote = <String, _MutableRemoteFile>{path: _remoteText('first')};
    final server = await _mutableWebDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_local_conf_');
    final vault = Vault(dir);
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    await vault.ensureCreated();
    Future<void> sync() => NextcloudSync(_config(server)).sync(vault);
    String onServer() => utf8.decode(remote[path]!.bytes);
    await sync();
    // The server's text is one this device knows from before.
    await vault.saveNote(path, 'second');
    await sync();
    expect(onServer(), contains('second'));

    await vault.saveNote(path, 'typed');
    await createSyncConflict(
      vault,
      path,
      localBytes: utf8.encode('typed'),
      remoteBytes: utf8.encode('from another program'),
      local: true,
    );
    for (var pass = 0; pass < 2; pass++) {
      await sync();
      final conflict = (await loadSyncConflicts(vault)).single;
      expect(conflict.local, isTrue);
      expect(
        await vault.storage.readText(conflict.remoteSnapshot!),
        'from another program',
      );
      expect(onServer(), contains('second'));
    }

    await endSyncConflict(vault, path);
    await sync();
    expect(await loadSyncConflicts(vault), isEmpty);
    expect(onServer(), contains('typed'));
  });

  test('a server address without a folder syncs, archive or not', () async {
    final remote = <String, _MutableRemoteFile>{
      '_system/tylog.typ': _remoteText('helper'),
      for (var index = 0; index < 40; index++)
        'articles/$index.typ': _remoteText('article $index'),
    };
    final metrics = _WebDavMetrics();
    final server = await _mutableWebDavServer(
      remote,
      serveArchive: true,
      metrics: metrics,
      root: '/',
    );
    final dir = await Directory.systemTemp.createTemp('anthorum_bare_root_');
    final vault = Vault(dir);
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    await vault.ensureCreated();
    final sync = NextcloudSync(
      NextcloudConfig(
        serverUrl: 'http://${server.address.address}:${server.port}/',
        username: 'alice',
        password: 'secret',
        kind: 'webdav',
      ),
    );
    await sync.sync(vault, initialMode: InitialSyncMode.downloadRemote);

    expect(metrics.archiveGets, 1);
    expect(await vault.storage.readText('articles/39.typ'), 'article 39');
  });

  test('legacy state upgrades and a different remote resets cursors', () async {
    final server = await _webDavServer(remoteContent: 'remote note');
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
    await _seedCursor(vault, 'daily/2026/07/note.typ', note, '"remote-1"');

    await NextcloudSync(_config(server)).sync(vault);
    final upgraded =
        jsonDecode(await vault.storage.readText('.anthorum/sync_state.json'))
            as Map<String, Object?>;
    expect(upgraded['schema'], 2);
    expect(upgraded['remoteKey'], isA<String>());

    await vault.storage.writeText(
      '.anthorum/sync_state.json',
      jsonEncode({...upgraded, 'remoteKey': 'different-remote'}),
    );
    final result = await NextcloudSync(_config(server)).sync(vault);
    expect(result.conflicts, 1);
  });

  test(
    'a legacy state file is bound to this server on the first pass',
    () async {
      // A file written before `schema`/`remoteKey` existed is accepted, not
      // discarded - that migration is deliberate. But it is unbound: nothing in
      // it says which server its cursors describe. The pass now rewrites it, so
      // the ambiguity lasts one pass rather than until something else changes.
      final server = await _webDavServer(remoteContent: 'remote note');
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
      await _seedCursor(vault, 'daily/2026/07/note.typ', note, '"remote-1"');
      final seeded =
          jsonDecode(await vault.storage.readText('.anthorum/sync_state.json'))
              as Map<String, Object?>;
      expect(seeded['remoteKey'], isNull, reason: 'the legacy shape');

      await NextcloudSync(_config(server)).sync(vault, trigger: 'poll');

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

  test('article requests upload and worker status downloads', () async {
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote);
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
      _config(server),
    ).sync(vault, initialMode: InitialSyncMode.uploadLocal);
    expect(utf8.decode(remote[path]!.bytes), queued);
    const processing = '{"url":"https://example.org/a","status":"processing"}';
    remote[path] = _remoteText(processing);
    await NextcloudSync(_config(server)).sync(vault);
    expect(await vault.storage.readText(path), processing);
  });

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

  test('embedded sync yields to a desktop-managed Nextcloud folder', () {
    expect(
      isNextcloudManagedVault(
        Directory('/home/alice/Nextcloud/TyLogVault'),
        environment: {'HOME': '/home/alice'},
        desktop: true,
      ),
      isTrue,
    );
    expect(
      isNextcloudManagedVault(
        Directory('/data/TyLogVault'),
        environment: {'HOME': '/home/alice'},
        desktop: true,
      ),
      isFalse,
    );
    expect(
      isNextcloudManagedVault(
        Directory('/home/alice/Nextcloud/TyLogVault'),
        environment: {'HOME': '/home/alice'},
        desktop: false,
      ),
      isFalse,
    );
  });

  test('empty remote note is repaired from the local note', () async {
    final uploads = <Map<String, Object?>>[];
    final server = await _webDavServer(uploads: uploads);
    final dir = await Directory.systemTemp.createTemp('anthorum_empty_remote_');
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

    final result = await NextcloudSync(
      _config(server),
    ).sync(vault, trigger: 'test');

    expect(await note.readAsString(), 'keep local');
    expect(result.conflicts, 0);
    expect(result.uploaded, greaterThanOrEqualTo(1));
    expect(result.repaired, 1);
    expect(
      await note.parent
          .list()
          .where((file) => file.path.contains('.remote-conflict-'))
          .length,
      0,
    );
    final noteUpload = uploads.singleWhere(
      (upload) => upload['body'] == 'keep local',
    );
    expect(noteUpload['contentLength'], 10);
    expect(noteUpload['ifMatch'], '"remote-1"');
    expect(noteUpload['xHash'], 'sha256');
    // Nextcloud Desktop's checksum types are case-sensitive; a lowercase
    // type makes it silently refuse to sync the file.
    expect(noteUpload['checksum'], startsWith('SHA256:'));
  });

  test('identical local and remote changes do not create a conflict', () async {
    final server = await _webDavServer(
      remoteContent: 'same note',
      remoteModified: DateTime.utc(2025),
    );
    final dir = await Directory.systemTemp.createTemp('anthorum_same_content_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    final note = File('${dir.path}/daily/2026/07/note.typ');
    await note.parent.create(recursive: true);
    await note.writeAsString('same note');
    await note.setLastModified(DateTime.utc(2025));

    final result = await NextcloudSync(_config(server)).sync(vault);

    expect(result.conflicts, 0);
    expect(result.repaired, 1);
    expect(
      await note.parent
          .list()
          .where((file) => file.path.contains('.remote-conflict-'))
          .isEmpty,
      isTrue,
    );
  });

  // Android hands the app a GPS-redacted read of a photo whose bytes on disk
  // are intact, so a geotagged image looks changed on the device forever. It
  // conflicts, resolving does not help because the next read is redacted again,
  // and "keep this device version" would upload the redacted copy and destroy
  // the coordinates on the server. Confirmed on a real device: on-disk bytes
  // and server bytes had the same SHA-256; only the app's read differed.
  test('a GPS-redacted photo is not a conflict', () async {
    List<int> jpeg(List<int> gps) => [
      0xFF, 0xD8,
      0xFF, 0xE1, 0x00, 0x06, 0x45, 0x78, ...gps, // APP1 with/without coords
      0xFF, 0xDB, 0x00, 0x06, 0x00, 0x01, 0x02, 0x03,
      0xFF, 0xDA, 0x00, 0x04, 0x01, 0x00, 7, 7, 7, 7,
      0xFF, 0xD9,
    ];
    final onServer = jpeg([0x4E, 0x57]); // N, W
    final asDeviceReadsIt = jpeg([0x00, 0x00]); // redacted by Android

    final server = await _webDavServer(
      remoteBytes: onServer,
      remoteModified: DateTime.utc(2025),
      propfindBody:
          '<d:multistatus xmlns:d="DAV:"><d:response>'
          '<d:href>/remote.php/dav/files/alice/TyLogVault/assets/logseq/photo.jpg</d:href>'
          '<d:propstat><d:prop><d:getlastmodified>'
          '${HttpDate.format(DateTime.utc(2030))}'
          '</d:getlastmodified><d:getetag>"remote-1"</d:getetag>'
          '<d:getcontentlength>${onServer.length}</d:getcontentlength>'
          '</d:prop></d:propstat>'
          '</d:response></d:multistatus>',
    );
    final dir = await Directory.systemTemp.createTemp('anthorum_exif_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    final photo = File('${dir.path}/assets/logseq/photo.jpg');
    await photo.parent.create(recursive: true);
    await photo.writeAsBytes(asDeviceReadsIt);
    await photo.setLastModified(DateTime.utc(2025));

    final result = await NextcloudSync(_config(server)).sync(vault);

    expect(onServer.length, asDeviceReadsIt.length, reason: 'same size');
    expect(onServer, isNot(asDeviceReadsIt), reason: 'but different bytes');
    expect(result.conflicts, 0, reason: 'same picture, different metadata');
    // The photo itself must be untouched on both sides: not conflicted, and not
    // pushed over the original with the redacted copy. (Other uploads in this
    // result are the vault's own managed files on a first sync.)
    expect(await photo.readAsBytes(), asDeviceReadsIt);
    expect(
      await photo.parent
          .list()
          .where((entry) => entry.path.contains('conflict'))
          .isEmpty,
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

  test('legacy identical and empty conflict copies are cleaned', () async {
    final server = await _webDavServer(remoteContent: 'keep note');
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_old_conflicts_',
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    final note = File('${dir.path}/daily/2026/07/note.typ');
    await note.parent.create(recursive: true);
    await note.writeAsString('keep note');
    await File('${note.path}.remote-conflict-1').writeAsString('keep note');
    await File('${note.path}.remote-conflict-2').writeAsString('');

    final result = await NextcloudSync(_config(server)).sync(vault);

    expect(result.repaired, greaterThanOrEqualTo(2));
    expect(
      await note.parent
          .list()
          .where((file) => file.path.contains('.remote-conflict-'))
          .isEmpty,
      isTrue,
    );
  });

  test('HTTP 412 preserves local and remote versions', () async {
    final server = await _webDavServer(
      remoteContent: 'remote note',
      remoteModified: DateTime.utc(2020),
      putStatus: HttpStatus.preconditionFailed,
    );
    final dir = await Directory.systemTemp.createTemp('anthorum_precondition_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    final note = File('${dir.path}/daily/2026/07/note.typ');
    await note.parent.create(recursive: true);
    await note.writeAsString('local note');
    await note.setLastModified(DateTime.utc(2030));

    final result = await NextcloudSync(_config(server)).sync(vault);

    expect(await note.readAsString(), 'local note');
    expect(result.conflicts, 1);
    final conflict = (await loadSyncConflicts(vault)).single;
    expect(
      await vault.storage.readText(conflict.remoteSnapshot!),
      'remote note',
    );

    final retry = await NextcloudSync(_config(server)).sync(vault);
    expect(retry.downloaded, 0);
    expect(await note.readAsString(), 'local note');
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
      final server = await _webDavServer(remoteContent: 'remote note');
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

      final result = await NextcloudSync(_config(server)).sync(vault);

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
      final server = await _webDavServer(remoteContent: 'same note');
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

      final result = await NextcloudSync(_config(server)).sync(vault);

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
      final server = await _webDavServer();
      final dir = await Directory.systemTemp.createTemp('anthorum_bad_schema_');
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      await vault.storage.writeText('.anthorum/sync_state.json', state.value);

      await NextcloudSync(_config(server)).sync(vault);

      expect(
        (await vault.storage.list(
          path: '.anthorum',
        )).where((file) => file.path.contains('sync_state.corrupt-')).length,
        1,
      );
      final events = await _traceEvents(vault);
      expect(
        events.map((event) => event['event']),
        contains('state-recovered'),
      );
    });
  }

  test(
    'failed recovery replaces corrupt state with a resumable checkpoint',
    () async {
      final broken = await _webDavServer(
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
        NextcloudSync(_config(broken)).sync(vault),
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
      healthy = await _webDavServer(remoteContent: 'remote note');
      final result = await NextcloudSync(_config(healthy)).sync(vault);

      expect(result.conflicts, 1);
      expect(await note.readAsString(), 'local note');
    },
  );

  test('recovery still transfers files that exist on only one side', () async {
    final remote = <String, _MutableRemoteFile>{
      'daily/2026/07/remote.typ': _MutableRemoteFile(
        bytes: utf8.encode('remote only'),
        etag: '"remote"',
        modified: DateTime.utc(2030),
      ),
    };
    final server = await _mutableWebDavServer(remote);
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

    final result = await NextcloudSync(_config(server)).sync(vault);

    expect(result.uploaded, greaterThan(0));
    expect(result.downloaded, greaterThan(0));
    expect(result.conflicts, 0);
    expect(utf8.decode(remote['notes/local.typ']!.bytes), 'local only');
  });

  test('invalid remote metadata reports a WebDAV protocol error', () async {
    final server = await _webDavServer(remoteModifiedValue: 'not-a-date');
    final dir = await Directory.systemTemp.createTemp('anthorum_bad_propfind_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    await expectLater(
      NextcloudSync(_config(server)).sync(Vault(dir)),
      throwsA(
        isA<HttpException>().having(
          (error) => error.message,
          'message',
          contains('PROPFIND invalid file metadata'),
        ),
      ),
    );
    final events = await _traceEvents(Vault(dir));
    expect(events.last['event'], 'failed');
    expect(events.last['stage'], 'list-remote');
    expect(jsonEncode(events), isNot(contains('secret')));
  });

  test('a stalled PROPFIND body times out instead of hanging', () async {
    final originalTimeout = NextcloudSync.propfindBodyTimeout;
    NextcloudSync.propfindBodyTimeout = const Duration(milliseconds: 100);
    addTearDown(() => NextcloudSync.propfindBodyTimeout = originalTimeout);
    final server = await _webDavServer(propfindStalled: true);
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_propfind_stall_',
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    await expectLater(
      NextcloudSync(_config(server)).sync(Vault(dir)),
      throwsA(isA<TimeoutException>()),
    ).timeout(const Duration(seconds: 10));
  });

  test('HTTP 200 HTML is not accepted as an empty WebDAV folder', () async {
    final server = await _webDavServer(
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
      NextcloudSync(_config(server)).sync(Vault(dir)),
      throwsA(
        isA<HttpException>().having(
          (error) => error.message,
          'message',
          contains('PROPFIND unexpected status 200'),
        ),
      ),
    );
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
    final remote = <String, _MutableRemoteFile>{
      '_system/tylog.typ': _remoteText('helper'),
      for (var index = 0; index < files; index++)
        'notes/${index.toString().padLeft(3, '0')}.typ': _remoteText(
          'remote note $index ${List.filled(200, 'body').join(' ')}',
        ),
    };
    final server = await _mutableWebDavServer(remote);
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
      _config(server),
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

  test('a no-change run does not trace one decision per file', () async {
    // The `completed` event embeds every decision, so recording "skip /
    // no-change" per path put ~400 KB of JSON in one line on a 2000-note vault —
    // which is how sync_trace.jsonl came to sit at 799 KB on a real device,
    // above its own 512 KB trim threshold, and why the dashboard built a
    // ListTile per note. The counts in the same event carry that information.
    final remote = <String, _MutableRemoteFile>{
      '_system/tylog.typ': _remoteText('helper'),
      for (var index = 0; index < 25; index++)
        'notes/${index.toString().padLeft(2, '0')}.typ': _remoteText(
          'remote $index',
        ),
    };
    final server = await _mutableWebDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_trace_volume_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();

    // First run transfers everything; those decisions are real and kept.
    await NextcloudSync(
      _config(server),
    ).sync(vault, initialMode: InitialSyncMode.downloadRemote);
    await vault.storage.delete('.anthorum/sync_trace.jsonl');

    // Second run changes nothing, so it should decide "skip / no-change"
    // everywhere and record none of it.
    final second = await NextcloudSync(_config(server)).sync(vault);
    expect(second.skipped, greaterThanOrEqualTo(25));

    final completed = (await _traceEvents(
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

  // 2026-08-19: 110 junk notes deleted on the Mac resurrected from the phone.
  // The cursor proved the phone had synced those exact bytes (etag recorded,
  // local unchanged), yet "local exists, remote missing" always re-uploaded —
  // and the PUT into the deleted parent collection 404-failed the whole run.
  test(
    'a remote deletion of an unchanged file is honored, not resurrected',
    () async {
      final remote = <String, _MutableRemoteFile>{
        'notes/junk.typ': _MutableRemoteFile(
          bytes: utf8.encode('= Junk note'),
          etag: '"junk-v1"',
          modified: DateTime.now().toUtc(),
        ),
      };
      final server = await _mutableWebDavServer(remote);
      final dir = await Directory.systemTemp.createTemp('anthorum_remotedel_');
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();

      final first = await NextcloudSync(_config(server)).sync(vault);
      expect(first.downloaded, greaterThan(0));
      expect(File('${dir.path}/notes/junk.typ').existsSync(), isTrue);

      // Another device deletes the note on the server.
      remote.remove('notes/junk.typ');

      final second = await NextcloudSync(_config(server)).sync(vault);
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
      final third = await NextcloudSync(_config(server)).sync(vault);
      expect(third.deletedLocal, 0);
      expect(third.uploaded, 0);
      expect(remote.containsKey('notes/junk.typ'), isFalse);
    },
  );

  test('a mass remote wipe is restored, never mirrored locally', () async {
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote);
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
    await NextcloudSync(_config(server)).sync(vault);
    // Settling run: the persisted root etag is captured before the first
    // run's own uploads, and a stale pre-upload etag would let the no-change
    // shortcut skip the recovery run below.
    await NextcloudSync(_config(server)).sync(vault);
    expect(remote.keys.where((p) => p.startsWith('notes/')).length, 4);

    // Server-side catastrophe: everything vanishes from the listing. The
    // deletion cursor rule must not turn that into a local wipe.
    remote.clear();

    final recovery = await NextcloudSync(
      _config(server),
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

  test('sync trace is bounded and never blocks synchronization', () async {
    final server = await _webDavServer(remoteContent: 'remote note');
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

    await NextcloudSync(_config(server)).sync(vault);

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
    final retry = await NextcloudSync(_config(server)).sync(vault);
    expect(retry.remoteCount, 1);
  });

  test('touching unchanged content does not create a conflict', () async {
    final server = await _webDavServer(remoteContent: 'same note');
    final dir = await Directory.systemTemp.createTemp('anthorum_touch_only_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    final note = File('${dir.path}/daily/2026/07/note.typ');
    await note.parent.create(recursive: true);
    await note.writeAsString('same note');
    await _seedCursor(vault, 'daily/2026/07/note.typ', note, '"remote-1"');
    await note.setLastModified(DateTime.utc(2040));

    final result = await NextcloudSync(_config(server)).sync(vault);

    expect(result.conflicts, 0);
    expect(await note.readAsString(), 'same note');
  });

  test(
    'changed ETag with unchanged local hash downloads remote content',
    () async {
      final server = await _webDavServer(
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
      await _seedCursor(vault, 'daily/2026/07/note.typ', note, '"remote-1"');

      final result = await NextcloudSync(_config(server)).sync(vault);

      expect(result.downloaded, 1);
      expect(await note.readAsString(), 'remote changed');
    },
  );

  test('fresh upload is followed by a remote edit download', () async {
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote);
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

    final first = await NextcloudSync(_config(server)).sync(vault);
    expect(first.uploaded, greaterThan(0));
    expect(
      utf8.decode(remote['daily/2026/07/note.typ']!.bytes),
      'android edit',
    );

    remote['daily/2026/07/note.typ'] = _MutableRemoteFile(
      bytes: utf8.encode('android edit\nmac edit'),
      etag: '"mac-edit"',
      modified: DateTime.now().toUtc().add(const Duration(seconds: 1)),
    );
    final second = await NextcloudSync(_config(server)).sync(vault);

    expect(second.downloaded, 1);
    expect(await note.readAsString(), 'android edit\nmac edit');
  });

  test('unquoted PUT etag does not cause a ping-pong download', () async {
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote, unquotedPutEtag: true);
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

    final first = await NextcloudSync(_config(server)).sync(vault);
    expect(first.uploaded, greaterThan(0));

    // Nothing changed remotely. The second sync must settle — not re-download the
    // file we just uploaded merely because the PUT etag was returned unquoted.
    final second = await NextcloudSync(_config(server)).sync(vault);
    expect(second.downloaded, 0);
    expect(second.uploaded, 0);
  });

  test('sync does not depend on a local index cache', () async {
    final server = await _webDavServer(remoteContent: 'remote note');
    final dir = await Directory.systemTemp.createTemp('anthorum_no_index_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    final vault = Vault(dir);
    final result = await NextcloudSync(_config(server)).sync(vault);

    expect(result.downloaded, 1);
    expect(
      await File('${dir.path}/daily/2026/07/note.typ').readAsString(),
      'remote note',
    );
  });

  test('interrupted download leaves the original note untouched', () async {
    final server = await _webDavServer(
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
      NextcloudSync(_config(server)).sync(vault, trigger: 'test'),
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
    final server = await _webDavServer(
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
      NextcloudSync(_config(server)).sync(vault, trigger: 'test'),
      throwsA(anything),
    );

    expect(await note.readAsString(), 'keep local');
  });

  test('local deletion removes an unchanged remote file', () async {
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote);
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
    await NextcloudSync(_config(server)).sync(vault);

    await vault.storage.delete('notes/delete.typ');
    final result = await NextcloudSync(_config(server)).sync(vault);

    expect(result.deletedRemote, 1);
    expect(remote.containsKey('notes/delete.typ'), isFalse);
  });

  test('empty local vault listing cannot wipe remote files', () async {
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_empty_local_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/keep.typ', 'keep remote');
    await NextcloudSync(_config(server)).sync(vault);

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
      NextcloudSync(_config(server)).sync(vault),
      throwsStateError,
    );
    expect(utf8.decode(remote['notes/keep.typ']!.bytes), 'keep remote');
  });

  test('unchanged files are not re-hashed on the next sync', () async {
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote);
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
    await NextcloudSync(_config(server)).sync(vault);

    storage.hashCalls = 0;
    final second = await NextcloudSync(_config(server)).sync(vault);

    expect(second.uploaded, 0);
    expect(second.downloaded, 0);
    expect(second.conflicts, 0);
    expect(storage.hashCalls, 0);
  });

  test('autosave landing between hash and upload stays consistent', () async {
    final remote = <String, _MutableRemoteFile>{};
    final uploads = <Map<String, Object?>>[];
    final server = await _mutableWebDavServer(remote, uploads: uploads);
    final dir = await Directory.systemTemp.createTemp('anthorum_midwrite_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final storage = _MidSyncWriteStorage(dir);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/a.typ', 'v1');
    await NextcloudSync(_config(server)).sync(vault);

    // The user edits (v2), a sync starts, and the 400ms autosave lands v3
    // in the window between the engine hashing the file and reading its
    // bytes for upload. Body, OC-Checksum, and cursor must all describe
    // the same snapshot — otherwise the *next* sync manufactures a
    // "both-changed" conflict out of this device's own upload.
    await vault.storage.writeText('notes/a.typ', 'v2');
    storage.armPath = 'notes/a.typ';
    storage.armContent = 'v3';
    final second = await NextcloudSync(_config(server)).sync(vault);

    expect(second.conflicts, 0);
    expect(second.uploaded, greaterThanOrEqualTo(1));
    final put = uploads.lastWhere((u) => u['path'] == 'notes/a.typ');
    expect(put['body'], 'v3');
    expect(put['checksum'], 'SHA256:${sha256.convert(utf8.encode('v3'))}');
    expect(utf8.decode(remote['notes/a.typ']!.bytes), 'v3');

    final third = await NextcloudSync(_config(server)).sync(vault);
    expect(third.uploaded, 0);
    expect(third.downloaded, 0);
    expect(third.conflicts, 0);
  });

  test('mass local disappearance does not wipe remote files', () async {
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote);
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
    await NextcloudSync(_config(server)).sync(vault);

    // Simulates a flaky listing (or accidental bulk removal): most files gone
    // locally while the remote is unchanged.
    for (var i = 0; i < 15; i++) {
      await vault.storage.delete('notes/note$i.typ');
    }

    await expectLater(
      NextcloudSync(_config(server)).sync(vault),
      throwsStateError,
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
      final remote = <String, _MutableRemoteFile>{};
      final server = await _mutableWebDavServer(remote);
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
      await NextcloudSync(_config(server)).sync(vault);
      // Settling run so the persisted root etag reflects the uploads above.
      await NextcloudSync(_config(server)).sync(vault);

      remote.remove('notes/delete.typ');
      // A file the server never saw: no cursor, so absence means "new local".
      await vault.storage.writeText('notes/fresh.typ', 'never synced');
      final result = await NextcloudSync(_config(server)).sync(vault);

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

  test('remote edit cannot replace a note edited during sync', () async {
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_edit_guard_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/editing.typ', 'saved text');
    await NextcloudSync(_config(server)).sync(vault);
    remote['notes/editing.typ'] = _MutableRemoteFile(
      bytes: utf8.encode('remote edit'),
      etag: '"remote-edit"',
      modified: DateTime.now().toUtc().add(const Duration(seconds: 1)),
    );

    await expectLater(
      NextcloudSync(_config(server), canReplaceLocal: (_) => false).sync(vault),
      throwsA(isA<SyncDeferred>()),
    );

    expect(await vault.storage.readText('notes/editing.typ'), 'saved text');
  });

  test('delete versus edit creates a structured conflict', () async {
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote);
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
    await NextcloudSync(_config(server)).sync(vault);

    await vault.storage.delete('notes/delete.typ');
    remote['notes/delete.typ'] = _MutableRemoteFile(
      bytes: utf8.encode('remote edit'),
      etag: '"remote-edit"',
      modified: DateTime.now().toUtc(),
    );
    final result = await NextcloudSync(_config(server)).sync(vault);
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
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote, rejectDelete: true);
    final dir = await Directory.systemTemp.createTemp('anthorum_delete_412_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/delete.typ', 'original');
    await NextcloudSync(_config(server)).sync(vault);

    await vault.storage.delete('notes/delete.typ');
    final result = await NextcloudSync(_config(server)).sync(vault);

    expect(result.conflicts, 1);
    expect(
      (await loadSyncConflicts(
        vault,
      )).any((item) => item.path == 'notes/delete.typ'),
      isTrue,
    );
  });

  test('binary conflicts remain binary and preserve both snapshots', () async {
    final remote = <String, _MutableRemoteFile>{
      'assets/data.bin': _MutableRemoteFile(
        bytes: const [4, 5, 6],
        etag: '"remote"',
        modified: DateTime.now().toUtc(),
      ),
    };
    final server = await _mutableWebDavServer(remote);
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_binary_conflict_',
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeBytes('assets/data.bin', [1, 2, 3]);

    await NextcloudSync(_config(server)).sync(vault);
    final conflict = (await loadSyncConflicts(
      vault,
    )).singleWhere((item) => item.path == 'assets/data.bin');

    expect(conflict.isText, isFalse);
    expect(await vault.storage.readBytes(conflict.localSnapshot!), [1, 2, 3]);
    expect(await vault.storage.readBytes(conflict.remoteSnapshot!), [4, 5, 6]);

    await NextcloudSync(
      _config(server),
    ).resolveConflict(vault, conflict, SyncConflictResolution.keepRemote);
    expect(await vault.storage.readBytes('assets/data.bin'), [4, 5, 6]);
    expect(await loadSyncConflicts(vault), isEmpty);
  });

  test('keep local resolves with edits made after the conflict', () async {
    final remote = <String, _MutableRemoteFile>{
      'notes/live.typ': _MutableRemoteFile(
        bytes: utf8.encode('remote note'),
        etag: '"remote"',
        modified: DateTime.now().toUtc(),
      ),
    };
    final server = await _mutableWebDavServer(remote);
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_live_conflict_',
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/live.typ', 'original local');
    await createSyncConflict(
      vault,
      'notes/live.typ',
      localBytes: utf8.encode('original local'),
      remoteBytes: utf8.encode('remote note'),
    );
    final conflict = (await loadSyncConflicts(vault)).single;
    await vault.storage.writeText('notes/live.typ', 'updated local');

    await NextcloudSync(
      _config(server),
    ).resolveConflict(vault, conflict, SyncConflictResolution.keepLocal);

    expect(await vault.storage.readText('notes/live.typ'), 'updated local');
    expect(utf8.decode(remote['notes/live.typ']!.bytes), 'updated local');
    expect(await loadSyncConflicts(vault), isEmpty);
  });

  test('a pruned index donor is refetched, not turned into a conflict', () async {
    // Index donors are the one regenerable cache inside the sync allowlist,
    // and the two halves of the mechanism disagree by design: pruneUnusable
    // deletes a donor this build cannot read, and sync cannot tell that from a
    // user deleting a file. On the P30 at 15:47 a schema bump crossed with the
    // desktop republishing and produced a conflict over a cache file.
    const donor = '_system/index/cli-7e1afd3ac405.json';
    final remote = <String, _MutableRemoteFile>{
      donor: _remoteText('{"schema":4}'),
    };
    final server = await _mutableWebDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_donor_prune_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText(donor, '{"schema":4}');
    await NextcloudSync(_config(server)).sync(vault);
    expect(await loadSyncConflicts(vault), isEmpty);

    // The desktop republishes while this device prunes its unusable copy.
    remote[donor] = _remoteText('{"schema":4,"republished":true}');
    await vault.storage.delete(donor);

    final result = await NextcloudSync(
      _config(server),
    ).sync(vault, trigger: 'poll');

    expect(result.conflicts, 0, reason: 'a cache file is never a conflict');
    expect((await loadSyncConflicts(vault)).map((c) => c.path), isEmpty);
    expect(await vault.storage.readText(donor), contains('republished'));
  });

  test('an absent donor is refetched, never deleted from the server', () async {
    // The P30 did exactly this: its prune dropped an unusable local replica,
    // and the next sync read the absence as a user deletion and removed the
    // desktop's freshly published donor from Nextcloud - the one file the
    // whole fleet was waiting on.
    const donor = '_system/index/cli-7e1afd3ac405.json';
    final remote = <String, _MutableRemoteFile>{
      donor: _remoteText('{"schema":4,"from":"desktop"}'),
    };
    final server = await _mutableWebDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_donor_del_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText(donor, '{"schema":4,"from":"desktop"}');
    await NextcloudSync(_config(server)).sync(vault);

    // The prune drops the local replica. The remote is untouched.
    await vault.storage.delete(donor);
    final result = await NextcloudSync(
      _config(server),
    ).sync(vault, trigger: 'resume');

    expect(result.deletedRemote, 0, reason: 'a peer\'s donor is not ours');
    expect(remote.containsKey(donor), isTrue);
    expect(await vault.storage.readText(donor), contains('desktop'));
  });

  test('a conflict already recorded on a donor clears itself', () async {
    // The P30 carried exactly this record after its version-10 rebuild. The
    // sync loop skips a conflicted path before reaching the branches that know
    // a donor is regenerable, so without this the record outlives the fix that
    // stops new ones being made.
    const donor = '_system/index/cli-7e1afd3ac405.json';
    final remote = <String, _MutableRemoteFile>{
      donor: _remoteText('{"schema":4,"from":"desktop"}'),
    };
    final server = await _mutableWebDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_donor_stuck_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await createSyncConflict(
      vault,
      donor,
      localBytes: utf8.encode('{"schema":3,"from":"me"}'),
      remoteBytes: utf8.encode('{"schema":3}'),
    );
    expect(await loadSyncConflicts(vault), hasLength(1));

    await NextcloudSync(_config(server)).sync(vault, trigger: 'poll');

    expect(await loadSyncConflicts(vault), isEmpty);
    expect(await vault.storage.readText(donor), contains('desktop'));
  });

  test('two devices disagreeing about a donor is not a conflict', () async {
    // The same rule on the first-sync path: no cursor, both sides present and
    // different. A user has no business arbitrating between two derived
    // indexes.
    const donor = '_system/index/peer.json';
    final remote = <String, _MutableRemoteFile>{
      donor: _remoteText('{"schema":4,"from":"peer"}'),
    };
    final server = await _mutableWebDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_donor_first_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText(donor, '{"schema":4,"from":"me"}');

    final result = await NextcloudSync(_config(server)).sync(vault);

    expect(result.conflicts, 0);
    expect(await loadSyncConflicts(vault), isEmpty);
    expect(await vault.storage.readText(donor), contains('peer'));
  });

  group('append-only differences resolve themselves', () {
    // The A24's daily/2026-08-19.typ was remote 184 bytes against local 294,
    // identical up to an appended "== Reading" block. It stopped the user for
    // a decision with only one safe answer - and until the per-path gate, it
    // froze the whole vault's sync while it waited.
    const base = '#import "/_system/tylog.typ" as tylog\n\n= 2026-08-19\n';
    const extended = '$base\n== Reading\n- something\n';

    Future<
      ({Vault vault, HttpServer server, Map<String, _MutableRemoteFile> remote})
    >
    setup({required String local, required String remoteText}) async {
      final remote = <String, _MutableRemoteFile>{
        'notes/day.typ': _MutableRemoteFile(
          bytes: utf8.encode(remoteText),
          etag: '"remote"',
          modified: DateTime.now().toUtc(),
        ),
      };
      final server = await _mutableWebDavServer(remote);
      final dir = await Directory.systemTemp.createTemp('anthorum_ff_');
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      await vault.storage.writeText('notes/day.typ', local);
      return (vault: vault, server: server, remote: remote);
    }

    test('the longer remote is adopted, not queued for review', () async {
      final s = await setup(local: base, remoteText: extended);
      final result = await NextcloudSync(
        _config(s.server),
      ).sync(s.vault, trigger: 'poll');

      expect(result.conflicts, 0);
      expect(result.downloaded, 1);
      expect(await s.vault.storage.readText('notes/day.typ'), extended);
      expect(await loadSyncConflicts(s.vault), isEmpty);
    });

    test('the longer local is uploaded, not queued for review', () async {
      final s = await setup(local: extended, remoteText: base);
      final result = await NextcloudSync(
        _config(s.server),
      ).sync(s.vault, trigger: 'poll');

      expect(result.conflicts, 0);
      // Not an exact upload count: a first sync also uploads the starter vault.
      expect(result.uploaded, greaterThanOrEqualTo(1));
      expect(utf8.decode(s.remote['notes/day.typ']!.bytes), extended);
      expect(await loadSyncConflicts(s.vault), isEmpty);
    });

    test('a genuine two-sided edit still stops for review', () async {
      final s = await setup(
        local: '${base}local wrote this\n',
        remoteText: '${base}remote wrote that\n',
      );
      final result = await NextcloudSync(
        _config(s.server),
      ).sync(s.vault, trigger: 'poll');

      expect(result.conflicts, 1);
      expect(await loadSyncConflicts(s.vault), hasLength(1));
    });

    test('a binary prefix is never treated as an append', () {
      // A truncated image is a prefix of the whole file; keeping the longer
      // side there is luck, not a merge.
      expect(
        fastForwardWinner(
          local: [1, 2, 3],
          remote: [1, 2, 3, 4],
          path: 'assets/photo.png',
        ),
        isNull,
      );
      expect(
        fastForwardWinner(
          local: utf8.encode(base),
          remote: utf8.encode(extended),
          path: 'notes/day.typ',
        ),
        SyncConflictResolution.keepRemote,
      );
      expect(
        fastForwardWinner(
          local: utf8.encode('${base}y'),
          remote: utf8.encode('${base}x'),
          path: 'notes/day.typ',
        ),
        isNull,
        reason: 'same length, different content is not a fast-forward',
      );
    });

    test('line endings alone settle on the LF copy (AU.10)', () {
      const lf = '#let accent = blue\n#let ink = black\n';
      const crlf = '#let accent = blue\r\n#let ink = black\r\n';
      expect(
        fastForwardWinner(
          local: utf8.encode(crlf),
          remote: utf8.encode(lf),
          path: '_system/theme.typ',
        ),
        SyncConflictResolution.keepRemote,
      );
      expect(
        fastForwardWinner(
          local: utf8.encode(lf),
          remote: utf8.encode(crlf),
          path: '_system/theme.typ',
        ),
        SyncConflictResolution.keepLocal,
      );
      expect(
        fastForwardWinner(
          local: utf8.encode(crlf.replaceFirst('blue', 'red')),
          remote: utf8.encode(lf),
          path: '_system/theme.typ',
        ),
        isNull,
        reason: 'a real edit besides the line endings still needs review',
      );
      expect(
        fastForwardWinner(
          local: [1, 13, 10, 2],
          remote: [1, 10, 2],
          path: 'assets/photo.png',
        ),
        isNull,
        reason: 'binary files are never normalised',
      );
    });
  });

  test(
    'a remote converging on the frozen snapshot never drops the choice',
    () async {
      // The record freezes the local snapshot at creation time; the live file
      // moves on. When a peer re-uploads that frozen copy, the refresh made the
      // two snapshots match and loadSyncConflicts' self-heal deleted the record
      // mid-resolve - so the user's explicit choice was dropped, no cursor was
      // written, and the UI said "Conflict resolved".
      final remote = <String, _MutableRemoteFile>{
        'notes/live.typ': _remoteText('remote note'),
      };
      final server = await _mutableWebDavServer(remote);
      final dir = await Directory.systemTemp.createTemp('anthorum_converge_');
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      await vault.storage.writeText('notes/live.typ', 'local A');
      await NextcloudSync(_config(server)).sync(vault, trigger: 'poll');
      final conflict = (await loadSyncConflicts(vault)).single;

      // The user edits on after the record was written...
      await vault.storage.writeText('notes/live.typ', 'local C');
      // ...and a peer uploads exactly the frozen local snapshot.
      remote['notes/live.typ'] = _MutableRemoteFile(
        bytes: utf8.encode('local A'),
        etag: '"peer-uploaded"',
        modified: DateTime.now().toUtc(),
      );

      await expectLater(
        () => NextcloudSync(
          _config(server),
        ).resolveConflict(vault, conflict, SyncConflictResolution.keepLocal),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            NextcloudSync.remoteMovedDuringResolve,
          ),
        ),
        reason: 'the remote became something the user never saw',
      );

      // What matters is that nothing was silently discarded: the record survives
      // so the choice can be made again against what is actually there now, and
      // neither side was written behind the user's back.
      final survived = (await loadSyncConflicts(vault)).single;
      expect(survived.id, conflict.id);
      expect(
        utf8.decode(await vault.storage.readBytes(survived.remoteSnapshot!)),
        'local A',
        reason: 'reopening must show what is on the server now',
      );
      expect(await vault.storage.readText('notes/live.typ'), 'local C');
      expect(utf8.decode(remote['notes/live.typ']!.bytes), 'local A');
    },
  );

  test('an upload race over identical bytes is not a conflict', () async {
    // The remote moving between our read and our PUT is the case *most* likely
    // to be spurious - a peer very often uploaded the same bytes, or appended
    // to them - and it was the one branch that applied none of the six rules
    // the both-sides-changed branch has grown.
    const settled = '#let x = 1 // shared\n';
    final remote = <String, _MutableRemoteFile>{
      'notes/race.typ': _remoteText('#let x = 1 // old\n'),
    };
    late HttpServer server;
    server = await _mutableWebDavServer(
      remote,
      onBeforePut: (path) {
        if (path != 'notes/race.typ') return;
        // A peer lands the exact bytes we are about to send, under a new etag.
        remote[path] = _MutableRemoteFile(
          bytes: utf8.encode(settled),
          etag: '"peer-won"',
          modified: DateTime.now().toUtc(),
        );
      },
    );
    final dir = await Directory.systemTemp.createTemp('anthorum_put_race_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    // Settle first, so this pass takes the upload branch (local newer, remote
    // unchanged) rather than the first-sync both-sides-differ branch.
    await vault.storage.writeText('notes/race.typ', '#let x = 1 // old\n');
    await NextcloudSync(_config(server)).sync(vault);
    expect(await loadSyncConflicts(vault), isEmpty);

    await vault.storage.writeText('notes/race.typ', settled);
    final result = await NextcloudSync(
      _config(server),
    ).sync(vault, trigger: 'poll');

    expect(
      result.conflicts,
      0,
      reason: 'both sides hold the same bytes; there is nothing to arbitrate',
    );
    expect(await loadSyncConflicts(vault), isEmpty);
  });

  test('a downloaded note is marked stale for the scan cache', () async {
    // A peer's edit arriving as a download is the write most likely to collide
    // with the scan cache's mtime+size key: a daily note that changed by a few
    // bytes. The stale set was fed only by the editor, so exactly that write
    // was the one it could not see.
    final remote = <String, _MutableRemoteFile>{
      'notes/peer.typ': _remoteText('from a peer\n'),
    };
    final server = await _mutableWebDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_dl_stale_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();

    await NextcloudSync(_config(server)).sync(vault);

    expect(await vault.storage.readText('notes/peer.typ'), 'from a peer\n');
    expect(
      vault.staleNotes,
      contains('notes/peer.typ'),
      reason: 'the scan must be told these bytes are new',
    );
  });

  test('a same-size edit in the same second still reaches the server', () async {
    // The shortcut's local check is mtime+size, and SAF reports mtime at second
    // granularity, so a same-size edit landing in the same second as the
    // cursor's recorded mtime looks identical to it. The failure is permanent
    // rather than transient: the shortcut writes nothing, so the cursor is
    // never updated and every later pass repeats the mistake. The scanner has
    // carried a set for exactly this hazard from the start; sync had none.
    final remote = <String, _MutableRemoteFile>{
      'notes/a.typ': _remoteText('#let x = 1 // aaaa\n'),
    };
    final server = await _mutableWebDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_same_second_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault.withStorage(_SecondGranularityStorage(dir));
    await vault.ensureCreated();
    // Bootstrap adopts verified folder etags, so the first idle poll is cheap.
    await NextcloudSync(_config(server)).sync(vault);
    await NextcloudSync(_config(server)).sync(vault, trigger: 'poll');
    expect(
      (await _traceEvents(vault)).map((event) => event['event']),
      contains('no-change-shortcut'),
    );

    // Same length, different content, forced back to the mtime the cursor
    // recorded — which is what second granularity does for free on a device.
    final file = File('${dir.path}/notes/a.typ');
    final stamped = await file.lastModified();
    await vault.saveNote('notes/a.typ', '#let x = 1 // bbbb\n');
    await file.setLastModified(stamped);

    await NextcloudSync(_config(server)).sync(vault, trigger: 'poll');

    expect(
      utf8.decode(remote['notes/a.typ']!.bytes),
      contains('bbbb'),
      reason: 'an edit the clock cannot see must still be uploaded',
    );
  });

  test(
    'a pending conflict does not stop the rest of the vault syncing',
    () async {
      // The engine-level guarantee the background service now relies on. Its own
      // blanket gate used to return before sync() was ever called, so one
      // pending record stopped everything on the unattended path - and the
      // repairs that would clear that record live inside sync(), behind the gate
      // that was stopping it.
      final remote = <String, _MutableRemoteFile>{
        'notes/stuck.typ': _remoteText('remote stuck'),
        'notes/fine.typ': _remoteText('remote fine'),
      };
      final server = await _mutableWebDavServer(remote);
      final dir = await Directory.systemTemp.createTemp('anthorum_pending_ok_');
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      await vault.storage.writeText('notes/stuck.typ', 'local stuck');
      await createSyncConflict(
        vault,
        'notes/stuck.typ',
        localBytes: utf8.encode('local stuck'),
        remoteBytes: utf8.encode('remote stuck'),
      );

      final result = await NextcloudSync(
        _config(server),
      ).sync(vault, trigger: 'background');

      // The unrelated file arrived...
      expect(await vault.storage.readText('notes/fine.typ'), 'remote fine');
      // ...and the conflicted path was left exactly as it was, for review.
      expect(await vault.storage.readText('notes/stuck.typ'), 'local stuck');
      expect(await loadSyncConflicts(vault), hasLength(1));
      expect(result.skipped, greaterThan(0));
    },
  );

  group('a moved remote is re-decided, not refused', () {
    // The record's etag is frozen at write time, so on a vault with a live
    // producer it goes stale constantly. Throwing on every mismatch made the
    // common case an error the user could do nothing about.
    Future<
      ({
        Vault vault,
        HttpServer server,
        Map<String, _MutableRemoteFile> remote,
        SyncConflict conflict,
      })
    >
    setup({required String remoteAfter}) async {
      final remote = <String, _MutableRemoteFile>{
        'notes/live.typ': _remoteText('remote note'),
      };
      final server = await _mutableWebDavServer(remote);
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_moved_remote_',
      );
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      await vault.storage.writeText('notes/live.typ', 'local note');
      // Recorded by a real sync, so the record carries the observed etag the
      // guard actually compares against. createSyncConflict writes none.
      await NextcloudSync(_config(server)).sync(vault, trigger: 'poll');
      // The producer rewrites the file after the record was written, moving
      // its etag.
      remote['notes/live.typ'] = _MutableRemoteFile(
        bytes: utf8.encode(remoteAfter),
        etag: '"moved-on"',
        modified: DateTime.now().toUtc(),
      );
      return (
        vault: vault,
        server: server,
        remote: remote,
        conflict: (await loadSyncConflicts(vault)).single,
      );
    }

    test('identical bytes under a new etag still resolve', () async {
      // A re-upload of the same content moves the etag without changing
      // anything the user was shown.
      final s = await setup(remoteAfter: 'remote note');

      await NextcloudSync(
        _config(s.server),
      ).resolveConflict(s.vault, s.conflict, SyncConflictResolution.keepLocal);

      expect(await loadSyncConflicts(s.vault), isEmpty);
      expect(utf8.decode(s.remote['notes/live.typ']!.bytes), 'local note');
    });

    test('a sync while the person decides does not slip new text past '
        'them', () async {
      final s = await setup(remoteAfter: 'remote note, rewritten');
      // The dialog is open with the old text; a sync brings the new one.
      await NextcloudSync(_config(s.server)).sync(s.vault, trigger: 'poll');

      await expectLater(
        () => NextcloudSync(_config(s.server)).resolveConflict(
          s.vault,
          s.conflict,
          SyncConflictResolution.merge,
          mergedText: 'local note and remote note',
          shown: utf8.encode('remote note'),
        ),
        throwsA(isA<StateError>()),
      );
      expect(
        utf8.decode(s.remote['notes/live.typ']!.bytes),
        'remote note, rewritten',
      );
      // Seen the new text: the choice goes through.
      await NextcloudSync(_config(s.server)).resolveConflict(
        s.vault,
        (await loadSyncConflicts(s.vault)).single,
        SyncConflictResolution.merge,
        mergedText: 'both',
        shown: utf8.encode('remote note, rewritten'),
      );
      expect(utf8.decode(s.remote['notes/live.typ']!.bytes), 'both');
    });

    test(
      'genuinely different bytes say so instead of failing vaguely',
      () async {
        final s = await setup(remoteAfter: 'remote note, rewritten');

        await expectLater(
          () => NextcloudSync(_config(s.server)).resolveConflict(
            s.vault,
            s.conflict,
            SyncConflictResolution.keepLocal,
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              NextcloudSync.remoteMovedDuringResolve,
            ),
          ),
        );

        // The record survives, refreshed, so reopening shows the new version.
        final refreshed = (await loadSyncConflicts(s.vault)).single;
        expect(
          utf8.decode(
            await s.vault.storage.readBytes(refreshed.remoteSnapshot!),
          ),
          'remote note, rewritten',
          reason: 'the snapshot must hold what is actually on the server now',
        );
      },
    );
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
      final remote = <String, _MutableRemoteFile>{
        'notes/gone.typ': _MutableRemoteFile(
          bytes: utf8.encode('remote note'),
          etag: '"remote"',
          modified: DateTime.now().toUtc(),
        ),
      };
      final server = await _mutableWebDavServer(remote);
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
      await NextcloudSync(_config(server)).sync(vault, trigger: 'poll');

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
        _config(server),
      ).resolveConflict(vault, repaired, SyncConflictResolution.keepLocal);
      expect(await loadSyncConflicts(vault), isEmpty);
      expect(await vault.storage.readText('notes/gone.typ'), 'local text');
    },
  );

  test(
    'resolveConflict prunes an orphaned record instead of throwing',
    () async {
      final remote = <String, _MutableRemoteFile>{
        'notes/live.typ': _MutableRemoteFile(
          bytes: utf8.encode('remote note'),
          etag: '"remote"',
          modified: DateTime.now().toUtc(),
        ),
      };
      final server = await _mutableWebDavServer(remote);
      final dir = await Directory.systemTemp.createTemp(
        'anthorum_orphan_conflict_',
      );
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      await vault.storage.writeText('notes/live.typ', 'local text');
      await createSyncConflict(
        vault,
        'notes/live.typ',
        localBytes: utf8.encode('local text'),
        remoteBytes: utf8.encode('remote note'),
      );
      final conflict = (await loadSyncConflicts(vault)).single;
      // Self-heal (or a previous resolve) already removed the remote
      // snapshot on disk before the UI's stale in-memory copy gets acted on.
      await vault.storage.delete(conflict.remoteSnapshot!);

      await expectLater(
        NextcloudSync(
          _config(server),
        ).resolveConflict(vault, conflict, SyncConflictResolution.keepRemote),
        completes,
      );

      expect(await loadSyncConflicts(vault), isEmpty);
    },
  );

  test('resolveConflict probes one file instead of listing the tree', () async {
    final remote = <String, _MutableRemoteFile>{
      'notes/live.typ': _MutableRemoteFile(
        bytes: utf8.encode('remote note'),
        etag: '"remote"',
        modified: DateTime.now().toUtc(),
      ),
      for (var index = 0; index < 20; index++)
        'notes/other$index.typ': _remoteText('other $index'),
    };
    final metrics = _WebDavMetrics();
    final server = await _mutableWebDavServer(remote, metrics: metrics);
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_resolve_probe_',
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/live.typ', 'local text');
    await createSyncConflict(
      vault,
      'notes/live.typ',
      localBytes: utf8.encode('local text'),
      remoteBytes: utf8.encode('remote note'),
    );
    final conflict = (await loadSyncConflicts(vault)).single;
    metrics
      ..depthZeroPropfinds = 0
      ..depthInfinityPropfinds = 0;

    await NextcloudSync(
      _config(server),
    ).resolveConflict(vault, conflict, SyncConflictResolution.keepLocal);

    expect(metrics.depthInfinityPropfinds, 0);
    expect(metrics.depthZeroPropfinds, 1);
  });

  test('createSyncConflict replaces an existing unresolved record for the '
      'same path instead of stacking', () async {
    final dir = await Directory.systemTemp.createTemp('anthorum_dedupe_');
    addTearDown(() => deleteTempDir(dir));
    final vault = Vault(dir);
    await vault.ensureCreated();

    await createSyncConflict(
      vault,
      'notes/dupe.typ',
      localBytes: utf8.encode('local v1'),
      remoteBytes: utf8.encode('remote v1'),
    );
    await createSyncConflict(
      vault,
      'notes/dupe.typ',
      localBytes: utf8.encode('local v2'),
      remoteBytes: utf8.encode('remote v2'),
    );

    final conflicts = await loadSyncConflicts(vault);
    expect(conflicts, hasLength(1));
    final conflict = conflicts.single;
    expect(await vault.storage.readText(conflict.localSnapshot!), 'local v2');
    expect(await vault.storage.readText(conflict.remoteSnapshot!), 'remote v2');
  });

  test('concurrent conflict writes keep one record per path', () async {
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_concurrent_conflict_',
    );
    addTearDown(() => deleteTempDir(dir));
    final vault = Vault(dir);
    await vault.ensureCreated();

    await Future.wait([
      createSyncConflict(
        vault,
        'notes/dupe.typ',
        localBytes: utf8.encode('local A'),
        remoteBytes: utf8.encode('remote A'),
      ),
      createSyncConflict(
        vault,
        'notes/dupe.typ',
        localBytes: utf8.encode('local B'),
        remoteBytes: utf8.encode('remote B'),
      ),
    ]);

    final conflicts = await loadSyncConflicts(vault);
    expect(conflicts, hasLength(1));
    expect(
      await vault.storage.readText(conflicts.single.localSnapshot!),
      'local B',
    );
    expect(
      await vault.storage.readText(conflicts.single.remoteSnapshot!),
      'remote B',
    );
  });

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

  test(
    'loadSyncConflicts self-heals a record whose snapshots are identical',
    () async {
      final dir = await Directory.systemTemp.createTemp('anthorum_selfheal_');
      addTearDown(() => deleteTempDir(dir));
      final vault = Vault(dir);
      await vault.ensureCreated();

      // The live files, not just the snapshots: _storeConflict always captures
      // localSnapshot *from* the file on disk, and self-heal now asks whether
      // the file as it stands matches the remote — the frozen pair cannot
      // answer that.
      await vault.storage.writeText('notes/spurious.typ', 'same content');
      await vault.storage.writeText('notes/real.typ', 'local content');
      await createSyncConflict(
        vault,
        'notes/spurious.typ',
        localBytes: utf8.encode('same content'),
        remoteBytes: utf8.encode('same content'),
      );
      await createSyncConflict(
        vault,
        'notes/real.typ',
        localBytes: utf8.encode('local content'),
        remoteBytes: utf8.encode('remote content'),
      );

      // loadSyncConflicts is the function under test, so capture the
      // spurious record's file paths by reading the raw .json before it
      // self-heals (rather than duplicating its resolution logic here).
      final rawEntries = await vault.storage.list(path: '.anthorum/conflicts');
      final spuriousJson = <String>[];
      for (final entry in rawEntries) {
        if (entry.isDirectory || !entry.path.endsWith('.json')) continue;
        final json =
            (jsonDecode(await vault.storage.readText(entry.path)) as Map)
                .cast<String, Object?>();
        if (json['path'] == 'notes/spurious.typ') spuriousJson.add(entry.path);
      }
      expect(spuriousJson, hasLength(1));
      final spuriousBase = spuriousJson.single.substring(
        0,
        spuriousJson.single.length - '.json'.length,
      );

      final conflicts = await loadSyncConflicts(vault);

      expect(conflicts, hasLength(1));
      expect(conflicts.single.path, 'notes/real.typ');
      // The spurious record and both its snapshots must be gone entirely.
      expect(await vault.storage.exists('$spuriousBase.json'), isFalse);
      expect(await vault.storage.exists('$spuriousBase.local'), isFalse);
      expect(await vault.storage.exists('$spuriousBase.remote'), isFalse);
      final remaining = (await vault.storage.list(
        path: '.anthorum/conflicts',
        recursive: true,
      )).where((entry) => !entry.isDirectory).toList();
      expect(remaining, hasLength(3)); // real.typ's .json + .local + .remote
    },
  );

  test('unresolved conflict record refreshes its etag when the remote changes '
      'again, unblocking resolution', () async {
    final remote = <String, _MutableRemoteFile>{
      'notes/deadlock.typ': _MutableRemoteFile(
        bytes: utf8.encode('remote v1'),
        etag: '"remote-1"',
        modified: DateTime.now().toUtc(),
      ),
    };
    final server = await _mutableWebDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_deadlock_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/deadlock.typ', 'local v1');

    // First sync: divergent content records a conflict with remoteEtag
    // "remote-1".
    await NextcloudSync(_config(server)).sync(vault);
    var conflict = (await loadSyncConflicts(
      vault,
    )).singleWhere((item) => item.path == 'notes/deadlock.typ');
    expect(conflict.remoteEtag, 'remote-1');

    // Another device edits the remote file again while the conflict sits
    // unresolved; without a refresh, resolveConflict's guard would throw
    // forever since the stored etag can never match again.
    remote['notes/deadlock.typ'] = _MutableRemoteFile(
      bytes: utf8.encode('remote v2'),
      etag: '"remote-2"',
      modified: DateTime.now().toUtc().add(const Duration(minutes: 1)),
    );

    // Without an intervening sync, the guard still throws (unchanged).
    await expectLater(
      NextcloudSync(
        _config(server),
      ).resolveConflict(vault, conflict, SyncConflictResolution.keepLocal),
      throwsA(isA<StateError>()),
    );

    // Running sync again must refresh the record in place (same path
    // skipped as unresolved, but its etag/snapshot catch up).
    await NextcloudSync(_config(server)).sync(vault);
    conflict = (await loadSyncConflicts(
      vault,
    )).singleWhere((item) => item.path == 'notes/deadlock.typ');
    expect(conflict.remoteEtag, 'remote-2');
    expect(await vault.storage.readText(conflict.remoteSnapshot!), 'remote v2');

    await NextcloudSync(
      _config(server),
    ).resolveConflict(vault, conflict, SyncConflictResolution.keepLocal);

    expect(await vault.storage.readText('notes/deadlock.typ'), 'local v1');
    expect(utf8.decode(remote['notes/deadlock.typ']!.bytes), 'local v1');
    expect(await loadSyncConflicts(vault), isEmpty);
  });

  test(
    'local rename uses one conditional MOVE without retransferring',
    () async {
      final remote = <String, _MutableRemoteFile>{};
      final metrics = _WebDavMetrics();
      final server = await _mutableWebDavServer(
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
      await NextcloudSync(_config(server)).sync(vault);

      final bytes = await vault.storage.readBytes('notes/old.typ');
      await vault.storage.writeBytes('notes/new.typ', bytes);
      await vault.storage.delete('notes/old.typ');
      metrics
        ..moves = 0
        ..puts = 0
        ..individualGets = 0;

      final result = await NextcloudSync(_config(server)).sync(vault);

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
      final storage = _UnicodeStorage(insensitive: insensitive);
      final vault = Vault.withStorage(storage);
      final remote = <String, _MutableRemoteFile>{};
      final metrics = _WebDavMetrics();
      final server = await _mutableWebDavServer(
        remote,
        includeChecksums: true,
        metrics: metrics,
      );
      addTearDown(() => server.close(force: true));
      await vault.ensureCreated();
      await storage.writeText(nfd, 'same note');
      await NextcloudSync(_config(server)).sync(vault);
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
      final result = await NextcloudSync(_config(server)).sync(vault);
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
      remote[nfc] = _remoteText('same note plus remote edit');
      await NextcloudSync(_config(server)).sync(vault);
      expect(await storage.readText(nfd), 'same note plus remote edit');
      expect(storage.files.keys.where((p) => unorm.nfc(p) == nfc), [nfd]);
      expect(storage.deleted, isEmpty);

      // A genuinely different NFC name must still migrate content and cursor.
      const renamed = 'notes/renamed.typ';
      remote[renamed] = remote.remove(nfc)!;
      final rename = await NextcloudSync(_config(server)).sync(vault);
      expect(rename.renamed, 1);
      expect(rename.requiresIndexRefresh, isTrue);
      expect(await storage.exists(nfd), isFalse);
      expect(await storage.readText(renamed), 'same note plus remote edit');
      expect(storage.deleted, [nfd]);
    });
  }

  test('remote rename uses checksum and migrates the local cursor', () async {
    final remote = <String, _MutableRemoteFile>{};
    final metrics = _WebDavMetrics();
    final server = await _mutableWebDavServer(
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
    await NextcloudSync(_config(server)).sync(vault);

    remote['notes/new.typ'] = remote.remove('notes/old.typ')!;
    metrics.individualGets = 0;
    final result = await NextcloudSync(_config(server)).sync(vault);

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
    final remote = <String, _MutableRemoteFile>{};
    final server = await _mutableWebDavServer(remote, includeChecksums: true);
    final dir = await Directory.systemTemp.createTemp('anthorum_both_rename_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/old.typ', 'same note');
    await NextcloudSync(_config(server)).sync(vault);

    await vault.storage.writeBytes(
      'notes/new.typ',
      await vault.storage.readBytes('notes/old.typ'),
    );
    await vault.storage.delete('notes/old.typ');
    remote['notes/new.typ'] = remote.remove('notes/old.typ')!;

    final result = await NextcloudSync(_config(server)).sync(vault);
    expect(result.renamed, 1);
    expect(await vault.storage.exists('notes/old.typ'), isFalse);
    expect(await vault.storage.readText('notes/new.typ'), 'same note');
  });

  test('ambiguous identical renames are not inferred', () async {
    final remote = <String, _MutableRemoteFile>{};
    final metrics = _WebDavMetrics();
    final server = await _mutableWebDavServer(remote, metrics: metrics);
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
    await NextcloudSync(_config(server)).sync(vault);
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

    final result = await NextcloudSync(_config(server)).sync(vault);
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
    final remote = <String, _MutableRemoteFile>{};
    final metrics = _WebDavMetrics();
    final server = await _mutableWebDavServer(remote, metrics: metrics);
    final dir = await Directory.systemTemp.createTemp('anthorum_copy_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/original.typ', 'same note');
    await NextcloudSync(_config(server)).sync(vault);
    await vault.storage.writeBytes(
      'notes/copy.typ',
      await vault.storage.readBytes('notes/original.typ'),
    );
    metrics
      ..moves = 0
      ..puts = 0;

    final result = await NextcloudSync(_config(server)).sync(vault);
    expect(result.renamed, 0);
    expect(metrics.moves, 0);
    expect(metrics.puts, 1);
    expect(remote, contains('notes/original.typ'));
    expect(remote, contains('notes/copy.typ'));
  });

  test('rename plus edit preserves both versions without MOVE', () async {
    final remote = <String, _MutableRemoteFile>{};
    final metrics = _WebDavMetrics();
    final server = await _mutableWebDavServer(remote, metrics: metrics);
    final dir = await Directory.systemTemp.createTemp('anthorum_rename_edit_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/old.typ', 'old body');
    await NextcloudSync(_config(server)).sync(vault);
    await vault.storage.delete('notes/old.typ');
    await vault.storage.writeText('notes/new.typ', 'edited body');
    metrics
      ..moves = 0
      ..puts = 0;

    final result = await NextcloudSync(_config(server)).sync(vault);
    expect(result.renamed, 0);
    expect(result.conflicts, 1);
    expect(metrics.moves, 0);
    expect(metrics.puts, 1);
    expect(utf8.decode(remote['notes/old.typ']!.bytes), 'old body');
    expect(utf8.decode(remote['notes/new.typ']!.bytes), 'edited body');
  });

  test('a conditional MOVE race preserves both sides for Retry', () async {
    final remote = <String, _MutableRemoteFile>{};
    final metrics = _WebDavMetrics();
    final server = await _mutableWebDavServer(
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
    await NextcloudSync(_config(server)).sync(vault);
    await vault.storage.writeBytes(
      'notes/new.typ',
      await vault.storage.readBytes('notes/old.typ'),
    );
    await vault.storage.delete('notes/old.typ');

    await expectLater(
      NextcloudSync(_config(server)).sync(vault),
      throwsA(anything),
    );
    expect(metrics.moves, 1);
    expect(remote, contains('notes/old.typ'));
    expect(remote, isNot(contains('notes/new.typ')));
    expect(await vault.storage.readText('notes/new.typ'), 'same note');
  });

  test('remote checksums avoid equality GETs', () async {
    final dir = await Directory.systemTemp.createTemp('anthorum_checksum_');
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/same.typ', 'same note');
    final remote = <String, _MutableRemoteFile>{
      '_system/tylog.typ': _remoteBytes(
        await vault.storage.readBytes('_system/tylog.typ'),
      ),
      'notes/same.typ': _remoteText('same note'),
    };
    final metrics = _WebDavMetrics();
    final server = await _mutableWebDavServer(
      remote,
      includeChecksums: true,
      metrics: metrics,
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    final result = await NextcloudSync(
      _config(server),
    ).sync(vault, initialMode: InitialSyncMode.safeMerge);
    expect(result.conflicts, 0);
    expect(metrics.individualGets, 0);
  });

  test('a safe merge with the same server keeps its cursors', () async {
    // Sign in again to the same server and folder (the Mac lost its password
    // at every restart): the copy is already in step, so the merge must not
    // fetch the vault again.
    final dir = await Directory.systemTemp.createTemp('anthorum_reconnect_');
    final vault = Vault(dir);
    await vault.ensureCreated();
    final remote = <String, _MutableRemoteFile>{
      '_system/tylog.typ': _remoteBytes(
        await vault.storage.readBytes('_system/tylog.typ'),
      ),
      for (var index = 0; index < 40; index++)
        'articles/$index.typ': _remoteText('article $index\n' * 50),
    };
    final metrics = _WebDavMetrics();
    final getCounts = <String, int>{};
    final server = await _mutableWebDavServer(
      remote,
      serveArchive: true,
      metrics: metrics,
      getCounts: getCounts,
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    await NextcloudSync(_config(server)).sync(vault);
    final archives = metrics.archiveGets;
    final gets = metrics.individualGets;
    final before = {...getCounts};

    final result = await NextcloudSync(
      _config(server),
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

  test('a first safe merge of an equal copy compares by checksum', () async {
    // A device with its own copy and no cursors (a phone that got the vault
    // from a paired computer): every file has a server checksum and the same
    // size, so nothing is downloaded, not even as one archive.
    final dir = await Directory.systemTemp.createTemp('anthorum_equal_copy_');
    final vault = Vault(dir);
    await vault.ensureCreated();
    for (var index = 0; index < 40; index++) {
      await vault.storage.writeText(
        'articles/$index.typ',
        'article $index\n' * 50,
      );
    }
    final remote = <String, _MutableRemoteFile>{
      '_system/tylog.typ': _remoteBytes(
        await vault.storage.readBytes('_system/tylog.typ'),
      ),
      for (var index = 0; index < 40; index++)
        'articles/$index.typ': _remoteText('article $index\n' * 50),
    };
    final metrics = _WebDavMetrics();
    final server = await _mutableWebDavServer(
      remote,
      includeChecksums: true,
      serveArchive: true,
      metrics: metrics,
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    final result = await NextcloudSync(
      _config(server),
    ).sync(vault, initialMode: InitialSyncMode.safeMerge);

    expect(result.conflicts, 0);
    expect(metrics.archiveGets, 0);
    expect(metrics.individualGets, 0);
  });

  test(
    'lowercase server checksum is self-repaired for an in-sync file',
    () async {
      final content = utf8.encode('poisoned upload');
      final remote = <String, _MutableRemoteFile>{
        'daily/2026/07/note.typ': _MutableRemoteFile(
          bytes: content,
          etag: '"remote-1"',
          modified: DateTime.utc(2026, 7, 1),
        ),
      };
      final uploads = <Map<String, Object?>>[];
      final server = await _mutableWebDavServer(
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

      final result = await NextcloudSync(_config(server)).sync(vault);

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
      final second = await NextcloudSync(_config(server)).sync(vault);
      expect(
        uploads.where((upload) => upload['path'] == 'daily/2026/07/note.typ'),
        isEmpty,
      );
      expect(second.conflicts, 0);
    },
  );

  test('a genuinely changed file with a lowercase server checksum still '
      'conflicts normally', () async {
    final remote = <String, _MutableRemoteFile>{
      'daily/2026/07/note.typ': _MutableRemoteFile(
        bytes: utf8.encode('remote version'),
        etag: '"remote-1"',
        modified: DateTime.utc(2026, 7, 1),
      ),
    };
    final uploads = <Map<String, Object?>>[];
    final server = await _mutableWebDavServer(
      remote,
      lowercaseChecksums: true,
      uploads: uploads,
    );
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_checksum_guard_',
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('daily/2026/07/note.typ', 'local version');

    final result = await NextcloudSync(_config(server)).sync(vault);

    expect(result.conflicts, greaterThanOrEqualTo(1));
    expect(
      uploads.where((upload) => upload['path'] == 'daily/2026/07/note.typ'),
      isEmpty,
    );
    expect(
      utf8.decode(remote['daily/2026/07/note.typ']!.bytes),
      'remote version',
    );
  });

  test(
    'a shortcut that falls through reuses its listing and defers the MKCOL',
    () async {
      final remote = <String, _MutableRemoteFile>{
        'notes/a.typ': _remoteText('note a'),
      };
      final metrics = _WebDavMetrics();
      final server = await _mutableWebDavServer(remote, metrics: metrics);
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
      await NextcloudSync(_config(server)).sync(vault);
      await NextcloudSync(_config(server)).sync(vault, trigger: 'poll');

      // A clean poll skips the local tree and issues no MKCOL at all.
      metrics.mkcols.clear();
      storage.recursiveLists = 0;
      await NextcloudSync(_config(server)).sync(vault, trigger: 'poll');
      expect(storage.recursiveLists, 0);
      expect(metrics.mkcols, isEmpty, reason: 'root MKCOL always answers 405');

      // A local edit makes the shortcut fall through to the full run, which
      // must reuse the listing the shortcut already took, not walk again.
      await vault.storage.writeText('notes/local.typ', 'local edit');
      metrics.mkcols.clear();
      storage.recursiveLists = 0;
      final result = await NextcloudSync(
        _config(server),
      ).sync(vault, trigger: 'resume');

      expect(result.uploaded, 1);
      expect(storage.recursiveLists, 1);
      expect(metrics.mkcols, isNotEmpty, reason: 'full run still ensures it');
    },
  );

  for (final cancelAfterFirstFile in [false, true]) {
    test(
      'cancellation ${cancelAfterFirstFile ? 'after first file' : 'before file loop'} resumes without duplicate uploads',
      () async {
        final remote = <String, _MutableRemoteFile>{};
        final uploads = <Map<String, Object?>>[];
        final server = await _mutableWebDavServer(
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
            _config(server),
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
          NextcloudSync(_config(server)),
          Vault(dir),
        );
        expect(state.cursors.length, uploadedBeforeRetry);
        expect(state.folders, isEmpty);
        final events = await _traceEvents(vault);
        expect(events.last['event'], 'cancelled');
        expect(events.where((event) => event['event'] == 'failed'), isEmpty);
        expect(await loadSyncConflicts(vault), isEmpty);

        final result = await NextcloudSync(_config(server)).sync(Vault(dir));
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
      final remote = <String, _MutableRemoteFile>{};
      final metrics = _WebDavMetrics();
      final server = await _mutableWebDavServer(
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
        _config(server),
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
    final remote = <String, _MutableRemoteFile>{
      '_system/tylog.typ': _remoteText('helper'),
      'notes/cloud.typ': _remoteText('cloud note'),
      'assets/blob.bin': _remoteBytes(
        List<int>.generate(1024 * 1024, (_) => random.nextInt(256)),
      ),
    };
    final server = await _mutableWebDavServer(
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
      _config(server),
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
    final remote = <String, _MutableRemoteFile>{
      '_system/tylog.typ': _remoteText('helper'),
      for (var i = 0; i < 1602; i++)
        'articles/$i.typ': _remoteText('article $i'),
    };
    final metrics = _WebDavMetrics();
    final server = await _mutableWebDavServer(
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
      _config(server),
    ).sync(vault, initialMode: InitialSyncMode.downloadRemote);

    expect(result.downloaded, remote.length);
    expect(metrics.propfinds, 2);
    expect(metrics.archiveGets, 1);
    expect(metrics.individualGets, 0);
    expect(await vault.storage.readText('articles/1601.typ'), 'article 1601');
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('unsupported ZIP restore falls back to individual transfers', () async {
    final remote = <String, _MutableRemoteFile>{
      '_system/tylog.typ': _remoteText('helper'),
      'notes/cloud.typ': _remoteText('cloud note'),
    };
    final metrics = _WebDavMetrics();
    final server = await _mutableWebDavServer(remote, metrics: metrics);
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
      _config(server),
    ).sync(vault, initialMode: InitialSyncMode.downloadRemote);

    expect(metrics.archiveGets, 1);
    expect(metrics.individualGets, remote.length);
    expect(await vault.storage.readText('notes/cloud.typ'), 'cloud note');
  });

  test('changed ZIP snapshot makes no user-visible local changes', () async {
    final remote = <String, _MutableRemoteFile>{
      '_system/tylog.typ': _remoteText('helper'),
      for (var i = 0; i < 32; i++) 'notes/$i.typ': _remoteText('note $i'),
    };
    final server = await _mutableWebDavServer(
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
        _config(server),
      ).sync(vault, initialMode: InitialSyncMode.downloadRemote),
      throwsStateError,
    );

    expect(await vault.storage.exists(starter), isTrue);
    expect(await vault.storage.exists('notes/0.typ'), isFalse);
  });

  test('nested configured folders are created one segment at a time', () async {
    final created = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      if (request.method == 'MKCOL') created.add(request.uri.path);
      request.response.statusCode = request.method == 'PROPFIND' ? 207 : 201;
      if (request.method == 'PROPFIND') {
        request.response.write('<d:multistatus xmlns:d="DAV:"/>');
      }
      await request.response.close();
    });
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_nested_remote_',
    );
    addTearDown(() => deleteTempDir(dir));
    final config = NextcloudConfig(
      serverUrl: 'http://${server.address.address}:${server.port}',
      username: 'alice',
      password: 'secret',
      remoteFolder: 'Research/TyLog',
    );

    await NextcloudSync(config).sync(Vault(dir));

    expect(created.take(2), [
      '/remote.php/dav/files/alice/Research/',
      '/remote.php/dav/files/alice/Research/TyLog/',
    ]);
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

  group('pollIsUnchanged', () {
    Future<
      ({Vault vault, HttpServer server, Map<String, _MutableRemoteFile> remote})
    >
    synced() async {
      final remote = <String, _MutableRemoteFile>{
        'notes/a.typ': _remoteText('note a'),
      };
      final server = await _mutableWebDavServer(remote);
      final dir = await Directory.systemTemp.createTemp('anthorum_poll_');
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      // Twice: the first run uploads the vault scaffolding, and the etag it
      // saves is the pre-upload one. The second settles into steady state.
      await NextcloudSync(_config(server)).sync(vault);
      await NextcloudSync(_config(server)).sync(vault);
      return (vault: vault, server: server, remote: remote);
    }

    test('skips a poll when the remote root etag is unchanged', () async {
      final s = await synced();

      expect(
        await NextcloudSync(
          _config(s.server),
        ).pollIsUnchanged(s.vault, dirty: false),
        isTrue,
      );
    });

    test('falls through when the remote root etag moved', () async {
      final s = await synced();
      s.remote['notes/b.typ'] = _remoteText('note b');

      expect(
        await NextcloudSync(
          _config(s.server),
        ).pollIsUnchanged(s.vault, dirty: false),
        isFalse,
      );
    });

    test('falls through while the editor is dirty', () async {
      final s = await synced();

      expect(
        await NextcloudSync(
          _config(s.server),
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
          _config(s.server),
        ).pollIsUnchanged(s.vault, dirty: false),
        isFalse,
      );
    });

    test('falls through when the server is unreachable', () async {
      final s = await synced();
      final config = _config(s.server);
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
          _config(s.server),
        ).pollIsUnchanged(s.vault, dirty: false),
        isTrue,
      );

      final result = await NextcloudSync(_config(s.server)).sync(s.vault);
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
            _config(s.server),
          ).pollIsUnchanged(fresh, dirty: false),
          isFalse,
        );
        final result = await NextcloudSync(
          _config(s.server),
        ).sync(fresh, trigger: 'background');
        expect(result.uploadedContent, 1);
        expect(utf8.decode(s.remote[path]!.bytes), body);
      },
    );
  });
}

NextcloudConfig _config(HttpServer server) => NextcloudConfig(
  serverUrl:
      'http://${server.address.address}:${server.port}/remote.php/dav/files/alice/TyLogVault',
  username: 'alice',
  password: 'secret',
);

NextcloudConfig _webdavConfig(HttpServer server) => NextcloudConfig(
  serverUrl: 'http://${server.address.address}:${server.port}/dav/vault',
  username: 'alice',
  password: 'secret',
  kind: 'webdav',
);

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

/// Reports mtime at whole-second granularity, the way SAF does on Android.
///
/// Desktop filesystems give millisecond mtimes, so the hazard the scanner
/// documents — two different contents sharing a timestamp — simply cannot be
/// reproduced against LocalVaultStorage. This is the device's behaviour, not a
/// contrivance: SafBridge reads DocumentsContract's COLUMN_LAST_MODIFIED.
class _SecondGranularityStorage extends LocalVaultStorage {
  _SecondGranularityStorage(super.root);

  VaultStorageEntry _truncate(VaultStorageEntry e) => VaultStorageEntry(
    path: e.path,
    isDirectory: e.isDirectory,
    size: e.size,
    modified: e.modified == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            (e.modified!.millisecondsSinceEpoch ~/ 1000) * 1000,
          ),
  );

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final entry = await super.stat(path);
    return entry == null ? null : _truncate(entry);
  }

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async => (await super.list(
    path: path,
    recursive: recursive,
  )).map(_truncate).toList();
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

/// Simulates the editor's autosave racing the sync engine: the first
/// readBytes of [armPath] rewrites the file with [armContent] before
/// returning, landing "newer" bytes in the hash→upload window.
class _MidSyncWriteStorage extends LocalVaultStorage {
  _MidSyncWriteStorage(super.root);

  String? armPath;
  String? armContent;

  @override
  Future<Uint8List> readBytes(String path) async {
    final content = armContent;
    if (path == armPath && content != null) {
      armContent = null;
      await super.writeText(path, content);
    }
    return super.readBytes(path);
  }
}

class _CheckpointCountingStorage extends LocalVaultStorage {
  _CheckpointCountingStorage(super.root);

  int checkpointWrites = 0;

  @override
  Future<void> writeBytes(String path, List<int> bytes) {
    if (path == '.anthorum/sync_state.json') checkpointWrites++;
    return super.writeBytes(path, bytes);
  }
}

Future<List<Map<String, Object?>>> _traceEvents(Vault vault) async =>
    (await vault.storage.readText('.anthorum/sync_trace.jsonl'))
        .split('\n')
        .where((line) => line.isNotEmpty)
        .map((line) => (jsonDecode(line) as Map).cast<String, Object?>())
        .toList();

Future<void> _seedCursor(
  Vault vault,
  String notePath,
  File note,
  String remoteEtag,
) async {
  final hash = sha256.convert(await note.readAsBytes()).toString();
  await vault.storage.writeText(
    '.anthorum/sync_state.json',
    jsonEncode({
      'cursors': {
        notePath: {
          'localMillis': (await note.lastModified()).millisecondsSinceEpoch,
          'remoteMillis': DateTime.utc(2030).millisecondsSinceEpoch,
          'localSha256': hash,
          'remoteEtag': remoteEtag,
        },
      },
    }),
  );
}

Future<HttpServer> _webDavServer({
  bool interrupted = false,
  bool truncatedChunked = false,
  bool propfindStalled = false,
  String remoteContent = '',
  // Binary remote payload, for asset conflicts where a String would mangle the
  // bytes. Takes precedence over `remoteContent` when set.
  List<int>? remoteBytes,
  DateTime? remoteModified,
  String? remoteModifiedValue,
  String etag = '"remote-1"',
  int putStatus = HttpStatus.created,
  List<Map<String, Object?>>? uploads,
  int propfindStatus = 207,
  String? propfindBody,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    if (request.method == 'MKCOL') {
      request.response.statusCode = HttpStatus.methodNotAllowed;
    } else if (request.method == 'PROPFIND') {
      if (propfindStalled) {
        // Accept the request and commit the headers, then never write (or
        // close) the body: simulates a provider that stalls mid-response.
        request.response.statusCode = propfindStatus;
        request.response.headers.contentLength = 1 << 20;
        await request.response.detachSocket(writeHeaders: true);
        return;
      }
      request.response.statusCode = propfindStatus;
      request.response.write(
        propfindBody ??
            '<d:multistatus xmlns:d="DAV:"><d:response>'
                '<d:href>/remote.php/dav/files/alice/TyLogVault/daily/2026/07/note.typ</d:href>'
                '<d:propstat><d:prop><d:getlastmodified>'
                '${remoteModifiedValue ?? HttpDate.format(remoteModified ?? DateTime.utc(2030))}'
                '</d:getlastmodified><d:getetag>$etag</d:getetag>'
                '<d:getcontentlength>${(remoteBytes ?? utf8.encode(remoteContent)).length}</d:getcontentlength>'
                '</d:prop></d:propstat>'
                '</d:response></d:multistatus>',
      );
    } else if (request.method == 'GET') {
      request.response.headers.set(HttpHeaders.etagHeader, etag);
      if (truncatedChunked) {
        // Chunked body that terminates cleanly but is shorter than the real
        // content; only the checksum header exposes the truncation.
        request.response.headers.set(
          'X-Hash-SHA256',
          sha256.convert(remoteBytes ?? utf8.encode(remoteContent)).toString(),
        );
        request.response.write(
          remoteContent.substring(0, remoteContent.length ~/ 2),
        );
        await request.response.close();
        return;
      }
      if (interrupted) {
        request.response.contentLength = 100;
        final socket = await request.response.detachSocket(writeHeaders: true);
        socket.add([1, 2, 3]);
        await socket.flush();
        socket.destroy();
        return;
      }
      if (remoteBytes != null) {
        request.response.add(remoteBytes);
      } else {
        request.response.write(remoteContent);
      }
    } else if (request.method == 'PUT') {
      final body = await request.fold<List<int>>(
        [],
        (all, bytes) => all..addAll(bytes),
      );
      uploads?.add({
        'body': utf8.decode(body),
        'contentLength': request.contentLength,
        'ifMatch': request.headers.value(HttpHeaders.ifMatchHeader),
        'ifNoneMatch': request.headers.value(HttpHeaders.ifNoneMatchHeader),
        'xHash': request.headers.value('x-hash'),
        'checksum': request.headers.value('oc-checksum'),
      });
      final status = request.uri.path.endsWith('/daily/2026/07/note.typ')
          ? putStatus
          : HttpStatus.created;
      request.response.statusCode = status;
      if (status < 400) {
        request.response.headers.set('OC-Etag', '"uploaded-1"');
        request.response.headers.set('X-Hash-SHA256', sha256.convert(body));
      }
    }
    await request.response.close();
  });
  return server;
}

class _MutableRemoteFile {
  const _MutableRemoteFile({
    required this.bytes,
    required this.etag,
    required this.modified,
  });

  final List<int> bytes;
  final String etag;
  final DateTime modified;
}

class _WebDavMetrics {
  int propfinds = 0;
  int archiveGets = 0;
  int moves = 0;
  int puts = 0;
  int individualGets = 0;
  int activeTransfers = 0;
  int maxTransfers = 0;
  // Depth:0 probes, Depth:1 folders and Depth:infinity listings, tracked
  // separately from [propfinds] (which counts both) so the no-change
  // shortcut tests can assert exactly which kind of PROPFIND happened.
  int depthZeroPropfinds = 0;
  int depthInfinityPropfinds = 0;
  final listedFolders = <String>[];
  final mkcols = <String, int>{};

  void startTransfer() {
    activeTransfers++;
    if (activeTransfers > maxTransfers) maxTransfers = activeTransfers;
  }

  void finishTransfer() => activeTransfers--;
}

_MutableRemoteFile _remoteText(String text) => _remoteBytes(utf8.encode(text));

_MutableRemoteFile _remoteBytes(List<int> bytes) => _MutableRemoteFile(
  bytes: bytes,
  etag: '"fixture-${sha256.convert(bytes)}"',
  modified: DateTime.utc(2030),
);

Future<HttpServer> _missingWebDavServer() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    request.response.statusCode = HttpStatus.notFound;
    await request.response.close();
  });
  return server;
}

/// A stand-in for a real Nextcloud collection etag: derived purely from the
/// current file map (path + etag of every entry), so it changes whenever the
/// map changes — whether that's a PUT/MOVE/DELETE routed through the server
/// handler below, or a test directly mutating `files` to simulate a change
/// from another client.
String _collectionEtag(Map<String, _MutableRemoteFile> files) {
  final buffer = StringBuffer();
  for (final key in files.keys.toList()..sort()) {
    buffer.write('$key:${files[key]!.etag}\n');
  }
  return '"col-${sha256.convert(utf8.encode(buffer.toString()))}"';
}

Future<HttpServer> _mutableWebDavServer(
  Map<String, _MutableRemoteFile> files, {

  /// Fires just before a PUT is evaluated, so a test can move the remote
  /// between the client's read and its write — the ETag race itself.
  FutureOr<void> Function(String path)? onBeforePut,
  bool unquotedPutEtag = false,
  bool omitPutEtag = false,
  FutureOr<void> Function(String path)? onAfterPut,
  bool ignoreDepthOne = false,
  bool rejectDelete = false,
  bool rejectMove = false,
  bool includeChecksums = false,
  // Simulates files this app PUT before the OC-Checksum header case fix:
  // the server still stores the lowercase `sha256:` type, which is what
  // makes Nextcloud Desktop refuse to sync the file. A path stops being
  // served lowercase once a real PUT (re-)uploads it, matching how the
  // repair actually clears the poisoned state server-side.
  bool lowercaseChecksums = false,
  bool serveArchive = false,
  Duration archiveChunkDelay = Duration.zero,
  bool changeSnapshotAfterArchive = false,
  String? interruptGetOnce,
  String? lockGetOnce,
  bool gzipGets = false,
  int lockStatus = 423,
  bool interruptMkcolOnce = false,
  Map<String, int>? getCounts,
  Duration transferDelay = Duration.zero,
  _WebDavMetrics? metrics,
  Map<String, String>? folderEtags,
  List<Map<String, Object?>>? uploads,
  List<Map<String, Object?>>? chunkRequests,
  bool interruptChunk3Once = false,
  bool Function()? serverError,
  FutureOr<bool> Function(HttpRequest request, String path)? intercept,
  String root = '/remote.php/dav/files/alice/TyLogVault/',
}) async {
  var version = 0;
  var interrupted = false;
  final locked = <String>{};
  var mkcolInterrupted = false;
  var archiveChanged = false;
  final upgradedChecksums = <String>{};
  final chunks = <String, Map<String, List<int>>>{};
  var chunkInterrupted = false;
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    if (serverError?.call() == true) {
      await request.drain<void>();
      request.response.statusCode = HttpStatus.internalServerError;
      await request.response.close();
      return;
    }
    final decodedPath = Uri.decodeComponent(request.uri.path);
    final path = decodedPath.startsWith(root)
        ? decodedPath.substring(root.length)
        : '';
    if (await intercept?.call(request, path) == true) return;
    const uploadsRoot = '/remote.php/dav/uploads/alice/';
    if (decodedPath.startsWith(uploadsRoot)) {
      final parts = decodedPath.substring(uploadsRoot.length).split('/');
      final id = parts.first;
      final name = parts.last;
      chunkRequests?.add({
        'method': request.method,
        'id': id,
        'name': name,
        // Destination conditions as real Nextcloud honours them on MOVE.
        'ifMatch': RegExp(
          r'\(\[(.*)\]\)',
        ).firstMatch(request.headers.value('if') ?? '')?.group(1),
        'ifNoneMatch': request.headers.value('overwrite') == 'F' ? '*' : null,
        'checksum': request.headers.value('oc-checksum'),
      });
      if (request.method == 'MKCOL') {
        request.response.statusCode = chunks.containsKey(id) ? 405 : 201;
        chunks.putIfAbsent(id, () => {});
      } else if (request.method == 'PUT') {
        final body = await request.fold<List<int>>(
          [],
          (all, b) => all..addAll(b),
        );
        if (interruptChunk3Once && name == '00003' && !chunkInterrupted) {
          chunkInterrupted = true;
          final socket = await request.response.detachSocket(
            writeHeaders: false,
          );
          socket.destroy();
          return;
        } else {
          chunks[id]![name] = body;
          request.response.statusCode = 201;
        }
      } else if (request.method == 'MOVE') {
        final destination = Uri.decodeComponent(
          Uri.parse(request.headers.value('destination')!).path,
        );
        final target = destination.substring(root.length);
        await onBeforePut?.call(target);
        final existing = files[target];
        final ifMatch = RegExp(
          r'\(\[(.*)\]\)',
        ).firstMatch(request.headers.value('if') ?? '')?.group(1);
        // If-Match/If-None-Match test the upload source on a real server:
        // sending them is always a 412.
        if (request.headers.value('if-match') != null ||
            request.headers.value('if-none-match') != null ||
            (ifMatch != null && existing?.etag != ifMatch) ||
            (request.headers.value('overwrite') == 'F' && existing != null)) {
          request.response.statusCode = 412;
        } else {
          final parts = chunks[id]!;
          final body = [
            for (final key in parts.keys.toList()..sort()) ...parts[key]!,
          ];
          final hash = sha256.convert(body).toString();
          expect(request.headers.value('oc-checksum'), 'SHA256:$hash');
          final etag = '"upload-${version++}"';
          files[target] = _MutableRemoteFile(
            bytes: body,
            etag: etag,
            modified: DateTime.now().toUtc(),
          );
          upgradedChecksums.add(target);
          request.response.statusCode = 201;
          if (!omitPutEtag) {
            request.response.headers.set(
              'oc-etag',
              unquotedPutEtag ? etag.replaceAll('"', '') : etag,
            );
          }
          request.response.headers.set('x-hash-sha256', hash);
          await onAfterPut?.call(target);
          chunks.remove(id);
        }
      }
      await request.response.close();
      return;
    }
    if (request.method == 'MKCOL') {
      metrics?.mkcols.update(
        request.uri.path,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
      if (interruptMkcolOnce && !mkcolInterrupted) {
        mkcolInterrupted = true;
        final socket = await request.response.detachSocket(writeHeaders: false);
        socket.destroy();
        return;
      }
      request.response.statusCode = HttpStatus.methodNotAllowed;
    } else if (request.method == 'PROPFIND') {
      metrics?.propfinds++;
      final requestedDepth = request.headers.value('Depth');
      final depth = ignoreDepthOne && requestedDepth == '1'
          ? 'infinity'
          : requestedDepth;
      if (requestedDepth == '0') {
        metrics?.depthZeroPropfinds++;
      } else if (requestedDepth == 'infinity') {
        metrics?.depthInfinityPropfinds++;
      }
      if (requestedDepth == '1') metrics?.listedFolders.add(path);
      if (path.isNotEmpty && !path.endsWith('/')) {
        // Single-resource probe (resolveConflict's etag check): one
        // response for that path only, or 404 if it doesn't exist.
        final file = files[path];
        if (file == null) {
          request.response.statusCode = HttpStatus.notFound;
        } else {
          final checksum = sha256.convert(file.bytes);
          final serveLowercase =
              lowercaseChecksums && !upgradedChecksums.contains(path);
          final checksumType = serveLowercase ? 'sha256' : 'SHA256';
          request.response.statusCode = 207;
          request.response.write(
            '<d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">'
            '<d:response><d:href>${Uri(path: '$root$path')}</d:href>'
            '<d:propstat><d:prop><d:getlastmodified>'
            '${HttpDate.format(file.modified)}'
            '</d:getlastmodified><d:getetag>${file.etag}</d:getetag>'
            '<d:getcontentlength>${file.bytes.length}</d:getcontentlength>'
            '${includeChecksums || lowercaseChecksums ? '<oc:checksums><oc:checksum>$checksumType:$checksum</oc:checksum></oc:checksums>' : ''}'
            '</d:prop></d:propstat></d:response>'
            '</d:multistatus>',
          );
        }
        await request.response.close();
        return;
      }
      request.response.statusCode = 207;
      request.response.write(
        '<d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">',
      );
      // The root collection's own entry: a real Nextcloud server's etag here
      // changes whenever anything beneath it changes, which is what the
      // no-change shortcut probes for. Computed fresh from current file
      // state so it reacts to direct test mutations of `files`, not just
      // PUT/MOVE/DELETE routed through this handler.
      request.response.write(
        '<d:response><d:href>${Uri(path: '$root$path')}</d:href>'
        '<d:propstat><d:prop><d:getetag>${_collectionEtag({for (final e in files.entries)
          if (e.key.startsWith(path)) e.key: e.value})}</d:getetag>'
        '<d:resourcetype><d:collection/></d:resourcetype>'
        '</d:prop></d:propstat></d:response>',
      );
      if (depth != '0') {
        final folders = <String>{};
        for (final key in files.keys) {
          if (!key.startsWith(path)) continue;
          final parts = key.substring(path.length).split('/')..removeLast();
          var folder = path;
          for (final part in parts) {
            folder += '$part/';
            folders.add(folder);
            if (depth == '1') break;
          }
        }
        for (final folder in folders) {
          final etag =
              folderEtags?[folder] ??
              _collectionEtag({
                for (final e in files.entries)
                  if (e.key.startsWith(folder)) e.key: e.value,
              });
          request.response.write(
            '<d:response><d:href>${Uri(path: '$root$folder')}</d:href>'
            '<d:propstat><d:prop><d:getetag>$etag</d:getetag>'
            '<d:resourcetype><d:collection/></d:resourcetype>'
            '</d:prop></d:propstat></d:response>',
          );
        }
        for (final entry in files.entries) {
          if (!entry.key.startsWith(path) ||
              (depth == '1' &&
                  entry.key.substring(path.length).contains('/'))) {
            continue;
          }
          final checksum = sha256.convert(entry.value.bytes);
          final serveLowercase =
              lowercaseChecksums && !upgradedChecksums.contains(entry.key);
          final checksumType = serveLowercase ? 'sha256' : 'SHA256';
          request.response.write(
            '<d:response><d:href>${Uri(path: '$root${entry.key}')}</d:href>'
            '<d:propstat><d:prop><d:getlastmodified>'
            '${HttpDate.format(entry.value.modified)}'
            '</d:getlastmodified><d:getetag>${entry.value.etag}</d:getetag>'
            '<d:getcontentlength>${entry.value.bytes.length}</d:getcontentlength>'
            '${includeChecksums || lowercaseChecksums ? '<oc:checksums><oc:checksum>$checksumType:$checksum</oc:checksum></oc:checksums>' : ''}'
            '</d:prop></d:propstat></d:response>',
          );
        }
      }
      request.response.write('</d:multistatus>');
    } else if (request.method == 'GET') {
      if (path.isEmpty) {
        metrics?.archiveGets++;
        if (!serveArchive) {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
          return;
        }
        final archive = Archive();
        for (final entry in files.entries) {
          archive.addFile(
            ArchiveFile.bytes('TyLogVault/${entry.key}', entry.value.bytes),
          );
        }
        final bytes = ZipEncoder().encodeBytes(archive);
        request.response.headers.contentType = ContentType(
          'application',
          'zip',
        );
        request.response.contentLength = bytes.length;
        if (archiveChunkDelay > Duration.zero) {
          final first = bytes.length ~/ 3;
          final second = bytes.length * 2 ~/ 3;
          request.response.add(bytes.sublist(0, first));
          await request.response.flush();
          await Future<void>.delayed(archiveChunkDelay);
          request.response.add(bytes.sublist(first, second));
          await request.response.flush();
          await Future<void>.delayed(archiveChunkDelay);
          request.response.add(bytes.sublist(second));
        } else {
          request.response.add(bytes);
        }
        if (changeSnapshotAfterArchive && !archiveChanged && files.isNotEmpty) {
          archiveChanged = true;
          final first = files.entries.first;
          files[first.key] = _MutableRemoteFile(
            bytes: first.value.bytes,
            etag: '"changed-after-archive"',
            modified: first.value.modified.add(const Duration(seconds: 1)),
          );
        }
        await request.response.close();
        return;
      }
      getCounts?.update(path, (count) => count + 1, ifAbsent: () => 1);
      metrics?.individualGets++;
      metrics?.startTransfer();
      try {
        if (transferDelay != Duration.zero) await Future.delayed(transferDelay);
        final file = files[path];
        if (file == null) {
          request.response.statusCode = HttpStatus.notFound;
        } else if (path == lockGetOnce && !locked.contains(path)) {
          locked.add(path);
          request.response.statusCode = lockStatus;
        } else if (!interrupted && path == interruptGetOnce) {
          interrupted = true;
          request.response.contentLength = file.bytes.length + 10;
          final socket = await request.response.detachSocket(
            writeHeaders: true,
          );
          socket.add(file.bytes.take(1).toList());
          await socket.flush();
          socket.destroy();
          return;
        } else if (gzipGets &&
            (request.headers.value(HttpHeaders.acceptEncodingHeader) ?? '')
                .contains('gzip')) {
          // Like Cloudflare: gzip body, Content-Length of the compressed bytes.
          final packed = gzip.encode(file.bytes);
          request.response.headers.set(
            HttpHeaders.etagHeader,
            '"${file.etag.replaceAll('"', '')}-gzip"',
          );
          request.response.headers.set(
            HttpHeaders.contentEncodingHeader,
            'gzip',
          );
          request.response.contentLength = packed.length;
          request.response.add(packed);
        } else {
          request.response.headers.set(HttpHeaders.etagHeader, file.etag);
          request.response.add(file.bytes);
        }
      } finally {
        metrics?.finishTransfer();
      }
    } else if (request.method == 'PUT') {
      metrics?.puts++;
      metrics?.startTransfer();
      try {
        if (transferDelay != Duration.zero) await Future.delayed(transferDelay);
        final bytes = await request.fold<List<int>>(
          [],
          (all, chunk) => all..addAll(chunk),
        );
        uploads?.add({
          'path': path,
          'body': utf8.decode(bytes),
          'checksum': request.headers.value('oc-checksum'),
          'ifMatch': request.headers.value(HttpHeaders.ifMatchHeader),
          'ifNoneMatch': request.headers.value(HttpHeaders.ifNoneMatchHeader),
        });
        await onBeforePut?.call(path);
        // Real Nextcloud honours If-Match on PUT: a stale etag means the
        // remote moved since the client last looked, and answers 412.
        final ifMatch = request.headers.value(HttpHeaders.ifMatchHeader);
        final existing = files[path];
        if ((ifMatch != null &&
                (existing == null || existing.etag != ifMatch)) ||
            (request.headers.value(HttpHeaders.ifNoneMatchHeader) == '*' &&
                existing != null)) {
          request.response.statusCode = HttpStatus.preconditionFailed;
          await request.response.close();
          return;
        }
        upgradedChecksums.add(path);
        final etag = '"upload-${version++}"';
        files[path] = _MutableRemoteFile(
          bytes: bytes,
          etag: etag,
          modified: DateTime.now().toUtc(),
        );
        request.response.statusCode = HttpStatus.created;
        // Real Nextcloud sends OC-Etag unquoted while PROPFIND getetag is quoted.
        if (!omitPutEtag) {
          request.response.headers.set(
            'OC-Etag',
            unquotedPutEtag ? etag.replaceAll('"', '') : etag,
          );
        }
        await onAfterPut?.call(path);
        request.response.headers.set('X-Hash-SHA256', sha256.convert(bytes));
      } finally {
        metrics?.finishTransfer();
      }
    } else if (request.method == 'MOVE') {
      metrics?.moves++;
      final source = files[path];
      final destinationValue = request.headers.value('destination');
      final destination = destinationValue == null
          ? null
          : Uri.decodeComponent(Uri.parse(destinationValue).path);
      final target = destination != null && destination.startsWith(root)
          ? destination.substring(root.length)
          : null;
      final ifMatch = request.headers.value(HttpHeaders.ifMatchHeader);
      if (rejectMove || source == null || ifMatch != source.etag) {
        request.response.statusCode = HttpStatus.preconditionFailed;
      } else if (target == null ||
          files.containsKey(target) ||
          request.headers.value('overwrite')?.toUpperCase() != 'F') {
        request.response.statusCode = HttpStatus.preconditionFailed;
      } else {
        files.remove(path);
        files[target] = source;
        request.response.statusCode = HttpStatus.created;
        request.response.headers.set('OC-Etag', source.etag);
      }
    } else if (request.method == 'DELETE') {
      if (rejectDelete) {
        request.response.statusCode = HttpStatus.preconditionFailed;
      } else {
        files.remove(path);
        request.response.statusCode = HttpStatus.noContent;
      }
    }
    await request.response.close();
  });
  return server;
}

/// Deterministic Unicode filesystem, independent of the host filesystem.
class _UnicodeStorage extends VaultStorage {
  _UnicodeStorage({required this.insensitive});
  final bool insensitive;
  final files = <String, Uint8List>{};
  final deleted = <String>[];
  final modified = <String, DateTime>{};
  String _actual(String path) => insensitive
      ? files.keys.firstWhere(
          (p) => unorm.nfc(p) == unorm.nfc(path),
          orElse: () => path,
        )
      : path;
  @override
  Future<bool> exists(String path) async => files.containsKey(_actual(path));
  @override
  Future<void> createDirectory(String path) async {}
  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async => [
    for (final p in files.keys)
      if (path.isEmpty || p.startsWith('$path/')) (await stat(p))!,
  ];
  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final actual = _actual(path);
    final bytes = files[actual];
    return bytes == null
        ? null
        : VaultStorageEntry(
            path: actual,
            isDirectory: false,
            size: bytes.length,
            modified: modified[actual],
          );
  }

  @override
  Future<Uint8List> readBytes(String path) async => files[_actual(path)]!;
  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    final actual = _actual(path);
    files[actual] = Uint8List.fromList(bytes);
    modified[actual] = DateTime.now();
  }

  @override
  Future<void> delete(String path) async {
    deleted.add(path);
    files.remove(_actual(path));
  }

  @override
  Future<String> hash(String path) async =>
      sha256.convert(await readBytes(path)).toString();
}
