// This device leads the sync with one whose person only reads, with a changed
// app: what that one says about the people counts no more than when it sends it.
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/reader_guard.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

const _note = 'notes/plan.typ';

void main() {
  late Vault teo, ana;
  late NextcloudConfig config;

  GroupMember person(String id, GroupRole role, List<String> nodes) =>
      GroupMember(
        id: id,
        name: id,
        role: role,
        knowsRoles: true,
        devices: {for (final node in nodes) groupDeviceId(node): 'Phone $node'},
      );

  setUp(() async {
    final root = await Directory.systemTemp.createTemp('readers-people-');
    addTearDown(() => deleteTempDir(root));
    Future<Vault> phone(String me) async {
      final vault = Vault(await Directory('${root.path}/$me').create());
      await vault.ensureCreated();
      await createGroupSpace(
        vault.storage,
        GroupSpace(
          id: 'trip',
          name: 'Trip',
          rolesAt: 5,
          members: [
            person('teo', GroupRole.owner, ['a']),
            person('ana', GroupRole.read, ['b']),
            person('rui', GroupRole.edit, ['d']),
          ],
        ),
      );
      await writeGroupMe(vault.storage, me);
      await settleGroupRoles(vault.storage);
      return vault;
    }

    teo = await phone('teo');
    ana = await phone('ana');
    await teo.saveNote(_note, 'Leave at noon');
    // Her device refuses nothing and checks nothing.
    final server = VaultDavServer(storage: ana.storage, password: 'secret');
    final port = await server.start();
    addTearDown(server.close);
    config = NextcloudConfig(
      serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
      username: 'a',
      password: 'secret',
      kind: 'peer',
      peerId: 'b',
    );
  });

  Future<void> sync() => NextcloudSync(config).sync(teo);

  Future<void> change(void Function(Map<String, Object?> list) change) async {
    final list =
        jsonDecode(await ana.storage.readText(groupSpacePath))
            as Map<String, Object?>;
    change(list);
    await ana.storage.writeText(groupSpacePath, jsonEncode(list));
  }

  Map<String, Object?> member(Map<String, Object?> list, int at) =>
      (list['members']! as List<Object?>)[at]! as Map<String, Object?>;

  /// Ana still only reads at Teo's, and what she writes does not arrive.
  Future<void> stillReads() async {
    await ana.storage.writeText(_note, 'Mine ${DateTime.now()}');
    await sync();
    await sync();
    final space = (await readGroupSpace(teo.storage))!;
    expect(space.ownerId, 'teo');
    expect(space.readsOnly('ana'), isTrue);
    expect(space.readsOnly('rui'), isFalse);
    expect(space.personOf(groupDeviceId('b'))!.id, 'ana');
    expect(space.members, hasLength(3));
    expect(space.member('teo')!.devices, hasLength(1));
    expect(space.people, hasLength(3));
    expect(space.ended, isFalse);
    expect(space.toJson().keys, ['schema', 'id', 'name', 'rolesAt', 'members']);
    expect(space.name, 'Trip');
    expect(space.member('teo')!.name, 'teo');
    expect(space.member('teo')!.transports, ['file']);
    expect(space.member('teo')!.devices.values, ['Phone a']);
    expect(await teo.storage.readText(_note), 'Leave at noon');
    expect(await loadSyncConflicts(teo), isEmpty);
  }

  final renames = <String, void Function(Map<String, Object?>)>{
    'the name of the owner': (l) => member(l, 0)['name'] = 'Eve',
    'the name of the vault': (l) => l['name'] = 'Not a trip',
    'a field of a newer app': (l) => l['color'] = 'red',
    'how to reach the owner': (l) => member(l, 0)['transports'] = ['github'],
    'the name of a device': (l) =>
        (member(l, 0)['devices']! as Map<String, Object?>)[groupDeviceId('a')] =
            'Eve',
  };
  final tries = <String, void Function(Map<String, Object?>)>{
    'its own role': (l) => member(l, 1)['role'] = 'edit',
    'its own role, as newer': (l) {
      member(l, 1)['role'] = 'edit';
      l['rolesAt'] = 9000000000000;
    },
    'its device to an editor': (l) {
      final devices = member(l, 1)['devices']! as Map<String, Object?>;
      (member(l, 2)['devices']! as Map<String, Object?>).addAll(devices);
      devices.clear();
    },
    'the roles off, with a person of an old app': (l) =>
        (l['members']! as List<Object?>).add({'id': 'eve', 'name': 'Eve'}),
    'a new person who may edit': (l) => (l['members']! as List<Object?>).add(
      person('eve', GroupRole.edit, ['e']).toJson(),
    ),
    'one more device of the owner': (l) =>
        (member(l, 0)['devices']! as Map<String, Object?>)[groupDeviceId('e')] =
            'Tablet',
    'that the owner left': (l) => member(l, 0)['leftAt'] = 9000000000000,
    'the end for everyone': (l) => l['endedAt'] = 9000000000000,
    'no list at all': (l) => l.clear(),
    ...renames,
  };
  for (final MapEntry(key: what, value: how) in tries.entries) {
    test('a changed list is not fetched: $what', () async {
      // At the first sync, and once both held the same.
      await change(how);
      await stillReads();
      await ana.storage.writeText(
        groupSpacePath,
        await teo.storage.readText(groupSpacePath),
      );
      await sync();
      await change(how);
      await stillReads();
      // Also when the list here changed meanwhile.
      await setGroupRole(
        teo.storage,
        'rui',
        GroupRole.read,
        now: DateTime.now(),
      );
      await setGroupRole(
        teo.storage,
        'rui',
        GroupRole.edit,
        now: DateTime.now(),
      );
      await change(how);
      await stillReads();
    });
  }

  test('its deleted list deletes none here and comes back there', () async {
    await sync();
    await sync();
    await ana.storage.delete(groupSpacePath);
    await stillReads();
    expect((await readGroupSpace(ana.storage))!.readsOnly('ana'), isTrue);
  });

  for (final broken in [false, true]) {
    test('a list ${broken ? 'that broke' : 'gone'} here gives no rights, and '
        'comes back as it was', () async {
      await sync();
      await sync();
      final theirs = await ana.storage.readText(groupSpacePath);
      broken
          ? await teo.storage.writeText(groupSpacePath, '{"schema"')
          : await teo.storage.delete(groupSpacePath);
      expect(await groupSideOf(teo.storage, 'b'), GroupSide.theirsReads);
      await change((l) {
        member(l, 1)['role'] = 'edit';
        l['rolesAt'] = 9000000000000;
      });
      await ana.storage.writeText(_note, 'Mine');
      await sync();
      expect(await readGroupSpace(teo.storage), isNull);
      expect(await teo.storage.readText(_note), 'Leave at noon');

      await ana.storage.writeText(groupSpacePath, theirs);
      await stillReads();
    });
  }

  /// The same pair with Ana's device in the lead.
  Future<Future<void> Function()> anaLeads() async {
    final server = VaultDavServer(
      storage: teo.storage,
      authorize: (_, password) => password == 'secret',
      mayWrite: (user, _) async => !await peerOnlyReads(teo.storage, user),
      mayPutPeople: (user, bytes) => mayPutPeople(teo.storage, user, bytes),
    );
    final port = await server.start();
    addTearDown(server.close);
    final back = NextcloudConfig(
      serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
      username: 'b',
      password: 'secret',
      kind: 'peer',
      peerId: 'a',
    );
    return () => NextcloudSync(back).sync(ana);
  }

  for (final MapEntry(key: what, value: how) in renames.entries) {
    test('a changed list that is sent changes nothing: $what', () async {
      final run = await anaLeads();
      await run();
      final before = (await readGroupSpace(teo.storage))!.toJson();
      await change(how);
      await run();
      await run();
      expect((await readGroupSpace(teo.storage))!.toJson(), before);
    });
  }

  for (final readerLeads in [false, true]) {
    test("a reader's own news arrives at an editor who is behind, the owner's "
        'waits (${readerLeads ? 'reader' : 'editor'} leads)', () async {
      final run = readerLeads ? await anaLeads() : sync;
      await run();
      await run();
      // Rui's phone here; Ana met the owner first.
      await writeGroupMe(teo.storage, 'rui');
      await change((l) {
        l['rolesAt'] = 9;
        (l['members']! as List<Object?>).add(
          person('eve', GroupRole.edit, ['e']).toJson(),
        );
        (member(l, 0)['devices']! as Map<String, Object?>)[groupDeviceId('f')] =
            'Tablet';
      });
      await settleGroupRoles(
        ana.storage,
        device: (id: groupDeviceId('c'), name: 'Her tablet'),
      );
      await markGroupLeft(ana.storage, 'ana', now: DateTime.now());
      await run();
      await run();

      final here = (await readGroupSpace(teo.storage))!;
      expect(here.member('ana')!.left, isTrue);
      expect(here.member('ana')!.devices.values, contains('Her tablet'));
      expect(here.member('eve'), isNull);
      expect(here.member('teo')!.devices, hasLength(1));
      expect(here.rolesAt, 5);
      // Nothing is lost there, and it settles.
      final there = await ana.storage.readText(groupSpacePath);
      final space = (await readGroupSpace(ana.storage))!;
      expect(space.member('eve'), isNotNull);
      expect(space.member('teo')!.devices, hasLength(2));
      expect(space.member('ana')!.left, isTrue);
      await run();
      expect(await ana.storage.readText(groupSpacePath), there);
      expect((await readGroupSpace(teo.storage))!.toJson(), here.toJson());

      // The owner's news comes from the owner, and both agree.
      final all = mergeGroupRecords(
        await teo.storage.readBytes(groupSpacePath),
        utf8.encode(there),
      )!;
      await teo.storage.writeBytes(groupSpacePath, all);
      await run();
      await run();
      expect(
        (await readGroupSpace(teo.storage))!.toJson(),
        (await readGroupSpace(ana.storage))!.toJson(),
      );
      expect(await loadSyncConflicts(teo), isEmpty);
      expect(await loadSyncConflicts(ana), isEmpty);
    });
  }

  test("a reader's older list does not bring them back", () async {
    await sync();
    final old = await ana.storage.readText(groupSpacePath);
    await markGroupLeft(ana.storage, 'ana', now: DateTime.now());
    await sync();
    await ana.storage.writeText(groupSpacePath, old);
    await sync();
    for (final vault in [teo, ana]) {
      expect(
        (await readGroupSpace(vault.storage))!.member('ana')!.left,
        isTrue,
      );
    }
  });

  for (final readerLeads in [false, true]) {
    test(
      'an honest reader who knows of the end first loses nothing and goes on '
      '(${readerLeads ? 'reader' : 'owner'} leads)',
      () async {
        final run = readerLeads ? await anaLeads() : sync;
        Future<GroupSpace> list(Vault vault) async =>
            (await readGroupSpace(vault.storage))!;
        await run();
        // Rui's phone here; the owner's other device told Ana of the end.
        await writeGroupMe(teo.storage, 'rui');
        const ended = 9000000000000;
        await change((l) => l['endedAt'] = ended);
        await settleGroupRoles(ana.storage);
        await teo.saveNote('notes/new.typ', 'Bring a coat');
        await run();
        await run();
        expect((await list(teo)).ended, isFalse);
        expect((await list(ana)).ended, isTrue);
        expect(await ana.storage.readText('notes/new.typ'), 'Bring a coat');

        // News of this side still gets there.
        await settleGroupRoles(
          teo.storage,
          device: (id: groupDeviceId('e'), name: 'Tablet'),
        );
        await run();
        await run();
        expect((await list(ana)).member('rui')!.devices, hasLength(2));
        expect((await list(ana)).endedAt, ended);
        expect((await list(teo)).ended, isFalse);
        final settled = await ana.storage.readText(groupSpacePath);
        await run();
        expect(await ana.storage.readText(groupSpacePath), settled);

        // Once the end is known here too, both agree and her own news arrives.
        final json = (await list(teo)).toJson();
        await teo.storage.writeText(
          groupSpacePath,
          jsonEncode({...json, 'endedAt': ended}),
        );
        await markGroupLeft(ana.storage, 'ana', now: DateTime.now());
        await run();
        await run();
        expect((await list(teo)).toJson(), (await list(ana)).toJson());
        expect((await list(teo)).member('ana')!.left, isTrue);
        expect(await loadSyncConflicts(teo), isEmpty);
        expect(await loadSyncConflicts(ana), isEmpty);
      },
    );
  }

  test('news of an honest reader arrives, also beside news here', () async {
    await sync();
    await settleGroupRoles(
      ana.storage,
      device: (id: groupDeviceId('c'), name: 'Tablet'),
    );
    await sync();
    expect(
      (await readGroupSpace(teo.storage))!.member('ana')!.devices.values,
      contains('Tablet'),
    );

    await setGroupRole(teo.storage, 'rui', GroupRole.read, now: DateTime.now());
    await markGroupLeft(ana.storage, 'ana', now: DateTime.now());
    await sync();
    for (final vault in [teo, ana]) {
      final space = (await readGroupSpace(vault.storage))!;
      expect(space.member('ana')!.left, isTrue);
      expect(space.readsOnly('rui'), isTrue);
    }

    // The owner ends it for everyone.
    await endGroupSpace(teo.storage, now: DateTime.now());
    await sync();
    expect((await readGroupSpace(ana.storage))!.ended, isTrue);
  });
}
