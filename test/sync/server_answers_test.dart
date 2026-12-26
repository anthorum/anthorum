import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_ui/http_limits.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/nextcloud_sync/login_flow.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart'
    show syncStageWaitsForServer;
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';
import '../support/dav.dart';

/// What the sync makes of answers that are neither a clear yes nor a clear no.
void main() {
  late Dav server;
  late Directory dir;
  late Vault vault;

  setUp(() async {
    server = Dav();
    await server.start();
    dir = await Directory.systemTemp.createTemp('answers-');
    addTearDown(() async {
      await server.server.close(force: true);
      await deleteTempDir(dir);
    });
    vault = Vault(dir);
    await vault.ensureCreated();
  });

  NextcloudConfig config([String folder = 'TyLogVault']) => NextcloudConfig(
    serverUrl: 'http://127.0.0.1:${server.port}',
    username: 'alice',
    password: 'secret',
    remoteFolder: folder,
  );

  test('a login page in front of the server is no upload', () async {
    await vault.saveNote('notes/a.typ', '= A\n');
    server.fault = (request, path) =>
        request.method == 'PUT' && path == 'notes/a.typ' ? '302' : null;
    await expectLater(
      NextcloudSync(config()).sync(vault, trigger: 'manual'),
      throwsA(isA<WebDavStatusException>()),
    );
    server.fault = null;
    await NextcloudSync(config()).sync(vault, trigger: 'manual');
    expect(utf8.decode(server.files['notes/a.typ']!.bytes), contains('= A'));
  });

  test('a big upload ends without reading every file back', () async {
    const files = 60;
    server
      ..checksums = false
      ..moveAfterPut = true;
    for (var i = 0; i < files; i++) {
      await vault.saveNote('notes/f${i ~/ 20}/n$i.typ', '= Note $i\n');
    }
    final stages = <String>[];
    Future<int> readBack() async {
      server.log.clear();
      await NextcloudSync(
        config(),
        onProgress: (stage, _) => stages.add(stage),
      ).sync(vault, trigger: 'manual');
      return server.log.where((line) => line.startsWith('GET ')).length;
    }

    expect(await readBack(), NextcloudSync.readBackLimit);
    expect(stages, contains(matches(r'^verify-remote-writes 0/\d+$')));
    final events = await VaultTraceReader().newestFirst(vault);
    expect(events.map((e) => e['event']), contains('uploads-left-to-confirm'));

    // The next run looks at the rest and asks nothing; then all is known.
    expect(await readBack(), greaterThan(files - NextcloudSync.readBackLimit));
    expect(await loadSyncConflicts(vault), isEmpty);
    expect(await readBack(), 0);
  });

  test('a quit during the check after a big upload loses no cursor', () async {
    for (var i = 0; i < 30; i++) {
      await vault.saveNote('notes/n$i.typ', '= Note $i\n');
    }
    var saved = '';
    await NextcloudSync(
      config(),
      onProgress: (stage, _) {
        if (saved.isEmpty && stage.startsWith('verify-remote-writes')) {
          saved = [
            for (final file in Directory(
              '${dir.path}/.anthorum',
            ).listSync().whereType<File>())
              if (file.path.contains('sync_state')) file.readAsStringSync(),
          ].join();
        }
      },
    ).sync(vault, trigger: 'manual');
    for (var i = 0; i < 30; i++) {
      expect(saved, contains('notes/n$i.typ'));
    }
  });

  test('saved notes that wait for a silent server count as waiting', () async {
    await vault.saveNote('notes/a.typ', '= A\n');
    await NextcloudSync(config()).sync(vault, trigger: 'manual');
    await vault.saveNote('notes/a.typ', '= A, changed\n');
    var stage = '';
    var waited = false;
    server.before = (method, _) {
      if (method == 'PUT') waited = syncStageWaitsForServer(stage);
    };
    final stages = <String>[];
    await NextcloudSync(
      config(),
      onProgress: (next, _) => stages.add(stage = next),
    ).sync(vault, trigger: 'autosave', pushOnly: true);
    expect(waited, isTrue);
    expect(stages.skipWhile((s) => s != 'push-first'), contains('push-local'));
  });

  test(
    'a big first file asks the server first, so a silent one is known',
    () async {
      await vault.saveNote('notes/a.typ', '= A\n');
      await NextcloudSync(config()).sync(vault, trigger: 'manual');
      await vault.saveNote('notes/big.typ', '= Big\n${'word ' * 60000}');
      var stage = '';
      final asked = <(String, bool)>[];
      server.before = (method, _) {
        if (method == 'PROPFIND' || method == 'PUT') {
          asked.add((method, syncStageWaitsForServer(stage)));
        }
      };
      await NextcloudSync(
        config(),
        onProgress: (next, _) => stage = next,
      ).sync(vault, trigger: 'autosave', pushOnly: true);
      expect(asked.take(2), [('PROPFIND', true), ('PUT', false)]);
    },
  );

  test('the copies a sync makes on the way are gone after it', () async {
    server.put('notes/b.typ', utf8.encode('= B\n'));
    server.folders.putIfAbsent('notes', server.tag);
    // A folder of its own: other test files sync in the shared one meanwhile.
    final temp = Directory.systemTemp.createTempSync('sync-copies-');
    addTearDown(() => temp.deleteSync(recursive: true));
    Set<String> copies() => {
      for (final entry in temp.listSync())
        if (entry.path.contains('anthorum-sync-')) entry.path,
    };
    var during = <String>{};
    server.before = (method, path) {
      if (method == 'GET') during = copies();
    };
    await IOOverrides.runZoned(
      () => NextcloudSync(config()).sync(vault, trigger: 'manual'),
      getSystemTempDirectory: () => temp,
    );
    expect(during, hasLength(1));
    if (!Platform.isWindows) {
      expect(await vault.storage.readText('notes/b.typ'), '= B\n');
    }
    expect(copies(), isEmpty);
  });

  test('a new setup finds the vault under its old folder name', () async {
    server.put('_system/tylog.typ', utf8.encode('x'));
    server.folders.putIfAbsent('_system', server.tag);
    final found = await withEarlierVault(config('Anthorum'));
    expect(found.remoteFolder, 'TyLogVault');
    expect(found.password, 'secret');
    // A folder the person named is theirs.
    expect((await withEarlierVault(config('Mine'))).remoteFolder, 'Mine');
    server.remove('_system');
    final fresh = await withEarlierVault(config('Anthorum'));
    expect(fresh.remoteFolder, 'Anthorum');
  });

  test('the sign-in survives a change of network', () async {
    var polls = 0;
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    http.listen((request) async {
      await request.drain<void>();
      if (++polls == 1) {
        (await request.response.detachSocket(writeHeaders: false)).destroy();
        return;
      }
      request.response.write(
        jsonEncode({
          'server': 'https://cloud.example.org',
          'loginName': 'alice',
          'appPassword': 'app',
        }),
      );
      await request.response.close();
    });
    final result = await pollLoginFlow(
      LoginFlowStart(
        Uri.parse('https://cloud.example.org/login'),
        Uri.parse('http://127.0.0.1:${http.port}/poll'),
        'token',
      ),
      interval: const Duration(milliseconds: 10),
      timeout: const Duration(seconds: 10),
    );
    expect(result.loginName, 'alice');
    expect(polls, 2);
  });

  test('sending stops when the server takes nothing any more', () async {
    final idle = HttpLimits.idle;
    HttpLimits.idle = const Duration(milliseconds: 200);
    addTearDown(() => HttpLimits.idle = idle);
    final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(silent.close);
    // Accepts the connection and never reads from it.
    final open = <StreamSubscription<List<int>>>[];
    silent.listen((socket) => open.add(socket.listen((_) {})..pause()));
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final request = await client.putUrl(
      Uri.parse('http://127.0.0.1:${silent.port}/big'),
    );
    request.contentLength = 64 * 1024 * 1024;
    unawaited(request.done.then<void>((_) {}, onError: (Object _) {}));
    await expectLater(
      sendBody(request, Stream.value(List.filled(64 * 1024 * 1024, 1))),
      throwsA(isA<HttpException>()),
    );
  });

  test('a conflict that cannot be written leaves the one before', () async {
    await createSyncConflict(
      vault,
      'notes/c.typ',
      localBytes: utf8.encode('mine'),
      remoteBytes: utf8.encode('theirs'),
    );
    final broken = Vault.withStorage(_FullDisk(dir));
    await expectLater(
      createSyncConflict(
        broken,
        'notes/c.typ',
        localBytes: utf8.encode('mine 2'),
        remoteBytes: utf8.encode('theirs 2'),
      ),
      throwsA(isA<FileSystemException>()),
    );
    final kept = (await loadSyncConflicts(vault)).single;
    expect(await vault.storage.readText(kept.remoteSnapshot!), 'theirs');

    await createSyncConflict(
      vault,
      'notes/c.typ',
      localBytes: utf8.encode('mine 3'),
      remoteBytes: utf8.encode('theirs 3'),
    );
    final newest = (await loadSyncConflicts(vault)).single;
    expect(await vault.storage.readText(newest.remoteSnapshot!), 'theirs 3');
  });

  test('two writers of the sync log keep each other\'s lines', () async {
    await Future.wait([
      for (var i = 0; i < 8; i++)
        appendVaultTrace(vault, [
          {'event': 'e$i'},
        ]),
    ]);
    final reader = VaultTraceReader();
    final events = await reader.newestFirst(vault);
    expect({
      for (final event in events) event['event'],
    }, containsAll([for (var i = 0; i < 8; i++) 'e$i']));
    expect(await reader.newestFirst(vault), same(events));
    await appendVaultTrace(vault, [
      {'event': 'last'},
    ]);
    expect((await reader.newestFirst(vault)).first['event'], 'last');
  });
}

/// The disk is full by the time a conflict's record is written.
class _FullDisk extends LocalVaultStorage {
  _FullDisk(super.root);

  @override
  Future<void> writeText(String path, String text) async {
    if (path.startsWith('.anthorum/conflicts/') && path.endsWith('.json')) {
      throw const FileSystemException('No space left', '', OSError('', 28));
    }
    await super.writeText(path, text);
  }
}
