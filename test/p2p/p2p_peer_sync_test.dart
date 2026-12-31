import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/p2p/reader_guard.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/sync_versions.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        GroupMember,
        GroupRole,
        GroupSpace,
        createGroupSpace,
        groupDeviceId,
        joinMembers,
        readGroupMe,
        readGroupSpace,
        setGroupRole,
        settleGroupRoles,
        writeGroupMe;
import '../support/temp_dir.dart';

/// A paired peer is synced by the ordinary engine against the peer's vault
/// served as WebDAV. Here the tunnel is skipped: the client talks to the
/// server's loopback port directly, which is all the tunnel forwards to.
void main() {
  test('two vaults converge through the peer DAV server', () async {
    final root = await Directory.systemTemp.createTemp('p2p-peer-');
    addTearDown(() => deleteTempDir(root));
    final a = Vault(await Directory('${root.path}/a').create());
    await a.ensureCreated();
    for (var i = 0; i < 5; i++) {
      await a.saveNote('notes/n$i.typ', 'Note $i — тест');
    }
    final asset = Uint8List(300 * 1024)..fillRange(0, 1024, 7);
    await a.storage.writeBytes('assets/pic.bin', asset);

    final written = <String>[];
    var notified = 0;
    final server = VaultDavServer(
      storage: a.storage,
      password: 'secret',
      generation: a.writeGeneration,
      onWritten: written.add,
      onNotify: () => notified++,
    );
    final port = await server.start();
    addTearDown(server.close);

    const peerId = 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6';
    final config = NextcloudConfig(
      serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
      username: 'peer',
      password: 'secret',
      kind: 'peer',
      peerId: peerId,
    );
    expect(config.isReady, isTrue);
    expect(config.isWebDav, isTrue);

    final b = Vault(await Directory('${root.path}/b').create());
    await b.ensureCreated();
    await NextcloudSync(config).sync(b);
    for (var i = 0; i < 5; i++) {
      expect(await b.storage.readText('notes/n$i.typ'), 'Note $i — тест');
    }
    expect(await b.storage.readBytes('assets/pic.bin'), asset);
    // Cursors live in a per-peer file; the server's file stays untouched.
    expect(
      await b.storage.exists('.anthorum/sync_state.peer-a1b2c3d4e5f6a7b8.json'),
      isTrue,
    );
    expect(await b.storage.exists('.anthorum/sync_state.json'), isFalse);

    // B -> A
    await b.saveNote('notes/n1.typ', 'Edited on b');
    await NextcloudSync(config).sync(b);
    expect(await a.storage.readText('notes/n1.typ'), 'Edited on b');
    expect(written, contains('notes/n1.typ'));

    // A -> B
    await a.saveNote('notes/n2.typ', 'Edited on a');
    await NextcloudSync(config).sync(b);
    expect(await b.storage.readText('notes/n2.typ'), 'Edited on a');

    // Deletion on A reaches B.
    await a.storage.delete('notes/n3.typ');
    await NextcloudSync(config).sync(b);
    expect(await b.storage.exists('notes/n3.typ'), isFalse);

    // Deletion on B reaches A.
    await b.storage.delete('notes/n0.typ');
    await NextcloudSync(config).sync(b);
    expect(await a.storage.exists('notes/n0.typ'), isFalse);

    // Both sides edit: one conflict, nothing lost.
    await a.saveNote('notes/n4.typ', 'A version');
    await b.saveNote('notes/n4.typ', 'B version');
    await NextcloudSync(config).sync(b);
    final conflicts = await loadSyncConflicts(b);
    expect(conflicts.map((c) => c.path), contains('notes/n4.typ'));
    expect(await a.storage.readText('notes/n4.typ'), 'A version');

    // Nothing changed: a second pass writes nothing on A.
    written.clear();
    await NextcloudSync(config).sync(b);
    expect(written, isEmpty);
    expect(notified, 0);
  });

  for (final readerLeads in [true, false]) {
    test('what a reader changes stays on the reader: '
        '${readerLeads ? 'their' : "the owner's"} device syncs', () async {
      final root = await Directory.systemTemp.createTemp('p2p-reader-');
      addTearDown(() => deleteTempDir(root));
      final ids = {'teo': 'a' * 64, 'ana': 'b' * 64};
      Future<Vault> phone(String me) async {
        final vault = Vault(await Directory('${root.path}/$me').create());
        await vault.ensureCreated();
        await createGroupSpace(
          vault.storage,
          GroupSpace(
            id: 'trip',
            name: 'Trip',
            members: [
              for (final MapEntry(key: id, value: node) in ids.entries)
                GroupMember(
                  id: id,
                  name: id,
                  knowsRoles: true,
                  devices: {groupDeviceId(node): 'Phone of $id'},
                ),
            ],
          ),
        );
        await writeGroupMe(vault.storage, me);
        return vault;
      }

      final teo = await phone('teo'), ana = await phone('ana');
      await teo.saveNote('notes/plan.typ', 'Leave at noon');
      await teo.saveNote('notes/old.typ', 'Not needed');
      await teo.saveNote('notes/trip.typ', 'Where we go');
      final (here, there) = readerLeads ? (ana, teo) : (teo, ana);
      final (hereId, thereId) = readerLeads
          ? (ids['ana']!, ids['teo']!)
          : (ids['teo']!, ids['ana']!);
      final server = VaultDavServer(
        storage: there.storage,
        authorize: (user, password) => password == 'secret',
        mayWrite: (user, _) async => !await peerOnlyReads(there.storage, user),
        mayPutPeople: (user, bytes) => mayPutPeople(there.storage, user, bytes),
      );
      final port = await server.start();
      addTearDown(server.close);
      final config = NextcloudConfig(
        serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
        username: hereId,
        password: 'secret',
        kind: 'peer',
        peerId: thereId,
      );
      Future<void> sync() => NextcloudSync(config).sync(here);
      Future<String> text(Vault vault, String path) =>
          vault.storage.readText(path);

      await sync();
      expect(await text(ana, 'notes/plan.typ'), 'Leave at noon');
      // While Ana may edit, her change arrives.
      await ana.saveNote('notes/plan.typ', 'Leave at one');
      await sync();
      expect(await text(teo, 'notes/plan.typ'), 'Leave at one');

      await setGroupRole(
        teo.storage,
        'ana',
        GroupRole.read,
        now: DateTime.now(),
      );
      // Ana writes before her phone has heard it.
      await ana.saveNote('notes/plan.typ', 'Leave at two');
      await ana.storage.delete('notes/old.typ');
      await ana.storage.writeText(
        'notes/journey.typ',
        await text(ana, 'notes/trip.typ'),
      );
      await ana.storage.delete('notes/trip.typ');
      await sync();
      await ana.saveNote('notes/mine.typ', 'A page of Ana');
      await sync();
      expect((await readGroupSpace(ana.storage))!.readsOnly('ana'), isTrue);
      expect(await text(teo, 'notes/plan.typ'), 'Leave at one');
      expect(await teo.storage.exists('notes/mine.typ'), isFalse);
      expect(await teo.storage.exists('notes/old.typ'), isTrue);
      expect(await teo.storage.exists('notes/trip.typ'), isTrue);
      expect(await teo.storage.exists('notes/journey.typ'), isFalse);
      expect(await text(ana, 'notes/journey.typ'), 'Where we go');
      expect(await text(ana, 'notes/plan.typ'), 'Leave at two');
      expect(await text(ana, 'notes/mine.typ'), 'A page of Ana');
      expect(await loadSyncConflicts(here), isEmpty);

      // Her device's own news in the list of people still arrives.
      await settleGroupRoles(
        ana.storage,
        mark: true,
        device: (id: groupDeviceId('c' * 64), name: 'Tablet of ana'),
      );
      await sync();
      expect(
        (await readGroupSpace(teo.storage))!.member('ana')!.devices.values,
        contains('Tablet of ana'),
      );

      // The owner's pages go on arriving.
      await teo.saveNote('notes/new.typ', 'Bring a coat');
      await sync();
      expect(await text(ana, 'notes/new.typ'), 'Bring a coat');

      // Once she may edit again, her pages count.
      await setGroupRole(
        teo.storage,
        'ana',
        GroupRole.edit,
        now: DateTime.now(),
      );
      await sync();
      await sync();
      expect(await text(teo, 'notes/plan.typ'), 'Leave at two');
      expect(await text(teo, 'notes/mine.typ'), 'A page of Ana');
    });
  }

  test('two members of a shared vault each stay who they are', () async {
    final root = await Directory.systemTemp.createTemp('p2p-group-');
    addTearDown(() => deleteTempDir(root));
    Future<Vault> member(String id, String name) async {
      final vault = Vault(await Directory('${root.path}/$id').create());
      await vault.ensureCreated();
      await createGroupSpace(
        vault.storage,
        GroupSpace(
          id: 'trip',
          name: 'Trip',
          members: [
            const GroupMember(id: 'teo', name: 'Teo'),
            if (id != 'teo') GroupMember(id: id, name: name),
          ],
        ),
      );
      await writeGroupMe(vault.storage, id);
      return vault;
    }

    final teo = await member('teo', 'Teo');
    final ana = await member('ana', 'Ana');
    // Somebody else joined at Teo's meanwhile, so both lists changed.
    await joinMembers(teo.storage, const GroupMember(id: 'rui', name: 'Rui'));
    await writeGroupMe(teo.storage, 'teo');
    await teo.saveNote('notes/plan.typ', 'Leave at noon');
    await teo.storage.writeText('_system/group/conflicts.json', '{}');
    final server = VaultDavServer(storage: teo.storage, password: 'secret');
    final port = await server.start();
    addTearDown(server.close);
    const peerId = 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6';
    final config = NextcloudConfig(
      serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
      username: 'peer',
      password: 'secret',
      kind: 'peer',
      peerId: peerId,
    );

    Future<void> check() async {
      expect(await loadSyncConflicts(ana), isEmpty);
      expect(await readGroupMe(teo.storage), 'teo');
      expect(await readGroupMe(ana.storage), 'ana');
      for (final vault in [teo, ana]) {
        expect(
          (await readGroupSpace(vault.storage))!.members.map((m) => m.id),
          unorderedEquals(['teo', 'ana', 'rui']),
        );
      }
      expect(await teo.storage.exists('_system/group/conflicts.json'), isTrue);
      expect(await ana.storage.exists('_system/group/conflicts.json'), isFalse);
    }

    await NextcloudSync(config).sync(ana);
    expect(await ana.storage.readText('notes/plan.typ'), 'Leave at noon');
    await check();

    // Version 0.51.0 had synced these files: its memory of them deletes none.
    final state = File(
      '${root.path}/ana/.anthorum/sync_state.peer-${peerId.substring(0, 16)}'
      '.json',
    );
    final json = jsonDecode(await state.readAsString()) as Map<String, dynamic>;
    final holder =
        json.values.firstWhere(
              (value) => value is Map && value.containsKey('notes/plan.typ'),
            )
            as Map<String, dynamic>;
    holder['_system/group/me.json'] = holder['notes/plan.typ'];
    await state.writeAsString(jsonEncode(json));
    await NextcloudSync(config).sync(ana);
    await check();
    expect(await state.readAsString(), isNot(contains('group/me.json')));
  });

  test("an agent's record never asks between paired devices", () async {
    // 2026-12-24: a Mac that had been closed for hours held old copies of the
    // news bot's channels; the phone had newer ones from Nextcloud and stopped
    // on 17 conflicts nobody had made.
    const path = 'notes/records/channel/channel-visao.typ';
    String record(String at) =>
        '#show: tylog.note.with(\n  id: "channel-visao",\n  kind: "channel",\n'
        '  properties: ("last_post_at": "$at", "owner": "amadora-news",),\n)\n';
    final old = record('2026-12-23T10:00:00+00:00');
    final mid = record('2026-12-23T12:00:00+00:00');
    final latest = record('2026-12-23T22:00:00+00:00');
    final root = await Directory.systemTemp.createTemp('p2p-agent-');
    addTearDown(() => deleteTempDir(root));
    Future<Vault> open(String name) async {
      final vault = Vault(await Directory('${root.path}/$name').create());
      await vault.ensureCreated();
      await vault.storage.createDirectory('notes/records/channel');
      return vault;
    }

    Future<NextcloudConfig> serve(Vault vault, {String? peerId}) async {
      final server = VaultDavServer(storage: vault.storage, password: 'secret');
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

    final mac = await open('mac');
    final cloud = await open('cloud');
    final phone = await open('phone');
    final viaMac = await serve(mac, peerId: 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6');
    final viaCloud = await serve(cloud);

    // No server yet: the newer copy wins on both devices.
    await mac.storage.writeText(path, old);
    await phone.storage.writeText(path, mid);
    await NextcloudSync(viaMac).sync(phone);
    expect(await loadSyncConflicts(phone), isEmpty);
    expect(await phone.storage.readText(path), mid);
    expect(await mac.storage.readText(path), mid);

    // With a server: neither copy moves until the server's version arrives.
    await cloud.storage.writeText(path, latest);
    await NextcloudSync(viaCloud).sync(phone);
    expect(await phone.storage.readText(path), latest);
    await mac.storage.writeText(path, old);
    await NextcloudSync(viaMac).sync(phone);
    expect(await loadSyncConflicts(phone), isEmpty);
    expect(await phone.storage.readText(path), latest);
    expect(await mac.storage.readText(path), old);

    // A conflict an older build recorded is settled the same way.
    await createSyncConflict(
      phone,
      path,
      localBytes: utf8.encode(latest),
      remoteBytes: utf8.encode(old),
    );
    await NextcloudSync(viaMac).sync(phone);
    expect(await loadSyncConflicts(phone), isEmpty);

    // The Mac gets the server's version itself, and the two agree.
    await mac.storage.writeText(path, latest);
    await NextcloudSync(viaMac).sync(phone);
    expect(await loadSyncConflicts(phone), isEmpty);
    expect(await phone.storage.readText(path), latest);
  });

  test('a conflict with a paired device lets a newer server copy in', () async {
    const path = 'notes/shared.typ';
    final root = await Directory.systemTemp.createTemp('p2p-server-');
    addTearDown(() => deleteTempDir(root));
    final vaults = <Vault>[];
    final configs = <NextcloudConfig>[];
    for (final name in ['mac', 'cloud', 'phone']) {
      final vault = Vault(await Directory('${root.path}/$name').create());
      await vault.ensureCreated();
      vaults.add(vault);
      final server = VaultDavServer(storage: vault.storage, password: 'secret');
      final port = await server.start();
      addTearDown(server.close);
      configs.add(
        NextcloudConfig(
          serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
          username: 'peer',
          password: 'secret',
          kind: name == 'mac' ? 'peer' : 'webdav',
          peerId: name == 'mac' ? 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6' : null,
        ),
      );
    }
    final [mac, cloud, phone] = vaults;
    await cloud.saveNote(path, 'first text');
    await NextcloudSync(configs[1]).sync(phone);
    await NextcloudSync(configs[1]).sync(phone);
    await mac.saveNote(path, 'the text of the Mac');
    await NextcloudSync(configs[0]).sync(phone);
    expect((await loadSyncConflicts(phone)).map((c) => c.path), [path]);

    // Nothing changed on the server: the question stays.
    await NextcloudSync(configs[1]).sync(phone);
    expect((await loadSyncConflicts(phone)).map((c) => c.path), [path]);

    // The Mac's text reached the server, so nothing is left to ask.
    await cloud.saveNote(path, 'the text of the Mac');
    await NextcloudSync(configs[1]).sync(phone);
    expect(await phone.storage.readText(path), 'the text of the Mac');
    expect(await loadSyncConflicts(phone), isEmpty);
    expect(
      [
        for (final version in await listSyncVersions(phone.storage))
          if (version.path == path)
            await phone.storage.readText(version.copyPath),
      ],
      ['first text'],
    );
    await NextcloudSync(configs[0]).sync(phone);
    expect(await loadSyncConflicts(phone), isEmpty);
  });

  /// The folders mac, cloud and phone, and how the phone reaches the first two.
  Future<({List<Vault> vaults, List<NextcloudConfig> configs})> three(
    Directory root,
  ) async {
    final vaults = <Vault>[];
    final configs = <NextcloudConfig>[];
    for (final name in ['mac', 'cloud', 'phone']) {
      final vault = Vault(await Directory('${root.path}/$name').create());
      await vault.ensureCreated();
      vaults.add(vault);
      final server = VaultDavServer(storage: vault.storage, password: 'secret');
      final port = await server.start();
      addTearDown(server.close);
      configs.add(
        NextcloudConfig(
          serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
          username: 'peer',
          password: 'secret',
          kind: name == 'mac' ? 'peer' : 'webdav',
          peerId: name == 'mac' ? 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6' : null,
        ),
      );
    }
    return (vaults: vaults, configs: configs);
  }

  test('a page of a paired device that the server has in a later version: the '
      "device's newer copy ends the question", () async {
    // 2026-12-28, a plan written on the Mac only: the phone got one version
    // from the Mac, then met a later one on the server, and asked for hours.
    const path = 'notes/plan.typ';
    final root = await Directory.systemTemp.createTemp('p2p-later-');
    addTearDown(() => deleteTempDir(root));
    final (:vaults, :configs) = await three(root);
    final [mac, cloud, phone] = vaults;
    final [viaMac, viaCloud, _] = configs;
    await cloud.saveNote(path, 'open: 1');
    await mac.saveNote(path, 'open: 1');
    for (final config in [viaCloud, viaCloud, viaMac]) {
      await NextcloudSync(config).sync(phone);
    }
    await mac.saveNote(path, 'open: 2');
    await NextcloudSync(viaMac).sync(phone);
    await cloud.saveNote(path, 'open: 3');
    await NextcloudSync(viaCloud).sync(phone);
    expect((await loadSyncConflicts(phone)).single.peerId, isNull);

    // The Mac has nothing newer yet: the question stays.
    await NextcloudSync(viaMac).sync(phone);
    expect(await loadSyncConflicts(phone), hasLength(1));

    await mac.saveNote(path, 'open: 3');
    await NextcloudSync(viaMac).sync(phone);
    expect(await loadSyncConflicts(phone), isEmpty);
    expect(await phone.storage.readText(path), 'open: 3');
    await NextcloudSync(viaCloud).sync(phone);
    expect(await loadSyncConflicts(phone), isEmpty);
    expect(await cloud.storage.readText(path), 'open: 3');
  });

  test('a page changed on the phone, or a server text the device does not '
      'have, is still asked', () async {
    const path = 'notes/plan.typ';
    for (final typed in [false, true]) {
      final root = await Directory.systemTemp.createTemp('p2p-asked-');
      addTearDown(() => deleteTempDir(root));
      final (:vaults, :configs) = await three(root);
      final [mac, cloud, phone] = vaults;
      final [viaMac, viaCloud, _] = configs;
      await cloud.saveNote(path, 'first');
      await mac.saveNote(path, 'first');
      for (final config in [viaCloud, viaCloud, viaMac]) {
        await NextcloudSync(config).sync(phone);
      }
      await mac.saveNote(path, 'from the Mac');
      await NextcloudSync(viaMac).sync(phone);
      if (typed) await phone.saveNote(path, 'typed on the phone');
      await cloud.saveNote(path, 'from a third device');
      await NextcloudSync(viaCloud).sync(phone);
      expect(await loadSyncConflicts(phone), hasLength(1));

      await mac.saveNote(path, 'newer from the Mac');
      await NextcloudSync(viaMac).sync(phone);
      expect(
        await phone.storage.readText(path),
        typed ? 'typed on the phone' : 'newer from the Mac',
      );
      await NextcloudSync(viaCloud).sync(phone);
      expect(await loadSyncConflicts(phone), hasLength(1));
      expect(await cloud.storage.readText(path), 'from a third device');
    }
  });

  /// The phone gets [second] of the computer's page without its record of the
  /// computer knowing it: from the server, or in a pass that Android stopped.
  Future<({Vault mac, Vault phone, NextcloudConfig viaMac, Directory root})>
  behind(String path, String second) async {
    final root = await Directory.systemTemp.createTemp('p2p-behind-');
    addTearDown(() => deleteTempDir(root));
    final (:vaults, :configs) = await three(root);
    final [mac, _, phone] = vaults;
    for (final text in ['open: 1', 'open: 2']) {
      await mac.saveNote(path, text);
      await mac.rememberLocalRevision(
        path,
        '${sha256.convert(utf8.encode(text))}',
      );
      if (text == 'open: 1') await NextcloudSync(configs[0]).sync(phone);
    }
    await phone.saveNote(path, second);
    await mac.saveNote(path, 'open: 3');
    return (mac: mac, phone: phone, viaMac: configs[0], root: root);
  }

  test("an older text of the computer on the phone is no edit of the phone's: "
      'the later one is taken', () async {
    // 2026-12-28: the phone had the plan as the computer wrote it two days
    // before, and asked about some 90 lines that nobody had typed there.
    const path = 'notes/plan.typ';
    final (:mac, :phone, :viaMac, root: _) = await behind(path, 'open: 2');
    await NextcloudSync(viaMac).sync(phone);
    expect(await loadSyncConflicts(phone), isEmpty);
    expect(await phone.storage.readText(path), 'open: 3');
    expect(await mac.storage.readText(path), 'open: 3');
  });

  test('a question that waits because the computer could not say that it had '
      'the text ends when it can', () async {
    const path = 'notes/plan.typ';
    final (mac: _, :phone, :viaMac, :root) = await behind(path, 'open: 2');
    final history = Directory('${root.path}/mac/.anthorum/local-history');
    await history.rename('${history.path}-away');
    await NextcloudSync(viaMac).sync(phone);
    expect(await loadSyncConflicts(phone), hasLength(1));
    expect(await phone.storage.readText(path), 'open: 2');

    if (await history.exists()) await history.delete(recursive: true);
    await Directory('${history.path}-away').rename(history.path);
    await NextcloudSync(viaMac).sync(phone);
    expect(await loadSyncConflicts(phone), isEmpty);
    expect(await phone.storage.readText(path), 'open: 3');
  });

  test('a text typed on the phone is still asked about', () async {
    const path = 'notes/plan.typ';
    final (:mac, :phone, :viaMac, root: _) = await behind(path, 'open: 9');
    for (var pass = 0; pass < 2; pass++) {
      await NextcloudSync(viaMac).sync(phone);
      expect(await loadSyncConflicts(phone), hasLength(1));
    }
    expect(await phone.storage.readText(path), 'open: 9');
    expect(await mac.storage.readText(path), 'open: 3');
  });

  test('an older text put back on the phone is still asked about', () async {
    const path = 'notes/plan.typ';
    final (:mac, :phone, :viaMac, root: _) = await behind(path, 'open: 2');
    await NextcloudSync(viaMac).sync(phone);
    await mac.rememberLocalRevision(
      path,
      '${sha256.convert(utf8.encode('open: 3'))}',
    );
    await phone.saveNote(path, 'open: 2');
    await mac.saveNote(path, 'open: 4');
    await NextcloudSync(viaMac).sync(phone);
    expect(await loadSyncConflicts(phone), hasLength(1));
    expect(await phone.storage.readText(path), 'open: 2');
  });

  for (final merge in [false, true]) {
    test('text dropped by ${merge ? 'a mix' : 'the other side'} is kept when '
        'the conflict waited through more syncs', () async {
      // 2026-12-24: the passes in between recorded this device's text as
      // synced, so settling took it for a copy the other device had.
      const path = 'notes/shared.typ';
      final root = await Directory.systemTemp.createTemp('p2p-waited-');
      addTearDown(() => deleteTempDir(root));
      final (:vaults, :configs) = await three(root);
      final [mac, _, phone] = vaults;
      await mac.saveNote(path, 'first text');
      await NextcloudSync(configs[0]).sync(phone);
      await mac.saveNote(path, 'the text of the Mac');
      await phone.saveNote(path, 'the text of the phone');
      for (var pass = 0; pass < 3; pass++) {
        await NextcloudSync(configs[0]).sync(phone);
      }
      await NextcloudSync(configs[0]).resolveConflict(
        phone,
        (await loadSyncConflicts(phone)).single,
        merge
            ? SyncConflictResolution.merge
            : SyncConflictResolution.keepRemote,
        mergedText: merge ? 'a mix' : null,
      );
      expect(
        await phone.storage.readText(path),
        merge ? 'a mix' : 'the text of the Mac',
      );
      expect([
        for (final version in await listSyncVersions(phone.storage))
          if (version.path == path)
            await phone.storage.readText(version.copyPath),
      ], contains('the text of the phone'));
    });
  }

  test('three different texts: a newer server copy does not replace the text '
      'of this device while a conflict with a device waits', () async {
    const path = 'notes/shared.typ';
    final root = await Directory.systemTemp.createTemp('p2p-three-');
    addTearDown(() => deleteTempDir(root));
    final (:vaults, :configs) = await three(root);
    final [mac, cloud, phone] = vaults;
    await cloud.saveNote(path, 'first text');
    await NextcloudSync(configs[1]).sync(phone);
    await NextcloudSync(configs[1]).sync(phone);
    await mac.saveNote(path, 'the text of the Mac');
    await phone.saveNote(path, 'the text of the phone');
    await NextcloudSync(configs[0]).sync(phone);
    expect(await loadSyncConflicts(phone), hasLength(1));
    await cloud.saveNote(path, 'the text of the server');
    await NextcloudSync(configs[1]).sync(phone);
    await cloud.saveNote(path, 'a newer text of the server');
    await NextcloudSync(configs[1]).sync(phone);
    expect(await phone.storage.readText(path), 'the text of the phone');
    expect(await loadSyncConflicts(phone), hasLength(1));

    // Settled with the device, it is still news for the server: ask there too.
    await NextcloudSync(configs[0]).resolveConflict(
      phone,
      (await loadSyncConflicts(phone)).single,
      SyncConflictResolution.keepLocal,
    );
    expect(await mac.storage.readText(path), 'the text of the phone');
    await NextcloudSync(configs[1]).sync(phone);
    expect(await phone.storage.readText(path), 'the text of the phone');
    expect(await cloud.storage.readText(path), 'a newer text of the server');
    expect((await loadSyncConflicts(phone)).single.peerId, isNull);
  });

  test('the record of a device knows which files it has had', () async {
    final root = await Directory.systemTemp.createTemp('p2p-known-');
    addTearDown(() => deleteTempDir(root));
    final (:vaults, :configs) = await three(root);
    final phone = vaults[2];
    await phone.saveNote('notes/a.typ', 'x');
    await NextcloudSync(configs[0]).sync(phone);
    await phone.storage.writeText('notes/old copy.typ', 'x');
    final known = await NextcloudSync(configs[0]).syncedTimes(phone);
    expect(known, contains('notes/a.typ'));
    expect(known, isNot(contains('notes/old copy.typ')));
  });

  test(
    'the peer DAV server hides internal paths and needs the password',
    () async {
      final root = await Directory.systemTemp.createTemp('p2p-dav-');
      addTearDown(() => deleteTempDir(root));
      final a = Vault(await Directory('${root.path}/a').create());
      await a.ensureCreated();
      await a.saveNote('notes/x.typ', 'x');
      await a.storage.writeText('.anthorum/secret.json', '{}');
      var notified = 0;
      final unpaired = <String>[];
      final server = VaultDavServer(
        storage: a.storage,
        password: 'secret',
        onNotify: () => notified++,
        onUnpair: unpaired.add,
      );
      final port = await server.start();
      addTearDown(server.close);
      final client = HttpClient();
      addTearDown(client.close);

      Future<int> call(
        String method,
        String path, {
        String password = 'secret',
      }) async {
        final request = await client.openUrl(
          method,
          Uri.parse('http://127.0.0.1:$port$path'),
        );
        request.headers.set(
          HttpHeaders.authorizationHeader,
          'Basic ${base64Encode(utf8.encode('peer:$password'))}',
        );
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      }

      const dav = VaultDavServer.rootPath;
      expect(await call('GET', '${dav}notes/x.typ'), 200);
      expect(await call('GET', '${dav}notes/x.typ', password: 'nope'), 401);
      expect(await call('GET', '$dav.tylog/secret.json'), 404);
      expect(await call('GET', '${dav}notes/../.anthorum/secret.json'), 404);
      expect(await call('PUT', '$dav.tylog/evil.json'), 403);
      expect(await call('DELETE', '$dav.tylog/secret.json'), 404);
      expect(await a.storage.exists('.anthorum/secret.json'), isTrue);
      expect(await call('POST', '/tylog-notify'), 204);
      expect(notified, 1);
      // Unpair names only the device whose credentials came with it.
      expect(await call('POST', '/tylog-unpair', password: 'nope'), 401);
      expect(unpaired, isEmpty);
      expect(await call('POST', '/tylog-unpair'), 204);
      expect(unpaired, ['peer']);
    },
  );

  test('a note whose saving was cut off is back in the list', () async {
    final root = await Directory.systemTemp.createTemp('p2p-dav-ro-');
    addTearDown(() => deleteTempDir(root));
    final a = Vault(await Directory('${root.path}/a').create());
    await a.ensureCreated();
    await a.saveNote('notes/x.typ', 'x');
    final server = VaultDavServer(
      storage: a.storage,
      authorize: (user, password) => password == 'secret',
    );
    final port = await server.start();
    addTearDown(server.close);
    final client = HttpClient();
    addTearDown(client.close);

    Future<int> call(String method, String path, String user) async {
      final request = await client.openUrl(
        method,
        Uri.parse('http://127.0.0.1:$port${VaultDavServer.rootPath}$path'),
      );
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Basic ${base64Encode(utf8.encode('$user:secret'))}',
      );
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    }

    expect(await call('GET', 'notes/x.typ', 'family'), 200);
    await a.storage.writeText('notes/.y.typ.tylog-1.tmp', 'y');
    expect(await call('PROPFIND', 'notes/', 'family'), 207);
    expect(await a.storage.readText('notes/y.typ'), 'y');
  });

  test('a peer and the server each keep their own pending writes', () async {
    final root = await Directory.systemTemp.createTemp('p2p-pending-');
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(await Directory('${root.path}/v').create());
    await vault.ensureCreated();
    await vault.saveNote('notes/early.typ', 'before the peer existed');
    // A peer first asked mid-run still sees writes from earlier in the run.
    expect(vault.pendingSyncWritesFor('peer-1'), contains('notes/early.typ'));
    vault.clearPendingSyncWrites(['notes/early.typ']);
    expect(vault.pendingSyncWrites, isNot(contains('notes/early.typ')));
    expect(vault.pendingSyncWritesFor('peer-1'), contains('notes/early.typ'));
    vault.clearPendingSyncWrites(['notes/early.typ'], remote: 'peer-1');
    expect(vault.pendingSyncWritesFor('peer-1'), isEmpty);
    await vault.saveNote('notes/late.typ', 'after');
    expect(vault.pendingSyncWrites, contains('notes/late.typ'));
    expect(vault.pendingSyncWritesFor('peer-1'), contains('notes/late.typ'));
    expect(vault.writeGeneration('notes/late.typ'), greaterThan(0));
  });

  test('paired peers survive a vaults.json round trip', () {
    final entry = VaultEntry(
      id: 'v1',
      name: 'Vault',
      path: '/tmp/v',
      peers: [
        PeerEntry(
          nodeId: 'node-a',
          name: 'Mac',
          pairedAt: DateTime.utc(2026, 11, 27),
          lastSyncAt: DateTime.utc(2026, 11, 27, 12),
          lastRoute: 'direct',
        ),
      ],
    );
    final back = VaultEntry.fromJson(entry.toJson());
    expect(back.peers.single.nodeId, 'node-a');
    expect(back.peers.single.name, 'Mac');
    expect(back.peers.single.lastRoute, 'direct');
    expect(back.peers.single.lastSyncAt, DateTime.utc(2026, 11, 27, 12));
    // A damaged entry un-pairs that device instead of failing the registry.
    final damaged = entry.toJson()
      ..['peers'] = [
        {'name': 'no id'},
        ...(entry.toJson()['peers'] as List),
      ];
    expect(VaultEntry.fromJson(damaged).peers.map((p) => p.nodeId), ['node-a']);
    expect(VaultEntry.fromJson({'id': 'v2', 'name': 'x'}).peers, isEmpty);
  });
}
