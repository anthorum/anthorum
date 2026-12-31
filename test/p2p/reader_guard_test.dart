// A paired device whose person only reads, with a changed app: what it asks of
// this one by hand is refused.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/live/live_link.dart';
import 'package:anthorum/p2p/p2p_node.dart';
import 'package:anthorum/p2p/p2p_service.dart';
import 'package:anthorum/p2p/partial_files.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/http_limits.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

/// The node without its native part; this device is 'a'.
class _Node implements P2pNode {
  @override
  String? unavailable;

  @override
  Future<String?> attach(P2pVaultHost host) async => 'a';

  @override
  Future<void> detach(P2pVaultHost host) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _note = 'notes/plan.typ';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Vault vault;
  late P2pService service;
  late HttpServer front;
  late HttpClient client;

  GroupMember person(String id, GroupRole role, List<String> nodes) =>
      GroupMember(
        id: id,
        name: id,
        role: role,
        knowsRoles: true,
        devices: {for (final node in nodes) groupDeviceId(node): 'Phone $node'},
      );

  /// Teo (this device), Ana who reads on 'b' and 'c', and Rui who edits on 'd'.
  final trip = GroupSpace(
    id: 'trip',
    name: 'Trip',
    rolesAt: 5,
    members: [
      person('teo', GroupRole.owner, ['a']),
      person('ana', GroupRole.read, ['b', 'c']),
      person('rui', GroupRole.edit, ['d']),
    ],
  );

  setUp(() async {
    HttpOverrides.global = null;
    FlutterSecureStorage.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('reader-guard-');
    addTearDown(() => deleteTempDir(root));
    final folder = PartialFiles.folder;
    PartialFiles.folder = () async => Directory('${root.path}/partial');
    addTearDown(() => PartialFiles.folder = folder);
    vault = Vault(await Directory('${root.path}/v').create());
    await vault.ensureCreated();
    await createGroupSpace(vault.storage, trip);
    await writeGroupMe(vault.storage, 'teo');
    await settleGroupRoles(vault.storage);
    await vault.saveNote(_note, 'Leave at noon');
    var peers = [
      for (final id in ['b', 'c', 'd'])
        PeerEntry(nodeId: id, name: id, pairedAt: DateTime.utc(2026)),
    ];
    for (final peer in peers) {
      await P2pService.saveSecret('v1', peer.nodeId, 'secret');
    }
    service = P2pService(
      vaultId: 'v1',
      vault: vault,
      peers: () => peers,
      savePeers: (next) async => peers = next,
      syncPeer: (_) async => true,
      node: _Node(),
    )..liveOn = true;
    await service.start();
    addTearDown(service.stop);
    front = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    front.listen((request) => unawaited(service.davServer!.handle(request)));
    client = HttpClient();
    addTearDown(() async {
      client.close(force: true);
      await front.close(force: true);
    });
  });

  Future<int> ask(
    String method,
    String path, {
    String from = 'b',
    String body = '',
    Map<String, String> headers = const {},
  }) async {
    final request = await client.openUrl(
      method,
      Uri.parse('http://127.0.0.1:${front.port}$path'),
    );
    request.headers.set(
      HttpHeaders.authorizationHeader,
      basicAuth(from, 'secret'),
    );
    headers.forEach(request.headers.set);
    request.write(body);
    final response = await request.close();
    await response.drain<void>();
    return response.statusCode;
  }

  const root = VaultDavServer.rootPath;
  const people = '$root$groupSpacePath';
  const refused = VaultDavServer.refusedStatus;

  Future<int> putPeople(Map<String, Object?> list, {String from = 'b'}) =>
      ask('PUT', people, from: from, body: jsonEncode(list));

  Future<int> putNote({String from = 'b'}) =>
      ask('PUT', '$root$_note', from: from, body: 'Mine');

  /// The list as JSON of its own, for a test to change.
  Map<String, Object?> list() =>
      jsonDecode(jsonEncode(trip.toJson())) as Map<String, Object?>;
  List<Object?> members(Map<String, Object?> list) =>
      list['members']! as List<Object?>;
  Map<String, Object?> member(Map<String, Object?> list, int at) =>
      members(list)[at]! as Map<String, Object?>;

  test('it can not take the list of people away', () async {
    expect(await ask('DELETE', people), refused);
    for (final (from, to) in [
      (people, '${root}notes/list.json'),
      ('$root$_note', people),
    ]) {
      expect(
        await ask(
          'MOVE',
          from,
          headers: {'Destination': 'http://127.0.0.1:${front.port}$to'},
        ),
        refused,
      );
    }
    expect(await ask('MKCOL', people), refused);
    expect(await vault.storage.exists(groupSpacePath), isTrue);
    expect(await putNote(), refused);
    expect(await vault.storage.readText(_note), 'Leave at noon');
  });

  final tries = <String, void Function(Map<String, Object?>)>{
    'its own role': (l) => member(l, 1)['role'] = 'edit',
    'its own role, as newer': (l) {
      member(l, 1)['role'] = 'edit';
      l['rolesAt'] = 9000000000000;
    },
    'only the time': (l) => l['rolesAt'] = 9000000000000,
    'the owner': (l) => members(l).insert(0, {
      ...person('eve', GroupRole.owner, ['e']).toJson(),
    }),
    'another space': (l) => l['id'] = 'other',
    'itself away': (l) => members(l).removeAt(1),
    'its device away': (l) => member(l, 1)['devices'] = {},
    'its device to an editor': (l) {
      final devices = member(l, 1)['devices']! as Map<String, Object?>;
      (member(l, 2)['devices']! as Map<String, Object?>)[groupDeviceId('b')] =
          devices.remove(groupDeviceId('b'));
    },
    'its other device to a new person': (l) =>
        members(l).insert(0, person('eve', GroupRole.edit, ['c']).toJson()),
    'the roles off, with a person of an old app': (l) =>
        members(l).add({'id': 'eve', 'name': 'Eve'}),
    'a new person who may edit': (l) =>
        members(l).add(person('eve', GroupRole.edit, ['e']).toJson()),
    'a new person who only reads': (l) =>
        members(l).add(person('eve', GroupRole.read, ['e']).toJson()),
    for (final (at, who) in [(0, 'the owner'), (2, 'an editor')]) ...{
      'one more device of $who': (l) =>
          (member(l, at)['devices']! as Map<String, Object?>)[groupDeviceId(
                'e',
              )] =
              'Tablet',
      'that $who left': (l) => member(l, at)['leftAt'] = 9,
      'that $who came back': (l) => member(l, at)['backAt'] = 9,
    },
    'the end for everyone': (l) => l['endedAt'] = 9000000000000,
    "an editor's device also to itself": (l) {
      members(l).insert(0, members(l).removeAt(1));
      (member(l, 0)['devices']! as Map<String, Object?>)[groupDeviceId('d')] =
          'Phone';
    },
    'no list at all': (l) => l.clear(),
  };
  for (final MapEntry(key: what, value: change) in tries.entries) {
    test('it can not change the list: $what', () async {
      final before = await vault.storage.readText(groupSpacePath);
      final next = list();
      change(next);
      expect(await putPeople(next), refused);
      expect(await vault.storage.readText(groupSpacePath), before);
      expect(await putNote(), refused);
      expect(await putNote(from: 'c'), refused);
    });
  }

  test('nor with a file sent ahead in parts', () async {
    final next = list();
    member(next, 1)['role'] = 'edit';
    final body = jsonEncode(next);
    final hash = sha256.convert(utf8.encode(body)).toString();
    expect(
      await ask(
        'PUT',
        '${VaultDavServer.uploadPath}$hash',
        body: body,
        headers: {VaultDavServer.uploadLengthHeader: '0'},
      ),
      HttpStatus.noContent,
    );
    expect(
      await ask('PUT', people, headers: {VaultDavServer.uploadHeader: hash}),
      refused,
    );
  });

  test('its news about its own person is taken', () async {
    final next = list();
    (member(next, 1)['devices']! as Map<String, Object?>)[groupDeviceId('e')] =
        'Tablet';
    member(next, 1)['leftAt'] = 9;
    expect(await putPeople(next), HttpStatus.noContent);
    final space = (await readGroupSpace(vault.storage))!;
    expect(space.member('ana')!.devices, hasLength(3));
    expect(space.member('ana')!.left, isTrue);
    expect(await putNote(), refused);
  });

  test('who may edit still brings the roles', () async {
    final next = list();
    member(next, 1).remove('role');
    next['rolesAt'] = 6;
    expect(await putPeople(next, from: 'd'), HttpStatus.noContent);
    expect(await putNote(), HttpStatus.noContent);
  });

  test('a list that is gone gives nobody more rights', () async {
    await vault.storage.delete(groupSpacePath);
    expect(await putNote(), refused);
    final next = list();
    member(next, 1)['role'] = 'edit';
    expect(await putPeople(next), refused);
    expect(await putNote(from: 'd'), HttpStatus.noContent);
    // The list as it was may come back from anyone.
    expect(await putPeople(list()), HttpStatus.created);

    // A vault that never was shared has no such memory.
    await vault.storage.delete(groupSpacePath);
    await vault.storage.delete(groupRolesPath);
    expect(await putNote(), HttpStatus.noContent);
  });

  test('two people who both only read change nothing of each other', () async {
    await writeGroupMe(vault.storage, 'rui');
    await setGroupRoleBy('teo', vault, 'rui', GroupRole.read);
    expect(await putNote(), refused);
    // The other device of the same person does.
    await writeGroupMe(vault.storage, 'ana');
    expect(await putNote(), HttpStatus.noContent);
  });

  group('typing together', () {
    LiveMessage update(int byte) => LiveMessage(
      kind: 'update',
      note: _note,
      bytes: Uint8List.fromList([byte]),
    );

    Future<WebSocket> connect(String from) async {
      final socket = await WebSocket.connect(
        'ws://127.0.0.1:${front.port}${VaultDavServer.livePath}',
        headers: {HttpHeaders.authorizationHeader: basicAuth(from, 'secret')},
      );
      addTearDown(socket.close);
      return socket;
    }

    Future<void> until(bool Function() ready) async {
      for (var i = 0; i < 200 && !ready(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(ready(), isTrue);
    }

    test('what it types does not arrive, and it still gets the rest', () async {
      final taken = <(String, String, int?)>[];
      service.live.messages.listen(
        (m) => taken.add((m.$1, m.$2.kind, m.$2.bytes?.single)),
      );
      final got = <Object?>[];
      final ana = await connect('b'), rui = await connect('d');
      ana.listen(got.add);
      await until(() => service.live.connected.length == 2);
      const caret = LiveMessage(kind: 'caret', note: _note, data: {});
      ana
        ..add(update(1).toBytes())
        ..add(caret.toBytes());
      rui
        ..add(update(2).toBytes())
        ..add(update(3).toBytes())
        ..add(caret.toBytes());
      await until(() => taken.where((m) => m.$2 == 'caret').length == 2);
      expect(taken.where((m) => m.$1 == 'b'), [('b', 'caret', null)]);
      expect(taken.where((m) => m.$1 == 'd'), [
        ('d', 'update', 2),
        ('d', 'update', 3),
        ('d', 'caret', null),
      ]);
      service.live.send(update(4));
      await until(() => got.isNotEmpty);

      // The owner lets the other one only read: the next change counts no more.
      await setGroupRole(
        vault.storage,
        'rui',
        GroupRole.read,
        now: DateTime.now(),
      );
      taken.clear();
      rui
        ..add(update(5).toBytes())
        ..add(caret.toBytes());
      await until(() => taken.isNotEmpty);
      expect(taken, [('d', 'caret', null)]);

      // May edit again: a new connection starts from texts that are the same.
      await setGroupRole(
        vault.storage,
        'rui',
        GroupRole.edit,
        now: DateTime.now(),
      );
      rui.listen((_) {});
      rui.add(update(6).toBytes());
      await until(() => !service.live.connected.contains('d'));
      expect(taken, hasLength(1));
      expect(service.live.connected, {'b'});
    });
  });
}

/// The owner [owner] gives [id] a role, in a vault that is another person's.
Future<void> setGroupRoleBy(
  String owner,
  Vault vault,
  String id,
  GroupRole role,
) async {
  final me = (await readGroupMe(vault.storage))!;
  await writeGroupMe(vault.storage, owner);
  await setGroupRole(vault.storage, id, role, now: DateTime.now());
  await writeGroupMe(vault.storage, me);
}
