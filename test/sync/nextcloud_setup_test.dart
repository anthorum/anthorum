import 'dart:convert';
import 'dart:io';
import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/anthorum_core.dart' show renameVaultHelper;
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

  test('a vault converted elsewhere: the format comes first, and nothing else '
      'is sent or written', () async {
    final remote = <String, RemoteFile>{};
    final uploads = <Map<String, Object?>>[];
    final server = await webDavServer(remote, uploads: uploads);
    addTearDown(() => server.close(force: true));
    final root = await Directory.systemTemp.createTemp('newer-format-');
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    await vault.ensureCreated();
    // Before the format in the alphabet, so order alone would write it.
    await vault.saveNote('daily/2026/01/2026-01-01.typ', 'mine');
    await NextcloudSync(nextcloudConfig(server)).sync(vault);
    // Written by another program, so only the listing finds it.
    File('${root.path}/daily/2026/01/2026-01-03.typ').writeAsStringSync('new');
    void put(String path, String text) => remote[path] = RemoteFile(
      bytes: utf8.encode(text),
      etag: '"new-$path"',
      modified: DateTime.utc(2027),
    );
    put('daily/2026/01/2026-01-02.typ', 'in the new format');
    put(vaultFormatPath, '{"format": ${vaultFormat + 1}}');
    uploads.clear();

    Future<void> refused() => expectLater(
      NextcloudSync(nextcloudConfig(server)).sync(vault),
      throwsA(isA<NewerVaultFormat>()),
    );
    await refused();
    await refused();
    expect(uploads, isEmpty);
    expect(await vault.storage.exists('daily/2026/01/2026-01-02.typ'), isFalse);
  });

  test('a converted vault reaches the other device, with its edits', () async {
    // RN.1: the Mac changes `tylog.` to `anthorum.` in every note while the
    // phone still has an edit of its own, made before or after that.
    String old(String id, String body) =>
        '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(id: "$id", title: "$id")\n'
        '- see #tylog.ref-note("n0")[n0]\n$body';
    addTearDown(() => helperName = oldHelperName);
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote);
    addTearDown(() => server.close(force: true));
    final mac = await Directory.systemTemp.createTemp('rename-mac-');
    final phone = await Directory.systemTemp.createTemp('rename-phone-');
    addTearDown(() => deleteTempDir(mac));
    addTearDown(() => deleteTempDir(phone));
    Future<SyncResult> sync(Directory root) =>
        NextcloudSync(nextcloudConfig(server)).sync(Vault(root));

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
    final remote = <String, RemoteFile>{};
    final server = await webDavServer(remote, root: '/dav/vault/');
    final sourceDir = await Directory.systemTemp.createTemp('webdav-source-');
    final peerDir = await Directory.systemTemp.createTemp('webdav-peer-');
    addTearDown(() => server.close(force: true));
    addTearDown(() => deleteTempDir(sourceDir));
    addTearDown(() => deleteTempDir(peerDir));
    final source = Vault(sourceDir);
    await source.ensureCreated();
    await source.saveNote('notes/plain.typ', 'plain WebDAV');

    await NextcloudSync(webdavConfig(server)).sync(source);
    final peer = Vault(peerDir);
    await peer.ensureCreated();
    await NextcloudSync(webdavConfig(server)).sync(peer);

    expect(await peer.storage.readText('notes/plain.typ'), 'plain WebDAV');
  });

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
      final emptyRemote = <String, RemoteFile>{};
      final emptyServer = await webDavServer(emptyRemote);
      final localOnly = await freshVault('anthorum_initial_upload_');
      await localOnly.vault.storage.writeText('notes/local.typ', 'local note');
      final uploadRemote = <String, RemoteFile>{
        '_system/tylog.typ': remoteBytes(
          await localOnly.vault.storage.readBytes('_system/tylog.typ'),
        ),
      };
      final uploadServer = await webDavServer(uploadRemote);
      final cloudOnly = await freshVault('anthorum_initial_download_');
      final helper = await cloudOnly.vault.storage.readBytes(
        '_system/tylog.typ',
      );
      final downloadRemote = <String, RemoteFile>{
        '_system/tylog.typ': remoteBytes(helper),
        'notes/cloud.typ': remoteText('cloud note'),
      };
      final downloadServer = await webDavServer(downloadRemote);
      final both = await freshVault('anthorum_initial_merge_');
      await both.vault.storage.writeText('notes/local.typ', 'local only');
      await both.vault.storage.writeText('notes/both.typ', 'local version');
      final mergeHelper = await both.vault.storage.readBytes(
        '_system/tylog.typ',
      );
      final mergeRemote = <String, RemoteFile>{
        '_system/tylog.typ': remoteBytes(mergeHelper),
        'notes/cloud.typ': remoteText('cloud only'),
        'notes/both.typ': remoteText('cloud version'),
      };
      final mergeServer = await webDavServer(mergeRemote);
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
        nextcloudConfig(emptyServer),
      ).sync(empty.vault, initialMode: InitialSyncMode.safeMerge);
      expect(created.deletedLocal + created.deletedRemote, 0);
      expect(emptyRemote, contains('_system/tylog.typ'));

      final uploaded = await NextcloudSync(
        nextcloudConfig(uploadServer),
      ).sync(localOnly.vault, initialMode: InitialSyncMode.uploadLocal);
      expect(uploaded.deletedLocal + uploaded.deletedRemote, 0);
      expect(utf8.decode(uploadRemote['notes/local.typ']!.bytes), 'local note');

      final downloaded = await NextcloudSync(
        nextcloudConfig(downloadServer),
      ).sync(cloudOnly.vault, initialMode: InitialSyncMode.downloadRemote);
      expect(downloaded.deletedRemote, 0);
      expect(
        await cloudOnly.vault.storage.readText('notes/cloud.typ'),
        'cloud note',
      );
      expect(await cloudOnly.vault.storage.exists(cloudOnly.starter), isFalse);

      final merged = await NextcloudSync(
        nextcloudConfig(mergeServer),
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

  test('a server address without a folder syncs, archive or not', () async {
    final remote = <String, RemoteFile>{
      '_system/tylog.typ': remoteText('helper'),
      for (var index = 0; index < 40; index++)
        'articles/$index.typ': remoteText('article $index'),
    };
    final metrics = WebDavMetrics();
    final server = await webDavServer(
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

    // Asked to make its own root, `rclone serve webdav` crashes at the listing.
    expect(metrics.mkcols.keys, isNot(contains('/')));
    expect(metrics.archiveGets, 1);
    expect(await vault.storage.readText('articles/39.typ'), 'article 39');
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
    final remote = <String, RemoteFile>{
      '_system/tylog.typ': remoteBytes(
        await vault.storage.readBytes('_system/tylog.typ'),
      ),
      for (var index = 0; index < 40; index++)
        'articles/$index.typ': remoteText('article $index\n' * 50),
    };
    final metrics = WebDavMetrics();
    final server = await webDavServer(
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
      nextcloudConfig(server),
    ).sync(vault, initialMode: InitialSyncMode.safeMerge);

    expect(result.conflicts, 0);
    expect(metrics.archiveGets, 0);
    expect(metrics.individualGets, 0);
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

  for (final (status, made) in [(207, 0), (404, 1), (401, 0), (503, 0)]) {
    test('a WebDAV folder that answers $status is '
        '${made == 0 ? 'not ' : ''}made', () async {
      final created = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        if (request.method == 'MKCOL' && request.uri.path == '/dav/') {
          created.add(request.uri.path);
        }
        request.response.statusCode = switch (request.method) {
          'PROPFIND' => created.isEmpty ? status : 207,
          'MKCOL' => 201,
          _ => 201,
        };
        if (request.response.statusCode == 207) {
          request.response.write('<d:multistatus xmlns:d="DAV:"/>');
        }
        await request.response.close();
      });
      final dir = await Directory.systemTemp.createTemp('anthorum_dav_root_');
      addTearDown(() => deleteTempDir(dir));
      final sync = NextcloudSync(
        NextcloudConfig(
          serverUrl: 'http://${server.address.address}:${server.port}/dav',
          username: 'alice',
          password: 'secret',
          kind: 'webdav',
        ),
      ).sync(Vault(dir));
      if (status case 401 || 503) {
        await expectLater(sync, throwsA(isA<WebDavStatusException>()));
      } else {
        await sync;
      }
      expect(created, hasLength(made));
    });
  }
}
