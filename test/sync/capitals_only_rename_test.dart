import 'dart:io';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/any_case_storage.dart';
import '../support/temp_dir.dart';

/// A paired device with a version that refuses such a rename.
class _EarlierServer extends VaultDavServer {
  _EarlierServer({required super.storage, super.password});

  @override
  Future<void> handle(HttpRequest request) async {
    if (request.method != 'MOVE') return super.handle(request);
    request.response.statusCode = HttpStatus.preconditionFailed;
    await request.response.close();
  }
}

Future<NextcloudConfig> _serve(VaultDavServer server) async {
  addTearDown(server.close);
  return NextcloudConfig(
    serverUrl:
        'http://127.0.0.1:${await server.start()}${VaultDavServer.rootPath}',
    username: 'peer',
    password: 'secret',
    kind: 'peer',
    peerId: 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6',
  );
}

Future<void> _respell(Directory dir) async {
  await File('${dir.path}/notes/Page.typ').rename('${dir.path}/notes/page.typ');
}

/// Two paired devices; `here` calls `there`.
void main() {
  for (final writeRespells in [false, true]) {
    group('a write gives its spelling: $writeRespells,', () {
      late Directory hereDir;
      late Directory thereDir;
      late Vault here;
      late Vault there;
      late NextcloudConfig config;

      setUp(() async {
        final root = await Directory.systemTemp.createTemp('capitals-');
        addTearDown(() => deleteTempDir(root));
        hereDir = await Directory('${root.path}/here').create();
        thereDir = await Directory('${root.path}/there').create();
        here = Vault.withStorage(
          AnyCaseStorage(hereDir, writeRespells: writeRespells),
        );
        there = Vault.withStorage(
          AnyCaseStorage(thereDir, writeRespells: writeRespells),
        );
        await here.ensureCreated();
        await there.ensureCreated();
        config = await _serve(
          VaultDavServer(
            storage: there.storage,
            password: 'secret',
            generation: there.writeGeneration,
          ),
        );
        await here.storage.writeText('notes/Page.typ', 'text\n');
        await NextcloudSync(config).sync(here);
      });

      /// Both hold the page once, as [text], and nothing is left to do.
      Future<void> settled(String name, String text) async {
        expect(namesIn(hereDir, 'notes'), [name]);
        expect(namesIn(thereDir, 'notes'), [name]);
        expect(await here.storage.readText('notes/$name'), text);
        expect(await there.storage.readText('notes/$name'), text);
        expect(await loadSyncConflicts(here), isEmpty);
        final again = await NextcloudSync(config).sync(here);
        expect(again.renamed + again.uploadedContent, 0);
        expect(again.downloadedContent, 0);
      }

      test('renamed here', () async {
        await _respell(hereDir);
        final result = await NextcloudSync(config).sync(here);
        expect(result.renamed, 1);
        await settled('page.typ', 'text\n');
      });

      test('renamed on the other device', () async {
        await _respell(thereDir);
        final result = await NextcloudSync(config).sync(here);
        expect(result.renamed, 1);
        expect(result.requiresIndexRefresh, isTrue);
        await settled('page.typ', 'text\n');
      });

      test('renamed here and changed here', () async {
        await _respell(hereDir);
        await here.storage.writeText('notes/page.typ', 'text\nmore\n');
        await NextcloudSync(config).sync(here);
        await settled('page.typ', 'text\nmore\n');
      });

      test('renamed here, changed on the other device', () async {
        await _respell(hereDir);
        await there.storage.writeText('notes/Page.typ', 'text\nmore\n');
        await NextcloudSync(config).sync(here);
        await settled('page.typ', 'text\nmore\n');
      });

      test('renamed on the other device, changed here', () async {
        await _respell(thereDir);
        await here.storage.writeText('notes/Page.typ', 'text\nmore\n');
        await NextcloudSync(config).sync(here);
        await settled('page.typ', 'text\nmore\n');
      });

      test('renamed and changed on the other device, changed here', () async {
        await _respell(thereDir);
        await there.storage.writeText('notes/page.typ', 'other words\n');
        await here.storage.writeText('notes/Page.typ', 'my words\n');
        await NextcloudSync(config).sync(here);
        expect(namesIn(hereDir, 'notes'), ['page.typ']);
        expect(await here.storage.readText('notes/page.typ'), 'my words\n');
        final conflict = (await loadSyncConflicts(here)).single;
        expect(
          await here.storage.readText(conflict.remoteSnapshot!),
          'other words\n',
        );
      });
    });
  }

  group('two kinds of disk,', () {
    late Directory hereDir;
    late Directory thereDir;
    late Vault here;
    late Vault there;

    Future<NextcloudConfig> pair({
      required VaultStorage Function(Directory) hereDisk,
      required VaultStorage Function(Directory) thereDisk,
      bool earlier = false,
    }) async {
      final root = await Directory.systemTemp.createTemp('capitals-');
      addTearDown(() => deleteTempDir(root));
      hereDir = await Directory('${root.path}/here').create();
      thereDir = await Directory('${root.path}/there').create();
      here = Vault.withStorage(hereDisk(hereDir));
      there = Vault.withStorage(thereDisk(thereDir));
      await here.ensureCreated();
      await there.ensureCreated();
      final config = await _serve(
        earlier
            ? _EarlierServer(storage: there.storage, password: 'secret')
            : VaultDavServer(storage: there.storage, password: 'secret'),
      );
      await here.storage.writeText('notes/Page.typ', 'text\n');
      await NextcloudSync(config).sync(here);
      return config;
    }

    for (final (name, hereDisk, thereDisk) in [
      ('one that keeps them apart here', LocalVaultStorage.new, _anyCase),
      ('one that keeps them apart there', _anyCase, LocalVaultStorage.new),
      ('no rename in place', _noRename, _noRename),
    ]) {
      test(name, () async {
        final config = await pair(hereDisk: hereDisk, thereDisk: thereDisk);
        await _respell(hereDir);
        await NextcloudSync(config).sync(here);
        expect(namesIn(thereDir, 'notes'), ['page.typ']);
        await File(
          '${thereDir.path}/notes/page.typ',
        ).rename('${thereDir.path}/notes/PAGE.typ');
        // As the poll does it: the folder here is not read again.
        await NextcloudSync(
          config,
        ).sync(here, trigger: 'poll', remoteChanged: true);
        for (final dir in [hereDir, thereDir]) {
          expect(namesIn(dir, 'notes'), ['PAGE.typ']);
          expect(
            await File('${dir.path}/notes/PAGE.typ').readAsString(),
            'text\n',
          );
        }
      });
    }

    test('two pages that differ in capitals stay two', () async {
      final config = await pair(
        hereDisk: LocalVaultStorage.new,
        thereDisk: LocalVaultStorage.new,
      );
      if (File('${thereDir.path}/notes/page.typ').existsSync()) {
        markTestSkipped('this disk holds one page for both names');
        return;
      }
      await there.storage.writeText('notes/page.typ', 'another\n');
      await NextcloudSync(config).sync(here);
      await expectLater(
        here.storage.respell('notes/Page.typ', 'notes/page.typ'),
        throwsStateError,
      );
      for (final vault in [here, there]) {
        expect(await vault.storage.readText('notes/Page.typ'), 'text\n');
        expect(await vault.storage.readText('notes/page.typ'), 'another\n');
      }
    });

    test('an earlier version there: names differ, text syncs', () async {
      final config = await pair(
        hereDisk: _anyCase,
        thereDisk: _anyCase,
        earlier: true,
      );
      await _respell(hereDir);
      await NextcloudSync(config).sync(here);
      await here.storage.writeText('notes/page.typ', 'text\nmore\n');
      await NextcloudSync(config).sync(here);
      expect(await there.storage.readText('notes/Page.typ'), 'text\nmore\n');
      await there.storage.writeText('notes/Page.typ', 'text\nmore\nend\n');
      await NextcloudSync(config).sync(here);
      expect(
        await here.storage.readText('notes/page.typ'),
        'text\nmore\nend\n',
      );
      expect(namesIn(hereDir, 'notes'), ['page.typ']);
      expect(namesIn(thereDir, 'notes'), ['Page.typ']);
    });

    test('a page with an open conflict waits, the others sync', () async {
      final config = await pair(hereDisk: _anyCase, thereDisk: _anyCase);
      await here.storage.writeText('notes/Page.typ', 'mine\n');
      await there.storage.writeText('notes/Page.typ', 'theirs\n');
      await NextcloudSync(config).sync(here);
      expect(await loadSyncConflicts(here), hasLength(1));
      await _respell(thereDir);
      await there.storage.writeText('notes/other.typ', 'other\n');
      await NextcloudSync(config).sync(here);
      expect(await here.storage.readText('notes/other.typ'), 'other\n');
      expect(await here.storage.readText('notes/Page.typ'), 'mine\n');
      expect(await there.storage.readText('notes/page.typ'), 'theirs\n');
      expect(await loadSyncConflicts(here), hasLength(1));
    });

    test('the open page follows the name', () async {
      final config = await pair(hereDisk: _anyCase, thereDisk: _anyCase);
      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
        databaseForVault: (_) async => null,
        useForegroundService: false,
      );
      addTearDown(controller.dispose);
      await controller.openVault(
        VaultEntry(id: 'v', name: 'V', path: hereDir.path),
        storage: here.storage,
      );
      controller
        ..note = 'notes/Page.typ'
        ..source = 'text\n';
      await _respell(thereDir);
      expect(await controller.syncNow(configOverride: config), isTrue);
      expect(controller.note, 'notes/page.typ');
      expect(controller.source, 'text\n');
      controller.edit('text\ntyped\n');
      expect(await controller.save(syncAfter: false), isTrue);
      expect(namesIn(hereDir, 'notes'), ['page.typ']);
      expect(await controller.syncNow(configOverride: config), isTrue);
      expect(await there.storage.readText('notes/page.typ'), contains('typed'));
    });
  });
}

VaultStorage _anyCase(Directory root) => AnyCaseStorage(root);
VaultStorage _noRename(Directory root) => AnyCaseStorage(root, renames: false);
