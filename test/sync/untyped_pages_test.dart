import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/settled_pages.dart';
import 'package:anthorum/sync_versions.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show loadProgramTexts, markProgramWrite, programWritesDir;
import 'package:anthorum_ui/vault_storage.dart';

import '../support/scan_inspector.dart';
import '../support/temp_dir.dart';

const _path = 'projects/plan.typ';
const _mac = 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6';

String _plan(String open) => '= Plan\nopen: $open\n';

/// A full disk for the copies in Kept copies.
class _NoCopies extends LocalVaultStorage {
  _NoCopies(super.root);

  bool full = false;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (full && path.startsWith('.anthorum/undo/')) {
      throw FileSystemException('No space left on device', path);
    }
    await super.writeBytes(path, bytes);
  }
}

/// A page that two devices changed, where a program wrote at least one copy,
/// or the copy here came from a paired device: nobody has anything to choose.
void main() {
  /// Two devices with one server, both with the plan at `open: 1`, or a device
  /// and its paired one (then [mac] is that one and has no engine of its own).
  Future<
    ({
      Vault mac,
      Vault phone,
      _NoCopies phoneDisk,
      Future<void> Function() syncMac,
      Future<void> Function() syncPhone,
    })
  >
  devices({bool paired = false}) async {
    final root = await Directory.systemTemp.createTemp('untyped-');
    addTearDown(() => deleteTempDir(root));
    Future<Directory> folder(String name) =>
        Directory('${root.path}/$name').create();
    final mac = Vault(await folder('mac'));
    final phoneDisk = _NoCopies(await folder('phone'));
    final phone = Vault.withStorage(phoneDisk);
    final cloud = Vault(await folder('cloud'));
    for (final vault in [mac, phone, cloud]) {
      await vault.ensureCreated();
    }
    final server = VaultDavServer(
      storage: paired ? mac.storage : cloud.storage,
      password: 'secret',
    );
    final port = await server.start();
    addTearDown(server.close);
    final config = NextcloudConfig(
      serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
      username: 'peer',
      password: 'secret',
      kind: paired ? 'peer' : 'webdav',
      peerId: paired ? _mac : null,
    );
    Future<void> sync(Vault vault) => NextcloudSync(config).sync(vault);
    await mac.storage.writeText(_path, _plan('1'));
    for (var pass = 0; pass < 2; pass++) {
      if (!paired) await sync(mac);
      await sync(phone);
    }
    expect(await phone.storage.readText(_path), _plan('1'));
    return (
      mac: mac,
      phone: phone,
      phoneDisk: phoneDisk,
      syncMac: () async => paired ? null : await sync(mac),
      syncPhone: () => sync(phone),
    );
  }

  /// A program writes [open] over what the page holds now.
  Future<void> program(
    Vault vault,
    String open, {
    DateTime? at,
    bool marks = true,
  }) async {
    final before = await vault.storage.readText(_path);
    await vault.storage.writeText(_path, _plan(open));
    if (marks) {
      await markProgramWrite(
        vault.storage,
        _path,
        before: before,
        after: _plan(open),
        by: 'roadmap-sync',
        now: at,
      );
    }
  }

  Future<String> page(Vault vault) => vault.storage.readText(_path);

  Future<List<String>> older(Vault vault) async => [
    for (final version in await listSyncVersions(vault.storage))
      if (version.path == _path) await vault.storage.readText(version.copyPath),
  ];

  final later = DateTime.now().add(const Duration(minutes: 5));

  for (final paired in [false, true]) {
    final over = paired ? 'a paired device' : 'the server';

    for (final phoneLater in [false, true]) {
      test(
        'the plan that a program changed on two devices ends with the text '
        'written ${phoneLater ? 'here' : 'there'} later, over $over',
        () async {
          final d = await devices(paired: paired);
          await program(d.mac, '2', at: phoneLater ? null : later);
          await program(d.phone, '3', at: phoneLater ? later : null);
          await d.syncMac();
          await d.syncPhone();
          await d.syncPhone();
          await d.syncMac();
          final (newer, other) = phoneLater ? ('3', '2') : ('2', '3');
          expect(await page(d.phone), _plan(newer));
          expect(await page(d.mac), _plan(newer));
          expect(await loadSyncConflicts(d.phone), isEmpty);
          expect(await loadSyncConflicts(d.mac), isEmpty);
          expect(await older(d.phone), [_plan(other)]);
          final line = (await listSettledPages(d.phone.storage)).single;
          expect(line.path, _path);
          expect(line.keptHere, phoneLater);
          expect(line.peerId, paired ? _mac : null);
          expect(await d.phone.storage.readText(line.copyPath), _plan(other));
        },
      );
    }

    test(
      'a typed text stays over a later one of a program, over $over',
      () async {
        final d = await devices(paired: paired);
        await program(d.mac, '2', at: later);
        await d.phone.saveNote(_path, _plan('typed'));
        await d.syncMac();
        await d.syncPhone();
        await d.syncPhone();
        await d.syncMac();
        expect(await page(d.phone), _plan('typed'));
        expect(await page(d.mac), _plan('typed'));
        expect(await loadSyncConflicts(d.phone), isEmpty);
        expect(await older(d.phone), [_plan('2')]);
      },
    );

    test(
      "another person's text comes in over a program's, over $over",
      () async {
        final d = await devices(paired: paired);
        await d.mac.saveNote(_path, _plan('typed'));
        await program(d.phone, '3', at: later);
        await d.syncMac();
        await d.syncPhone();
        expect(await page(d.phone), _plan('typed'));
        expect(await loadSyncConflicts(d.phone), isEmpty);
        expect(await older(d.phone), [_plan('3')]);
      },
    );

    test('typing on both sides still asks, over $over', () async {
      final d = await devices(paired: paired);
      await d.mac.saveNote(_path, _plan('typed there'));
      await d.phone.saveNote(_path, _plan('typed here'));
      await d.syncMac();
      for (var pass = 0; pass < 2; pass++) {
        await d.syncPhone();
        final question = (await loadSyncConflicts(d.phone)).single;
        expect(question.asks(), isTrue);
        expect(await page(d.phone), _plan('typed here'));
      }
      expect(await listSettledPages(d.phone.storage), isEmpty);
    });

    test('a program that wrote on top of typed texts on both sides asks, '
        'over $over', () async {
      final d = await devices(paired: paired);
      await d.mac.saveNote(_path, _plan('typed there'));
      await program(d.mac, 'typed there 2');
      await d.phone.saveNote(_path, _plan('typed here'));
      await program(d.phone, 'typed here 2', at: later);
      await d.syncMac();
      await d.syncPhone();
      expect(await loadSyncConflicts(d.phone), hasLength(1));
      expect(await page(d.phone), _plan('typed here 2'));
    });

    test(
      'the question stays when the other copy can not be kept, over $over',
      () async {
        final d = await devices(paired: paired);
        await program(d.mac, '2', at: later);
        await program(d.phone, '3');
        await d.syncMac();
        d.phoneDisk.full = true;
        for (var pass = 0; pass < 2; pass++) {
          await d.syncPhone();
          final question = (await loadSyncConflicts(d.phone)).single;
          expect(await page(d.phone), _plan('3'));
          expect(
            await d.phone.storage.readText(question.remoteSnapshot!),
            _plan('2'),
          );
        }
        expect(await listSettledPages(d.phone.storage), isEmpty);
        // Room again: the question that waited ends by itself.
        d.phoneDisk.full = false;
        await d.syncPhone();
        expect(await page(d.phone), _plan('2'));
        expect(await loadSyncConflicts(d.phone), isEmpty);
        expect(await older(d.phone), [_plan('3')]);
      },
    );
  }

  test(
    'a question ends when the word that a program wrote comes later',
    () async {
      final d = await devices();
      final before = await page(d.mac);
      await program(d.mac, '2', marks: false);
      await d.phone.saveNote(_path, _plan('typed'));
      await d.syncMac();
      await d.syncPhone();
      expect(await loadSyncConflicts(d.phone), hasLength(1));
      await markProgramWrite(
        d.mac.storage,
        _path,
        before: before,
        after: _plan('2'),
        by: 'roadmap-sync',
      );
      await d.syncMac();
      await d.syncPhone();
      expect(await loadSyncConflicts(d.phone), isEmpty);
      expect(await page(d.phone), _plan('typed'));
      expect(await older(d.phone), [_plan('2')]);
    },
  );

  test(
    "a program's text that a person put back after typing is a choice",
    () async {
      final d = await devices();
      await program(d.phone, '3');
      await d.phone.saveNote(_path, _plan('typed'));
      await d.phone.saveNote(_path, _plan('3'));
      await d.mac.saveNote(_path, _plan('typed there'));
      await d.syncMac();
      await d.syncPhone();
      expect(await loadSyncConflicts(d.phone), hasLength(1));
      expect(await page(d.phone), _plan('3'));
    },
  );

  test('what a program wrote before the last sync says nothing about a text '
      'that a person puts back now', () async {
    final d = await devices();
    final long = DateTime.now().subtract(const Duration(days: 3));
    await markProgramWrite(
      d.phone.storage,
      _path,
      before: _plan('1'),
      after: _plan('0'),
      by: 'roadmap-sync',
      now: long,
    );
    await d.phone.saveNote(_path, _plan('0'));
    await d.mac.saveNote(_path, _plan('typed there'));
    await d.syncMac();
    await d.syncPhone();
    expect(await loadSyncConflicts(d.phone), hasLength(1));
    expect(await page(d.phone), _plan('0'));
  });

  test(
    'a write a program made before it made the text is not followed',
    () async {
      final d = await devices();
      final now = DateTime.now();
      Future<void> wrote(String from, String to, int minute) =>
          markProgramWrite(
            d.phone.storage,
            _path,
            before: _plan(from),
            after: _plan(to),
            by: 'roadmap-sync',
            now: now.add(Duration(minutes: minute)),
          );
      // A person typed 2 and a program made 3 of it; later a program made 2.
      await wrote('2', '3', 1);
      await wrote('1', '2', 2);
      String sha(String n) => sha256.convert(utf8.encode(_plan(n))).toString();
      final texts = await loadProgramTexts(
        d.phone.storage,
        _path,
        base: sha('1'),
        since: now,
      );
      expect(texts.writtenAt(sha('2')), isNotNull);
      expect(texts.writtenAt(sha('3')), isNull);
    },
  );

  test('a side that was deleted always asks', () async {
    final d = await devices();
    await program(d.mac, '2');
    await d.phone.deleteNote(_path);
    await d.syncMac();
    await d.syncPhone();
    expect((await loadSyncConflicts(d.phone)).single.localExists, isFalse);
  });

  test('a damaged row about what programs wrote counts as nothing', () async {
    final d = await devices();
    await program(d.phone, '3');
    final file = (await d.phone.storage.list(path: programWritesDir)).single;
    final row = await d.phone.storage.readText(file.path);
    await d.phone.storage.writeText(
      file.path,
      '${row.substring(0, 60)}\n[]\n{"at":"soon","path":"$_path","from":1}\n',
    );
    await d.mac.saveNote(_path, _plan('typed there'));
    await d.syncMac();
    await d.syncPhone();
    expect(await loadSyncConflicts(d.phone), hasLength(1));
  });

  group('a text that came from a paired device', () {
    late Vault mac, cloud, phone;
    late NextcloudConfig viaMac, viaCloud;

    /// The phone has `open: 2` from the Mac; the server already has `open: 3`.
    setUp(() async {
      final root = await Directory.systemTemp.createTemp('untyped-paired-');
      addTearDown(() => deleteTempDir(root));
      Future<Vault> vault(String name) async {
        final vault = Vault(await Directory('${root.path}/$name').create());
        await vault.ensureCreated();
        return vault;
      }

      Future<NextcloudConfig> serve(Vault vault, {String? peerId}) async {
        final server = VaultDavServer(
          storage: vault.storage,
          password: 'secret',
        );
        final port = await server.start();
        addTearDown(server.close);
        return NextcloudConfig(
          serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
          username: 'peer',
          password: 'secret',
          kind: peerId == null ? 'webdav' : 'peer',
          peerId: peerId,
        );
      }

      mac = await vault('mac');
      cloud = await vault('cloud');
      phone = await vault('phone');
      viaMac = await serve(mac, peerId: _mac);
      viaCloud = await serve(cloud);
      await cloud.saveNote(_path, _plan('1'));
      await mac.saveNote(_path, _plan('1'));
      for (final config in [viaCloud, viaCloud, viaMac]) {
        await NextcloudSync(config).sync(phone);
      }
      await mac.saveNote(_path, _plan('2'));
      await NextcloudSync(viaMac).sync(phone);
      await cloud.saveNote(_path, _plan('3'));
      await NextcloudSync(viaCloud).sync(phone);
    });

    test('waits for that device instead of asking, and ends with it', () async {
      final waiting = (await loadSyncConflicts(phone)).single;
      expect(waiting.waitsFor, _mac);
      expect(waiting.asks(), isFalse);
      expect(await page(phone), _plan('2'));
      expect(await phone.storage.readText(waiting.remoteSnapshot!), _plan('3'));
      // More syncs with the server change nothing about it.
      await NextcloudSync(viaCloud).sync(phone);
      expect((await loadSyncConflicts(phone)).single.asks(), isFalse);
      // The Mac wrote the server's text later than the one it gave.
      await mac.saveNote(_path, _plan('3'));
      await NextcloudSync(viaMac).sync(phone);
      await NextcloudSync(viaCloud).sync(phone);
      expect(await loadSyncConflicts(phone), isEmpty);
      expect(await page(phone), _plan('3'));
    });

    test('is counted as waiting, not as a question', () async {
      final workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
      );
      addTearDown(workspace.dispose);
      workspace.syncConflicts = await loadSyncConflicts(phone);
      expect(workspace.syncConflicts, isEmpty);
      expect(workspace.pagesWaiting, 1);
    });

    test('asks after a day without that device', () async {
      final waiting = (await loadSyncConflicts(phone)).single;
      final made = waiting.createdAt;
      expect(waiting.asks(made.add(const Duration(hours: 23))), isFalse);
      expect(waiting.asks(made.add(const Duration(hours: 24))), isTrue);
    });

    test('asks at once when somebody types on the page', () async {
      await phone.saveNote(_path, _plan('typed'));
      final result = await NextcloudSync(viaCloud).sync(phone);
      expect(result.conflicts, 1);
      final question = (await loadSyncConflicts(phone)).single;
      expect(question.waitsFor, isNull);
      expect(await page(phone), _plan('typed'));
    });
  });

  test('the list of what was settled leaves out a page whose copy is gone, and '
      'survives a damaged file', () async {
    final root = await Directory.systemTemp.createTemp('untyped-list-');
    addTearDown(() => deleteTempDir(root));
    final storage = LocalVaultStorage(root);
    final copy = await keepSyncVersion(storage, _path, utf8.encode('old'));
    await addSettledPage(
      storage,
      SettledPage(
        path: _path,
        at: DateTime.utc(2026, 12, 28),
        copyPath: copy,
        keptSha256: '0',
        keptHere: false,
      ),
    );
    expect(await listSettledPages(storage), hasLength(1));
    await storage.delete(copy);
    expect(await listSettledPages(storage), isEmpty);
    await storage.writeText(settledPagesPath, '{');
    expect(await listSettledPages(storage), isEmpty);
  });
}
