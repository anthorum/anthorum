// A big sync stops before it moves a file (DD.17), and goes on as answered.

import 'dart:convert';
import 'dart:io';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/sync_review.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/removed_by_hand.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';
import 'support/webdav_server.dart';

String _name(int i) => 'notes/note${'$i'.padLeft(3, '0')}.typ';

String _text(int i) => '= Made-up note $i\n\nOnly in test $i.\n';

Map<String, String> _notes(int count, {int from = 0}) => {
  for (var i = from; i < from + count; i++) _name(i): _text(i),
};

/// The person answers while a sync looks at the files.
class _AnsweringStorage extends LocalVaultStorage {
  _AnsweringStorage(super.root);

  Future<void> Function()? onLook;

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final look = onLook;
    if (look != null && path == _name(0)) {
      onLook = null;
      await look();
    }
    return super.stat(path);
  }
}

/// A vault and a server that agree on [count] made-up notes.
class _Pair {
  _Pair(this.root, this.vault, this.server, this.remote, this.metrics);

  final Directory root;
  final Vault vault;
  final HttpServer server;
  final Map<String, RemoteFile> remote;
  final WebDavMetrics metrics;

  /// Paths whose DELETE the server answers with an error.
  final broken = <String>{};

  static Future<_Pair> create(int count) async {
    final remote = <String, RemoteFile>{};
    final metrics = WebDavMetrics();
    late final _Pair pair;
    final server = await webDavServer(
      remote,
      metrics: metrics,
      intercept: (request, path) async {
        if (request.method != 'DELETE' || !pair.broken.contains(path)) {
          return false;
        }
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
        return true;
      },
    );
    final root = await Directory.systemTemp.createTemp('big-sync-');
    addTearDown(() => server.close(force: true));
    addTearDown(() => deleteTempDir(root));
    final vault = Vault.withStorage(_AnsweringStorage(root));
    await vault.ensureCreated();
    pair = _Pair(root, vault, server, remote, metrics);
    for (final MapEntry(:key, :value) in _notes(count).entries) {
      await vault.storage.writeText(key, value);
    }
    await pair.sync();
    // Settling run: confirms the uploads and saves the folder's new etag.
    await pair.sync();
    await pair.expectBoth(_notes(count));
    return pair;
  }

  Future<SyncResult> sync({String trigger = 'manual'}) =>
      NextcloudSync(nextcloudConfig(server)).sync(vault, trigger: trigger);

  /// Runs a sync that has to stop, and returns its list.
  Future<SyncReview> stops({String trigger = 'manual'}) async {
    try {
      await sync(trigger: trigger);
    } on SyncNeedsReview catch (stopped) {
      return stopped.review;
    }
    fail('the sync did not stop');
  }

  Future<SyncReview?> list() => readSyncReview(vault.storage, null);

  Future<void> answer(SyncReviewAnswer answer) async => expect(
    await answerSyncReview(vault.storage, (await list())!, answer),
    isTrue,
  );

  Future<Map<String, String>> here() async => {
    if (Directory('${root.path}/notes').existsSync())
      for (final file in Directory(
        '${root.path}/notes',
      ).listSync(recursive: true).whereType<File>())
        file.path.substring(root.path.length + 1): await file.readAsString(),
  };

  Map<String, String> there() => {
    for (final MapEntry(:key, :value) in remote.entries)
      if (key.startsWith('notes/')) key: utf8.decode(value.bytes),
  };

  Future<void> expectSides({
    required Map<String, String> local,
    required Map<String, String> server,
  }) async {
    expect(await here(), local, reason: 'this device');
    expect(there(), server, reason: 'the server');
  }

  Future<void> expectBoth(Map<String, String> notes) =>
      expectSides(local: notes, server: notes);

  /// Deletes past the app, as a file manager does.
  Future<void> deleteHere(int count, {int from = 0}) async {
    for (var i = from; i < from + count; i++) {
      await File('${root.path}/${_name(i)}').delete();
    }
  }

  void deleteThere(int count, {int from = 0}) {
    for (var i = from; i < from + count; i++) {
      expect(remote.remove(_name(i)), isNotNull);
    }
  }
}

void main() {
  final connectionDelays = NextcloudSync.connectionRetryDelays;
  final busyDelays = NextcloudSync.busyRetryDelays;
  setUp(() {
    NextcloudSync.connectionRetryDelays = const [Duration.zero];
    NextcloudSync.busyRetryDelays = const [Duration.zero];
  });
  tearDown(() {
    NextcloudSync.connectionRetryDelays = connectionDelays;
    NextcloudSync.busyRetryDelays = busyDelays;
  });

  final rest = _notes(19, from: 11);

  test('an answer given while a sync looks at the files is done', () async {
    for (final answer in SyncReviewAnswer.values) {
      final pair = await _Pair.create(30);
      await pair.deleteHere(11);
      await pair.stops();
      (pair.vault.storage as _AnsweringStorage).onLook = () =>
          pair.answer(answer);

      await pair.sync();

      await pair.expectBoth(
        answer == SyncReviewAnswer.sync ? rest : _notes(30),
      );
      expect(await pair.list(), isNull);
    }
  });

  test('a list from before the files have a common record is void', () async {
    final pair = await _Pair.create(30);
    await pair.deleteHere(11);
    await pair.stops();
    // As after another server was set.
    await pair.vault.storage.delete('.anthorum/sync_state.json');

    await pair.sync();

    expect(await waitingSyncReviews(pair.vault.storage), isEmpty);
    await pair.expectBoth(_notes(30));
  });

  test(
    'a file that is back on both sides is no longer to be put back',
    () async {
      final pair = await _Pair.create(3);
      await savePutBack(pair.vault.storage, null, {_name(0)});
      pair.remote[_name(1)] = remoteText('Changed there');
      await pair.sync();
      expect(await readPutBack(pair.vault.storage, null), isEmpty);
    },
  );

  test('11 notes deleted here stop the sync, the server keeps all', () async {
    final pair = await _Pair.create(30);
    await pair.deleteHere(11);

    final review = await pair.stops();

    expect(review.count(SyncReviewAction.delete), 11);
    expect(review.items.every((item) => !item.here), isTrue);
    expect((await pair.list())!.answer, isNull);
    await pair.expectSides(local: rest, server: _notes(30));
  });

  test('10 notes deleted here do not stop the sync', () async {
    final pair = await _Pair.create(30);
    await pair.deleteHere(10);

    final result = await pair.sync();

    expect(result.deletedRemote, 10);
    expect(await pair.list(), isNull);
    await pair.expectBoth(_notes(20, from: 10));
  });

  test('11 notes deleted on the server stop, this device keeps all', () async {
    final pair = await _Pair.create(30);
    pair.deleteThere(11);

    final review = await pair.stops();

    expect(review.count(SyncReviewAction.delete), 11);
    expect(review.items.every((item) => item.here), isTrue);
    await pair.expectSides(local: _notes(30), server: rest);
  });

  for (final onServer in [false, true]) {
    final where = onServer ? 'on the server' : 'here';

    Future<_Pair> stopped() async {
      final pair = await _Pair.create(30);
      onServer ? pair.deleteThere(11) : await pair.deleteHere(11);
      await pair.stops();
      return pair;
    }

    test('answer sync deletes the notes deleted $where', () async {
      final pair = await stopped();
      await pair.answer(SyncReviewAnswer.sync);

      final result = await pair.sync();

      expect(onServer ? result.deletedLocal : result.deletedRemote, 11);
      expect(await pair.list(), isNull);
      await pair.expectBoth(rest);
    });

    test('answer keepDeleted brings back the notes deleted $where', () async {
      final pair = await stopped();
      await pair.answer(SyncReviewAnswer.keepDeleted);

      final result = await pair.sync();

      expect(result.deletedLocal, 0);
      expect(result.deletedRemote, 0);
      expect(result.conflicts, 0);
      expect(await pair.list(), isNull);
      await pair.expectBoth(_notes(30));
    });

    test('deletions the app recorded $where never ask', () async {
      final pair = await _Pair.create(30);
      final files = {
        for (var i = 0; i < 11; i++)
          _name(i): sha256.convert(utf8.encode(_text(i))).toString(),
      };
      if (onServer) {
        // The other device writes its list and deletes; both reach the server.
        final other = await Directory.systemTemp.createTemp('big-sync-other-');
        addTearDown(() => deleteTempDir(other));
        final vault = Vault(other);
        await vault.ensureCreated();
        await recordRemoved(vault.storage, 'other', files);
        const list = '_system/removed/other.jsonl';
        pair.remote[list] = remoteText(await vault.storage.readText(list));
        pair.deleteThere(11);
      } else {
        await recordRemoved(pair.vault.storage, 'this', files);
        await pair.deleteHere(11);
      }

      await pair.sync();

      expect(await pair.list(), isNull);
      await pair.expectBoth(rest);
    });

    test('a folder of 20 notes moved $where does not ask', () async {
      final pair = await _Pair.create(0);
      final before = {
        for (var i = 0; i < 20; i++)
          'notes/old/note$i.typ': '= Moved note $i\n\n${'x' * i}\n',
      };
      final after = {
        for (final MapEntry(:key, :value) in before.entries)
          key.replaceFirst('/old/', '/new/'): value,
      };
      for (final MapEntry(:key, :value) in before.entries) {
        await pair.vault.storage.writeText(key, value);
      }
      await pair.sync();
      await pair.sync();
      await pair.expectBoth(before);
      if (onServer) {
        for (final path in before.keys) {
          pair.remote[path.replaceFirst('/old/', '/new/')] = pair.remote.remove(
            path,
          )!;
        }
      } else {
        await Directory(
          '${pair.root.path}/notes/old',
        ).rename('${pair.root.path}/notes/new');
      }

      await pair.sync();

      expect(await pair.list(), isNull);
      await pair.expectBoth(after);
    });
  }

  for (final (count, asks) in [(60, true), (40, false)]) {
    final does = asks ? 'ask' : 'do not ask';
    test('$count of 100 notes rewritten on the server $does', () async {
      final pair = await _Pair.create(100);
      final after = {
        ..._notes(100),
        for (var i = 0; i < count; i++) _name(i): 'Rewritten $i\n',
      };
      for (var i = 0; i < count; i++) {
        pair.remote[_name(i)] = remoteText('Rewritten $i\n');
      }

      if (asks) {
        final review = await pair.stops();
        expect(review.count(SyncReviewAction.change), count);
        await pair.expectSides(local: _notes(100), server: after);
      } else {
        await pair.sync();
        expect(await pair.list(), isNull);
        await pair.expectBoth(after);
      }
    });
  }

  test('60 notes with only a new file date do not ask', () async {
    final pair = await _Pair.create(60);
    final date = DateTime.now().subtract(const Duration(days: 3));
    for (var i = 0; i < 60; i++) {
      await File('${pair.root.path}/${_name(i)}').setLastModified(date);
    }

    final result = await pair.sync();

    expect(result.uploaded, 0);
    expect(result.downloaded, 0);
    expect(await pair.list(), isNull);
    await pair.expectBoth(_notes(60));
  });

  test('200 new notes on each side do not ask', () async {
    final pair = await _Pair.create(5);
    for (final MapEntry(:key, :value) in _notes(200, from: 100).entries) {
      await pair.vault.storage.writeText(key, value);
    }
    for (final MapEntry(:key, :value) in _notes(200, from: 500).entries) {
      pair.remote[key] = remoteText(value);
    }

    await pair.sync();

    expect(await pair.list(), isNull);
    await pair.expectBoth({
      ..._notes(5),
      ..._notes(200, from: 100),
      ..._notes(200, from: 500),
    });
  });

  test('while a list waits a saved note is sent, a poll stops', () async {
    final pair = await _Pair.create(30);
    await pair.deleteHere(11);
    await pair.stops();
    const saved = '= Saved while the list waits\n';
    await pair.vault.saveNote(_name(20), saved);
    final listings = pair.metrics.propfinds;

    final review = await pair.stops(trigger: 'poll');

    expect(review.count(SyncReviewAction.delete), 11);
    expect(pair.metrics.propfinds, listings, reason: 'nothing was listed');
    await pair.expectSides(
      local: {...rest, _name(20): saved},
      server: {..._notes(30), _name(20): saved},
    );
  });

  test('an answer does not cover 11 notes deleted after it', () async {
    final pair = await _Pair.create(50);
    await pair.deleteHere(11);
    await pair.stops();
    await pair.answer(SyncReviewAnswer.sync);
    await pair.deleteHere(11, from: 11);

    final review = await pair.stops();

    expect(review.count(SyncReviewAction.delete), 22);
    expect(review.answer, isNull);
    expect((await pair.list())!.answer, isNull);
    await pair.expectSides(local: _notes(28, from: 22), server: _notes(50));
  });

  test('an answer to a list that has changed is refused', () async {
    final pair = await _Pair.create(30);
    await pair.deleteHere(11);
    final seen = await pair.stops();
    await pair.deleteHere(1, from: 11);
    await pair.stops();

    expect(
      await answerSyncReview(pair.vault.storage, seen, SyncReviewAnswer.sync),
      isFalse,
    );

    expect((await pair.list())!.answer, isNull);
    expect((await pair.list())!.count(SyncReviewAction.delete), 12);
    await pair.stops();
    await pair.expectSides(local: _notes(18, from: 12), server: _notes(30));
  });

  test('a failed run after the answer goes on without asking', () async {
    // 24 of 80 are more than a run deletes without the answer, and enough of
    // them fail that the next run has more than 10 left to do.
    final pair = await _Pair.create(80);
    await pair.deleteHere(24);
    await pair.stops();
    await pair.answer(SyncReviewAnswer.sync);
    pair.broken.addAll([for (var i = 0; i < 12; i++) _name(i)]);

    await expectLater(pair.sync(), throwsA(isA<HttpException>()));

    expect((await pair.list())!.answer, SyncReviewAnswer.sync);
    await pair.expectSides(
      local: _notes(56, from: 24),
      server: {..._notes(12), ..._notes(56, from: 24)},
    );

    pair.broken.clear();
    final result = await pair.sync();

    expect(result.deletedRemote, 12);
    expect(await pair.list(), isNull);
    await pair.expectBoth(_notes(56, from: 24));
  });

  test('one server error after the answer does not ask again', () async {
    final pair = await _Pair.create(30);
    await pair.deleteHere(11);
    await pair.stops();
    await pair.answer(SyncReviewAnswer.sync);
    pair.broken.add(_name(0));

    await expectLater(pair.sync(), throwsA(isA<HttpException>()));
    await pair.expectSides(local: rest, server: {..._notes(1), ...rest});

    pair.broken.clear();
    await pair.sync();

    expect(await pair.list(), isNull);
    await pair.expectBoth(rest);
  });

  test('60 of 200 rewritten notes are less than half and do not ask', () async {
    final pair = await _Pair.create(200);
    for (var i = 0; i < 60; i++) {
      pair.remote[_name(i)] = remoteText('Rewritten $i\n');
    }
    await pair.sync();
    expect(await pair.list(), isNull);
  });

  for (final here in [true, false]) {
    test('a paired device: 12 notes deleted ${here ? 'here' : 'there'} wait, '
        'and come back when kept', () async {
      final root = await Directory.systemTemp.createTemp('big-peer-');
      addTearDown(() => deleteTempDir(root));
      final there = Vault(await Directory('${root.path}/there').create());
      final mine = Vault(await Directory('${root.path}/mine').create());
      await there.ensureCreated();
      await mine.ensureCreated();
      final server = VaultDavServer(
        storage: there.storage,
        password: 'secret',
        generation: there.writeGeneration,
      );
      final port = await server.start();
      addTearDown(server.close);
      const peer = 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6';
      Future<SyncResult> sync() => NextcloudSync(
        NextcloudConfig(
          serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
          username: 'peer',
          password: 'secret',
          kind: 'peer',
          peerId: peer,
        ),
      ).sync(mine, trigger: 'peer');
      for (final MapEntry(:key, :value) in _notes(30).entries) {
        await there.saveNote(key, value);
      }
      await sync();
      await sync();

      final from = here ? mine : there;
      for (var i = 0; i < 12; i++) {
        await from.storage.delete(_name(i));
      }
      await expectLater(sync(), throwsA(isA<SyncNeedsReview>()));
      final list = (await waitingSyncReviews(mine.storage)).single;
      expect(list.remote, peer);
      expect(list.count(SyncReviewAction.delete), 12);
      expect(list.items.every((item) => item.here != here), isTrue);
      await answerSyncReview(mine.storage, list, SyncReviewAnswer.keepDeleted);
      await sync();
      await sync();
      for (final MapEntry(:key, :value) in _notes(30).entries) {
        expect(await mine.storage.readText(key), value);
        expect(await there.storage.readText(key), value);
      }
      expect(await waitingSyncReviews(mine.storage), isEmpty);
    });
  }

  test('a paired device that restarted does not ask about files that are the '
      'same, and does about changed ones', () async {
    final root = await Directory.systemTemp.createTemp('big-restart-');
    addTearDown(() => deleteTempDir(root));
    final there = Vault(await Directory('${root.path}/there').create());
    final mine = Vault(await Directory('${root.path}/mine').create());
    await there.ensureCreated();
    await mine.ensureCreated();
    // Counted in memory, so it begins again with the app.
    var generation = there.writeGeneration;
    final server = VaultDavServer(
      storage: there.storage,
      password: 'secret',
      generation: (path) => generation(path),
    );
    final port = await server.start();
    addTearDown(server.close);
    Future<SyncResult> sync() => NextcloudSync(
      NextcloudConfig(
        serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
        username: 'peer',
        password: 'secret',
        kind: 'peer',
        peerId: 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6',
      ),
    ).sync(mine, trigger: 'peer');
    for (final MapEntry(:key, :value) in _notes(60).entries) {
      await there.saveNote(key, value);
    }
    await sync();
    await sync();

    generation = (_) => 0;
    await sync();
    expect(await waitingSyncReviews(mine.storage), isEmpty);

    for (final MapEntry(:key, :value) in _notes(60).entries) {
      // Of the same size.
      await there.storage.writeText(key, value.replaceFirst('Only', 'Also'));
    }
    generation = (_) => 1;
    await expectLater(sync(), throwsA(isA<SyncNeedsReview>()));
    final list = (await waitingSyncReviews(mine.storage)).single;
    expect(list.count(SyncReviewAction.change), 60);
  });
}
