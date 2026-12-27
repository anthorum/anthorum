import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import '../support/temp_dir.dart';
import 'support/webdav_server.dart';

/// The app is closed after [deletesLeft] more deletes.
class _StoppingStorage extends LocalVaultStorage {
  _StoppingStorage(super.root);

  int? deletesLeft;

  @override
  Future<void> delete(String path) async {
    if (deletesLeft case final left?) {
      if (left == 0) throw StateError('closed');
      deletesLeft = left - 1;
    }
    await super.delete(path);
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

  test('A24 interleaved engines never conflict with their own upload', () async {
    const path = 'notes/typing.typ';
    var armed = false;
    final uploaded = Completer<void>();
    final release = Completer<void>();
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(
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
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    await vault.saveNote(
      path,
      '#show: tylog.note.with(id: "typing", title: "Typing")\n#tylog.task(id: "t", text: "z")',
    );
    armed = true;
    final startup = NextcloudSync(
      nextcloudConfig(server),
    ).sync(vault, trigger: 'startup');
    await uploaded.future;
    await vault.saveNote(
      path,
      '#show: tylog.note.with(id: "typing", title: "Typing")\n#tylog.task(id: "t", text: "zzprobe")',
    );
    var pollStarted = false;
    final poll = NextcloudSync(
      nextcloudConfig(server),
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
      final remote = <String, RemoteFile>{};
      final dav = await webDavServer(remote);
      final root = await Directory.systemTemp.createTemp('app-state-');
      addTearDown(() => dav.close(force: true));
      addTearDown(() => deleteTempDir(root));
      final vault = Vault(root);
      await vault.ensureCreated();
      await NextcloudSync(nextcloudConfig(dav)).sync(vault);
      for (final MapEntry(key: path, value: text) in local.entries) {
        await vault.storage.createDirectory(
          path.substring(0, path.lastIndexOf('/')),
        );
        await vault.storage.writeText(path, text);
        remote[path] = RemoteFile(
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
      await NextcloudSync(nextcloudConfig(dav)).sync(Vault(root));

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
      await NextcloudSync(nextcloudConfig(dav)).sync(Vault(root));
      await vault.storage.delete(record);
      remote[record] = RemoteFile(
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
      await NextcloudSync(nextcloudConfig(dav)).sync(Vault(root));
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
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote);
    final root = await Directory.systemTemp.createTemp('agent-record-');
    addTearDown(() => server.close(force: true));
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    await vault.ensureCreated();
    await vault.storage.createDirectory('notes/records/news-item');
    await vault.storage.writeText(path, record('pending'));
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    await NextcloudSync(nextcloudConfig(server)).sync(vault);

    remote[path] = RemoteFile(
      bytes: utf8.encode(record('published')),
      etag: '"bot"',
      modified: DateTime.now().toUtc(),
    );
    await vault.storage.writeText(path, record('queued'));
    var result = await NextcloudSync(nextcloudConfig(server)).sync(Vault(root));
    expect(result.conflicts, 0);
    expect(await vault.storage.readText(path), record('published'));
    expect(
      ((await traceEvents(vault)).last['decisions'] as List)
          .cast<Map>()
          .singleWhere((d) => d['path'] == path)['reason'],
      'auto-resolved-agent-record',
    );

    // A record a person took over (another owner) still asks.
    remote[path] = RemoteFile(
      bytes: utf8.encode(record('skipped')),
      etag: '"bot-2"',
      modified: DateTime.now().toUtc(),
    );
    await vault.storage.writeText(path, record('pending', owner: 'me'));
    result = await NextcloudSync(nextcloudConfig(server)).sync(Vault(root));
    expect(result.conflicts, 1);
  });

  test('a waiting conflict on a long page settles by a merge', () async {
    // 2026-12-26: a board of 3,560 lines stopped for its length and then
    // waited, while its edits no longer reached the server.
    const path = 'projects/board.typ';
    String board({String first = 'todo', String last = 'todo'}) => [
      for (var i = 0; i < 2600; i++)
        'task $i ${i == 100
            ? first
            : i == 2500
            ? last
            : 'todo'}',
      '',
    ].join('\n');
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote);
    final root = await Directory.systemTemp.createTemp('long-conflict-');
    addTearDown(() => server.close(force: true));
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    await vault.ensureCreated();
    await vault.saveNote(path, board());
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    await NextcloudSync(nextcloudConfig(server)).sync(vault);

    final theirs = utf8.encode(board(last: 'moved'));
    remote[path] = RemoteFile(
      bytes: theirs,
      etag: '"phone"',
      modified: DateTime.now().toUtc(),
    );
    await vault.saveNote(path, board(first: 'doing'));
    await createSyncConflict(
      vault,
      path,
      localBytes: utf8.encode(board(first: 'doing')),
      remoteBytes: theirs,
    );
    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(result.conflicts, 0);
    expect(await loadSyncConflicts(vault), isEmpty);
    final both = board(first: 'doing', last: 'moved');
    expect(await vault.storage.readText(path), both);
    expect(utf8.decode(remote[path]!.bytes), both);
  });

  test(
    'a page that came from another device merges by its last text',
    () async {
      // The same board, once with its last text downloaded and once too long
      // for a receipt; another program edits it here, not the app.
      for (final (name, padding) in [('downloaded', ''), ('long', 'x' * 120)]) {
        const path = 'projects/board.typ';
        String board(
          int round, {
          String first = 'todo',
          String last = 'todo',
        }) => [
          'round $round',
          for (var i = 0; i < 2600; i++)
            'task $i $padding ${i == 100
                ? first
                : i == 2500
                ? last
                : 'todo'}',
          '',
        ].join('\n');
        final remote = <String, RemoteFile>{};
        final server = await webDavServer(remote);
        final root = await Directory.systemTemp.createTemp('synced-text-');
        addTearDown(() => server.close(force: true));
        addTearDown(() => deleteTempDir(root));
        final vault = Vault(root);
        await vault.ensureCreated();
        Future<SyncResult> sync() =>
            NextcloudSync(nextcloudConfig(server)).sync(Vault(root));
        void theirs(String text, String etag) => remote[path] = RemoteFile(
          bytes: utf8.encode(text),
          etag: etag,
          modified: DateTime.now().toUtc(),
        );
        await vault.saveNote(path, board(1));
        await sync();
        await sync();
        if (name == 'downloaded') {
          theirs(board(2), '"two"');
          await sync();
          expect(await vault.storage.readText(path), board(2));
          expect(
            await vault.hasLocalRevision(
              path,
              sha256.convert(utf8.encode(board(2))).toString(),
            ),
            isFalse,
            reason: 'a text from the other side is not one this device wrote',
          );
        }
        final round = name == 'downloaded' ? 2 : 1;
        theirs(board(round, last: 'moved'), '"three"');
        await vault.storage.writeText(path, board(round, first: 'doing'));
        final result = await sync();
        expect(result.conflicts, 0, reason: name);
        final both = board(round, first: 'doing', last: 'moved');
        expect(await vault.storage.readText(path), both, reason: name);
        expect(utf8.decode(remote[path]!.bytes), both, reason: name);
      }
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
    'conflict resolution retains the uploaded hash when autosave lands during PUT',
    () async {
      const path = 'notes/resolve-race.typ';
      final root = await Directory.systemTemp.createTemp('tylog-resolve-race-');
      final vault = Vault(root);
      final remote = <String, RemoteFile>{};
      var armed = false;
      final server = await webDavServer(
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
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      await vault.storage.writeText(path, 'local choice');
      remote[path] = remoteText('peer choice');
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      final conflict = (await loadSyncConflicts(vault)).single;
      armed = true;
      await NextcloudSync(
        nextcloudConfig(server),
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
      await NextcloudSync(nextcloudConfig(server)).sync(vault);
      expect(utf8.decode(remote[path]!.bytes), 'late autosave');
    },
  );

  test('a conflict between two programs on this device waits for the person, '
      'and the server gets nothing until then', () async {
    const path = 'notes/plan.typ';
    final remote = <String, RemoteFile>{path: remoteText('first')};
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_local_conf_');
    final vault = Vault(dir);
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    await vault.ensureCreated();
    Future<void> sync() => NextcloudSync(nextcloudConfig(server)).sync(vault);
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

  test('closed before the page is written, the app keeps the typed text in '
      'its question', () async {
    const path = 'notes/plan.typ';
    final dir = await Directory.systemTemp.createTemp('anthorum_half_save_');
    addTearDown(() => deleteTempDir(dir));
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText(path, 'from another program');
    Future<void> ask(String typed) => createSyncConflict(
      vault,
      path,
      localBytes: utf8.encode(typed),
      remoteBytes: utf8.encode('from another program'),
      local: true,
    );
    await ask('typed');
    // The next start is later than the minute a running save was given.
    final record = (await loadSyncConflicts(vault)).single.recordPath;
    final json = jsonDecode(await vault.storage.readText(record)) as Map;
    json['createdAt'] = DateTime.now()
        .subtract(const Duration(hours: 1))
        .toUtc()
        .toIso8601String();
    await vault.storage.writeText(record, jsonEncode(json));
    final kept = (await loadSyncConflicts(vault)).single;
    expect(await vault.storage.readText(kept.localSnapshot!), 'typed');

    // Two equal texts are no question.
    await ask('from another program');
    expect(await loadSyncConflicts(vault), isEmpty);
  });

  test('closed while it removes a conflict, the app leaves no question '
      'without its texts', () async {
    const path = 'notes/plan.typ';
    final dir = await Directory.systemTemp.createTemp('anthorum_killed_');
    addTearDown(() => deleteTempDir(dir));
    for (var stop = 1; stop <= 3; stop++) {
      final storage = _StoppingStorage(dir);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      await vault.saveNote(path, 'typed');
      await createSyncConflict(
        vault,
        path,
        localBytes: utf8.encode('typed'),
        remoteBytes: utf8.encode('from the phone'),
      );
      storage.deletesLeft = stop - 1;
      await expectLater(endSyncConflict(vault, path), throwsStateError);

      for (final conflict in await loadSyncConflicts(Vault(dir))) {
        expect(
          await vault.storage.readText(conflict.remoteSnapshot!),
          'from the phone',
        );
      }
    }
  });

  test('a conflict whose texts an older version removed is dropped', () async {
    final dir = await Directory.systemTemp.createTemp('anthorum_empty_');
    addTearDown(() => deleteTempDir(dir));
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.saveNote('notes/plan.typ', 'typed');
    await createSyncConflict(
      vault,
      'notes/plan.typ',
      localBytes: utf8.encode('typed'),
      remoteBytes: utf8.encode('from the phone'),
    );
    final conflict = (await loadSyncConflicts(vault)).single;
    await vault.storage.delete(conflict.localSnapshot!);
    expect(await loadSyncConflicts(vault), hasLength(1));
    await vault.storage.delete(conflict.remoteSnapshot!);
    expect(await loadSyncConflicts(vault), isEmpty);
    expect(await vault.storage.exists(conflict.recordPath), isFalse);
  });

  test('texts of a conflict that is gone are removed after 30 days', () async {
    final server = await webDavServer(<String, RemoteFile>{});
    final dir = await Directory.systemTemp.createTemp('anthorum_left_');
    addTearDown(() async {
      await server.close(force: true);
      await deleteTempDir(dir);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    final folder = Directory('${dir.path}/.anthorum/conflicts');
    await folder.create(recursive: true);
    for (final (name, days) in [
      ('gone.remote', 31),
      ('fresh.remote', 1),
      ('asked.remote', 31),
      ('asked.json', 31),
    ]) {
      final file = File('${folder.path}/$name');
      await file.writeAsString('{}');
      await file.setLastModified(DateTime.now().subtract(Duration(days: days)));
    }
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect([
      for (final file in folder.listSync()) file.uri.pathSegments.last,
    ], unorderedEquals(['fresh.remote', 'asked.remote', 'asked.json']));
  });

  // The server still differs, or is back at a text that this device sent.
  for (final settled in [false, true]) {
    test("another program's text found while a sync runs keeps its question, "
        '${settled ? 'server settled' : 'server differs'}', () async {
      const path = 'notes/plan.typ';
      final remote = <String, RemoteFile>{path: remoteText('first')};
      late final Vault vault;
      var armed = false;
      final server = await webDavServer(
        remote,
        onBeforeGet: (get) async {
          if (!armed || get != path) return;
          armed = false;
          await createSyncConflict(
            vault,
            path,
            localBytes: utf8.encode('typed'),
            remoteBytes: utf8.encode('from another program'),
            local: true,
          );
        },
      );
      final dir = await Directory.systemTemp.createTemp('anthorum_found_');
      vault = Vault(dir);
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      await vault.ensureCreated();
      Future<void> sync() => NextcloudSync(nextcloudConfig(server)).sync(vault);
      Future<String> asked() async => vault.storage.readText(
        (await loadSyncConflicts(vault)).single.remoteSnapshot!,
      );
      await sync();
      await vault.saveNote(path, 'second');
      await sync();
      final sent = utf8.decode(remote[path]!.bytes);
      await vault.saveNote(path, 'typed');
      remote[path] = remoteText('from the phone');
      if (settled) {
        await sync();
        expect(await asked(), 'from the phone');
        remote[path] = remoteText(sent);
      }

      armed = true;
      await sync();
      expect(armed, isFalse);
      expect(await asked(), contains('from another program'));

      // Once it is answered, the server's text has its turn.
      await endSyncConflict(vault, path);
      await sync();
      if (settled) {
        expect(await loadSyncConflicts(vault), isEmpty);
        expect(utf8.decode(remote[path]!.bytes), contains('typed'));
      } else {
        expect(await asked(), 'from the phone');
      }
    });
  }

  test('empty remote note is repaired from the local note', () async {
    final uploads = <Map<String, Object?>>[];
    final server = await fixedWebDavServer(uploads: uploads);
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
      nextcloudConfig(server),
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
    final server = await fixedWebDavServer(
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

    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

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

    final server = await fixedWebDavServer(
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

    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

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

  test('legacy identical and empty conflict copies are cleaned', () async {
    final server = await fixedWebDavServer(remoteContent: 'keep note');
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

    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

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
    final server = await fixedWebDavServer(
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

    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

    expect(await note.readAsString(), 'local note');
    expect(result.conflicts, 1);
    final conflict = (await loadSyncConflicts(vault)).single;
    expect(
      await vault.storage.readText(conflict.remoteSnapshot!),
      'remote note',
    );

    final retry = await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(retry.downloaded, 0);
    expect(await note.readAsString(), 'local note');
  });

  test('touching unchanged content does not create a conflict', () async {
    final server = await fixedWebDavServer(remoteContent: 'same note');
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
    await seedCursor(vault, 'daily/2026/07/note.typ', note, '"remote-1"');
    await note.setLastModified(DateTime.utc(2040));

    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

    expect(result.conflicts, 0);
    expect(await note.readAsString(), 'same note');
  });

  test('autosave landing between hash and upload stays consistent', () async {
    final remote = <String, RemoteFile>{};
    final uploads = <Map<String, Object?>>[];
    final server = await webDavServer(remote, uploads: uploads);
    final dir = await Directory.systemTemp.createTemp('anthorum_midwrite_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final storage = MidSyncWriteStorage(dir);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/a.typ', 'v1');
    await NextcloudSync(nextcloudConfig(server)).sync(vault);

    // The user edits (v2), a sync starts, and the 400ms autosave lands v3
    // in the window between the engine hashing the file and reading its
    // bytes for upload. Body, OC-Checksum, and cursor must all describe
    // the same snapshot — otherwise the *next* sync manufactures a
    // "both-changed" conflict out of this device's own upload.
    await vault.storage.writeText('notes/a.typ', 'v2');
    storage.armPath = 'notes/a.typ';
    storage.armContent = 'v3';
    final second = await NextcloudSync(nextcloudConfig(server)).sync(vault);

    expect(second.conflicts, 0);
    expect(second.uploaded, greaterThanOrEqualTo(1));
    final put = uploads.lastWhere((u) => u['path'] == 'notes/a.typ');
    expect(put['body'], 'v3');
    expect(put['checksum'], 'SHA256:${sha256.convert(utf8.encode('v3'))}');
    expect(utf8.decode(remote['notes/a.typ']!.bytes), 'v3');

    final third = await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(third.uploaded, 0);
    expect(third.downloaded, 0);
    expect(third.conflicts, 0);
  });

  test('remote edit cannot replace a note edited during sync', () async {
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_edit_guard_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/editing.typ', 'saved text');
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    remote['notes/editing.typ'] = RemoteFile(
      bytes: utf8.encode('remote edit'),
      etag: '"remote-edit"',
      modified: DateTime.now().toUtc().add(const Duration(seconds: 1)),
    );

    await expectLater(
      NextcloudSync(
        nextcloudConfig(server),
        canReplaceLocal: (_) => false,
      ).sync(vault),
      throwsA(isA<SyncDeferred>()),
    );

    expect(await vault.storage.readText('notes/editing.typ'), 'saved text');
  });

  test('binary conflicts remain binary and preserve both snapshots', () async {
    final remote = <String, RemoteFile>{
      'assets/data.bin': RemoteFile(
        bytes: const [4, 5, 6],
        etag: '"remote"',
        modified: DateTime.now().toUtc(),
      ),
    };
    final server = await webDavServer(remote);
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

    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    final conflict = (await loadSyncConflicts(
      vault,
    )).singleWhere((item) => item.path == 'assets/data.bin');

    expect(conflict.isText, isFalse);
    expect(await vault.storage.readBytes(conflict.localSnapshot!), [1, 2, 3]);
    expect(await vault.storage.readBytes(conflict.remoteSnapshot!), [4, 5, 6]);

    await NextcloudSync(
      nextcloudConfig(server),
    ).resolveConflict(vault, conflict, SyncConflictResolution.keepRemote);
    expect(await vault.storage.readBytes('assets/data.bin'), [4, 5, 6]);
    expect(await loadSyncConflicts(vault), isEmpty);
  });

  test('keep local resolves with edits made after the conflict', () async {
    final remote = <String, RemoteFile>{
      'notes/live.typ': RemoteFile(
        bytes: utf8.encode('remote note'),
        etag: '"remote"',
        modified: DateTime.now().toUtc(),
      ),
    };
    final server = await webDavServer(remote);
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
      nextcloudConfig(server),
    ).resolveConflict(vault, conflict, SyncConflictResolution.keepLocal);

    expect(await vault.storage.readText('notes/live.typ'), 'updated local');
    expect(utf8.decode(remote['notes/live.typ']!.bytes), 'updated local');
    expect(await loadSyncConflicts(vault), isEmpty);
  });

  test('a conflict already recorded on a donor clears itself', () async {
    // The P30 carried exactly this record after its version-10 rebuild. The
    // sync loop skips a conflicted path before reaching the branches that know
    // a donor is regenerable, so without this the record outlives the fix that
    // stops new ones being made.
    const donor = '_system/index/cli-7e1afd3ac405.json';
    final remote = <String, RemoteFile>{
      donor: remoteText('{"schema":4,"from":"desktop"}'),
    };
    final server = await webDavServer(remote);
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

    await NextcloudSync(nextcloudConfig(server)).sync(vault, trigger: 'poll');

    expect(await loadSyncConflicts(vault), isEmpty);
    expect(await vault.storage.readText(donor), contains('desktop'));
  });

  test('two devices disagreeing about a donor is not a conflict', () async {
    // The same rule on the first-sync path: no cursor, both sides present and
    // different. A user has no business arbitrating between two derived
    // indexes.
    const donor = '_system/index/peer.json';
    final remote = <String, RemoteFile>{
      donor: remoteText('{"schema":4,"from":"peer"}'),
    };
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_donor_first_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText(donor, '{"schema":4,"from":"me"}');

    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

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

    Future<({Vault vault, HttpServer server, Map<String, RemoteFile> remote})>
    setup({required String local, required String remoteText}) async {
      final remote = <String, RemoteFile>{
        'notes/day.typ': RemoteFile(
          bytes: utf8.encode(remoteText),
          etag: '"remote"',
          modified: DateTime.now().toUtc(),
        ),
      };
      final server = await webDavServer(remote);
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
        nextcloudConfig(s.server),
      ).sync(s.vault, trigger: 'poll');

      expect(result.conflicts, 0);
      expect(result.downloaded, 1);
      expect(await s.vault.storage.readText('notes/day.typ'), extended);
      expect(await loadSyncConflicts(s.vault), isEmpty);
    });

    test('the longer local is uploaded, not queued for review', () async {
      final s = await setup(local: extended, remoteText: base);
      final result = await NextcloudSync(
        nextcloudConfig(s.server),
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
        nextcloudConfig(s.server),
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
      final remote = <String, RemoteFile>{
        'notes/live.typ': remoteText('remote note'),
      };
      final server = await webDavServer(remote);
      final dir = await Directory.systemTemp.createTemp('anthorum_converge_');
      addTearDown(() async {
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      final vault = Vault(dir);
      await vault.ensureCreated();
      await vault.storage.writeText('notes/live.typ', 'local A');
      await NextcloudSync(nextcloudConfig(server)).sync(vault, trigger: 'poll');
      final conflict = (await loadSyncConflicts(vault)).single;

      // The user edits on after the record was written...
      await vault.storage.writeText('notes/live.typ', 'local C');
      // ...and a peer uploads exactly the frozen local snapshot.
      remote['notes/live.typ'] = RemoteFile(
        bytes: utf8.encode('local A'),
        etag: '"peer-uploaded"',
        modified: DateTime.now().toUtc(),
      );

      await expectLater(
        () => NextcloudSync(
          nextcloudConfig(server),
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
    final remote = <String, RemoteFile>{
      'notes/race.typ': remoteText('#let x = 1 // old\n'),
    };
    late HttpServer server;
    server = await webDavServer(
      remote,
      onBeforePut: (path) {
        if (path != 'notes/race.typ') return;
        // A peer lands the exact bytes we are about to send, under a new etag.
        remote[path] = RemoteFile(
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
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    expect(await loadSyncConflicts(vault), isEmpty);

    await vault.storage.writeText('notes/race.typ', settled);
    final result = await NextcloudSync(
      nextcloudConfig(server),
    ).sync(vault, trigger: 'poll');

    expect(
      result.conflicts,
      0,
      reason: 'both sides hold the same bytes; there is nothing to arbitrate',
    );
    expect(await loadSyncConflicts(vault), isEmpty);
  });

  test('a same-size edit in the same second still reaches the server', () async {
    // The shortcut's local check is mtime+size, and SAF reports mtime at second
    // granularity, so a same-size edit landing in the same second as the
    // cursor's recorded mtime looks identical to it. The failure is permanent
    // rather than transient: the shortcut writes nothing, so the cursor is
    // never updated and every later pass repeats the mistake. The scanner has
    // carried a set for exactly this hazard from the start; sync had none.
    final remote = <String, RemoteFile>{
      'notes/a.typ': remoteText('#let x = 1 // aaaa\n'),
    };
    final server = await webDavServer(remote);
    final dir = await Directory.systemTemp.createTemp('anthorum_same_second_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault.withStorage(_SecondGranularityStorage(dir));
    await vault.ensureCreated();
    // Bootstrap adopts verified folder etags, so the first idle poll is cheap.
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    await NextcloudSync(nextcloudConfig(server)).sync(vault, trigger: 'poll');
    expect(
      (await traceEvents(vault)).map((event) => event['event']),
      contains('no-change-shortcut'),
    );

    // Same length, different content, forced back to the mtime the cursor
    // recorded — which is what second granularity does for free on a device.
    final file = File('${dir.path}/notes/a.typ');
    final stamped = await file.lastModified();
    await vault.saveNote('notes/a.typ', '#let x = 1 // bbbb\n');
    await file.setLastModified(stamped);

    await NextcloudSync(nextcloudConfig(server)).sync(vault, trigger: 'poll');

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
      final remote = <String, RemoteFile>{
        'notes/stuck.typ': remoteText('remote stuck'),
        'notes/fine.typ': remoteText('remote fine'),
      };
      final server = await webDavServer(remote);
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
        nextcloudConfig(server),
      ).sync(vault, trigger: 'background');

      // The unrelated file arrived...
      expect(await vault.storage.readText('notes/fine.typ'), 'remote fine');
      // ...and the conflicted path was left exactly as it was, for review.
      expect(await vault.storage.readText('notes/stuck.typ'), 'local stuck');
      expect(await loadSyncConflicts(vault), hasLength(1));
      expect(result.skipped, greaterThan(0));
    },
  );

  test('a waiting conflict is not downloaded again at every sync', () async {
    final remote = {'notes/a.typ': remoteText('remote text')};
    final gets = <String, int>{};
    final server = await webDavServer(remote, getCounts: gets);
    final dir = await Directory.systemTemp.createTemp('anthorum_waiting_');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('notes/a.typ', 'local text');
    Future<void> sync() =>
        NextcloudSync(nextcloudConfig(server)).sync(vault, trigger: 'poll');
    await sync();
    expect(await loadSyncConflicts(vault), hasLength(1));
    final before = gets['notes/a.typ'];
    await vault.storage.writeText('notes/b.typ', 'something to sync');
    await sync();
    await sync();
    expect(gets['notes/a.typ'], before);

    // A new text on the server is fetched and shown.
    remote['notes/a.typ'] = RemoteFile(
      bytes: utf8.encode('remote text, more'),
      etag: '"newer"',
      modified: DateTime.now().toUtc(),
    );
    await sync();
    final shown = (await loadSyncConflicts(vault)).single;
    expect(
      await vault.storage.readText(shown.remoteSnapshot!),
      'remote text, more',
    );
  });

  group('a moved remote is re-decided, not refused', () {
    // The record's etag is frozen at write time, so on a vault with a live
    // producer it goes stale constantly. Throwing on every mismatch made the
    // common case an error the user could do nothing about.
    Future<
      ({
        Vault vault,
        HttpServer server,
        Map<String, RemoteFile> remote,
        SyncConflict conflict,
      })
    >
    setup({required String remoteAfter}) async {
      final remote = <String, RemoteFile>{
        'notes/live.typ': remoteText('remote note'),
      };
      final server = await webDavServer(remote);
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
      await NextcloudSync(nextcloudConfig(server)).sync(vault, trigger: 'poll');
      // The producer rewrites the file after the record was written, moving
      // its etag.
      remote['notes/live.typ'] = RemoteFile(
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
        nextcloudConfig(s.server),
      ).resolveConflict(s.vault, s.conflict, SyncConflictResolution.keepLocal);

      expect(await loadSyncConflicts(s.vault), isEmpty);
      expect(utf8.decode(s.remote['notes/live.typ']!.bytes), 'local note');
    });

    test('a sync while the person decides does not slip new text past '
        'them', () async {
      final s = await setup(remoteAfter: 'remote note, rewritten');
      // The dialog is open with the old text; a sync brings the new one.
      await NextcloudSync(
        nextcloudConfig(s.server),
      ).sync(s.vault, trigger: 'poll');

      await expectLater(
        () => NextcloudSync(nextcloudConfig(s.server)).resolveConflict(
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
      await NextcloudSync(nextcloudConfig(s.server)).resolveConflict(
        s.vault,
        (await loadSyncConflicts(s.vault)).single,
        SyncConflictResolution.merge,
        mergedText: 'both',
        shown: utf8.encode('remote note, rewritten'),
      );
      expect(utf8.decode(s.remote['notes/live.typ']!.bytes), 'both');
    });

    for (final resolution in SyncConflictResolution.values) {
      if (resolution == SyncConflictResolution.keepLocal) continue;
      test(
        'an edit here while the person decides stops ${resolution.name}',
        () async {
          final s = await setup(remoteAfter: 'remote note');
          await s.vault.storage.writeText('notes/live.typ', 'local, more');
          await expectLater(
            NextcloudSync(nextcloudConfig(s.server)).resolveConflict(
              s.vault,
              s.conflict,
              resolution,
              mergedText: resolution == SyncConflictResolution.merge
                  ? 'both'
                  : null,
              here: (bytes: utf8.encode('local note')),
            ),
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'message',
                NextcloudSync.localMovedDuringResolve,
              ),
            ),
          );
          expect(
            await s.vault.storage.readText('notes/live.typ'),
            'local, more',
          );
          expect(await loadSyncConflicts(s.vault), hasLength(1));
        },
      );
    }

    test(
      'genuinely different bytes say so instead of failing vaguely',
      () async {
        final s = await setup(remoteAfter: 'remote note, rewritten');

        await expectLater(
          () => NextcloudSync(nextcloudConfig(s.server)).resolveConflict(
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
    'resolveConflict prunes an orphaned record instead of throwing',
    () async {
      final remote = <String, RemoteFile>{
        'notes/live.typ': RemoteFile(
          bytes: utf8.encode('remote note'),
          etag: '"remote"',
          modified: DateTime.now().toUtc(),
        ),
      };
      final server = await webDavServer(remote);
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
          nextcloudConfig(server),
        ).resolveConflict(vault, conflict, SyncConflictResolution.keepRemote),
        completes,
      );

      expect(await loadSyncConflicts(vault), isEmpty);
    },
  );

  test('resolveConflict probes one file instead of listing the tree', () async {
    final remote = <String, RemoteFile>{
      'notes/live.typ': RemoteFile(
        bytes: utf8.encode('remote note'),
        etag: '"remote"',
        modified: DateTime.now().toUtc(),
      ),
      for (var index = 0; index < 20; index++)
        'notes/other$index.typ': remoteText('other $index'),
    };
    final metrics = WebDavMetrics();
    final server = await webDavServer(remote, metrics: metrics);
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
      nextcloudConfig(server),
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
    final remote = <String, RemoteFile>{
      'notes/deadlock.typ': RemoteFile(
        bytes: utf8.encode('remote v1'),
        etag: '"remote-1"',
        modified: DateTime.now().toUtc(),
      ),
    };
    final server = await webDavServer(remote);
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
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    var conflict = (await loadSyncConflicts(
      vault,
    )).singleWhere((item) => item.path == 'notes/deadlock.typ');
    expect(conflict.remoteEtag, 'remote-1');

    // Another device edits the remote file again while the conflict sits
    // unresolved; without a refresh, resolveConflict's guard would throw
    // forever since the stored etag can never match again.
    remote['notes/deadlock.typ'] = RemoteFile(
      bytes: utf8.encode('remote v2'),
      etag: '"remote-2"',
      modified: DateTime.now().toUtc().add(const Duration(minutes: 1)),
    );

    // Without an intervening sync, the guard still throws (unchanged).
    await expectLater(
      NextcloudSync(
        nextcloudConfig(server),
      ).resolveConflict(vault, conflict, SyncConflictResolution.keepLocal),
      throwsA(isA<StateError>()),
    );

    // Running sync again must refresh the record in place (same path
    // skipped as unresolved, but its etag/snapshot catch up).
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    conflict = (await loadSyncConflicts(
      vault,
    )).singleWhere((item) => item.path == 'notes/deadlock.typ');
    expect(conflict.remoteEtag, 'remote-2');
    expect(await vault.storage.readText(conflict.remoteSnapshot!), 'remote v2');

    await NextcloudSync(
      nextcloudConfig(server),
    ).resolveConflict(vault, conflict, SyncConflictResolution.keepLocal);

    expect(await vault.storage.readText('notes/deadlock.typ'), 'local v1');
    expect(utf8.decode(remote['notes/deadlock.typ']!.bytes), 'local v1');
    expect(await loadSyncConflicts(vault), isEmpty);
  });

  test('a genuinely changed file with a lowercase server checksum still '
      'conflicts normally', () async {
    final remote = <String, RemoteFile>{
      'daily/2026/07/note.typ': RemoteFile(
        bytes: utf8.encode('remote version'),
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
      'anthorum_checksum_guard_',
    );
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    final vault = Vault(dir);
    await vault.ensureCreated();
    await vault.storage.writeText('daily/2026/07/note.typ', 'local version');

    final result = await NextcloudSync(nextcloudConfig(server)).sync(vault);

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
