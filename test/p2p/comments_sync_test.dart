// The comments of a person who can comment travel by direct sync, whichever
// device leads; nothing else they change does.
import 'dart:io';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/reader_guard.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

const _page = 'notes/plan.typ';
const _comment = 'notes/reviews/from-ana.comments/plan.typ';
const _second = 'notes/reviews/from-ana.comments/route.typ';

void main() {
  late Directory root;
  late Vault marco, ana;
  var comments = true;
  var role = GroupRole.read;

  Future<Vault> phone(String me) async {
    final vault = Vault(
      await Directory('${root.path}/$me').create(recursive: true),
    );
    await vault.ensureCreated();
    GroupMember person(
      String id,
      GroupRole role,
      String node, {
      bool comments = false,
    }) => GroupMember(
      id: id,
      name: id,
      role: role,
      comments: comments,
      knowsRoles: true,
      devices: {groupDeviceId(node): 'Phone $node'},
    );
    await createGroupSpace(
      vault.storage,
      GroupSpace(
        id: 'trip',
        name: 'Trip',
        rolesAt: 5,
        members: [
          person('marco', GroupRole.owner, 'm'),
          person('ana', role, 'a', comments: comments),
        ],
      ),
    );
    await writeGroupMe(vault.storage, me);
    await settleGroupRoles(vault.storage);
    return vault;
  }

  /// [from] leads a sync with [to], whose server guards as the app's does.
  Future<Future<void> Function()> leads(Vault from, Vault to) async {
    final server = VaultDavServer(
      storage: to.storage,
      authorize: (_, password) => password == 'secret',
      mayWrite: (user, path) => peerMayChange(to.storage, user, path),
      mayPutPeople: (user, bytes) => mayPutPeople(to.storage, user, bytes),
    );
    final port = await server.start();
    addTearDown(server.close);
    final config = NextcloudConfig(
      serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
      username: from == ana ? 'a' : 'm',
      password: 'secret',
      kind: 'peer',
      peerId: from == ana ? 'm' : 'a',
    );
    return () => NextcloudSync(config).sync(from);
  }

  setUp(() async {
    comments = true;
    role = GroupRole.read;
    root = await Directory.systemTemp.createTemp('comments-sync-');
    addTearDown(() => deleteTempDir(root));
  });

  Future<void> pair() async {
    marco = await phone('marco');
    ana = await phone('ana');
    await marco.saveNote(_page, 'Leave at noon');
  }

  Future<String?> text(Vault vault, String path) async =>
      await vault.storage.exists(path)
      ? await vault.storage.readText(path)
      : null;

  for (final anaLeads in [true, false]) {
    group(anaLeads ? 'the commenter leads:' : 'the other leads:', () {
      late Future<void> Function() sync;

      Future<void> start() async {
        await pair();
        sync = anaLeads ? await leads(ana, marco) : await leads(marco, ana);
        await sync();
        await sync();
      }

      test('a comment arrives, changes and goes away', () async {
        await start();
        await ana.saveNote(_comment, 'At one?');
        await ana.saveNote(_second, 'By train?');
        await sync();
        expect(await text(marco, _comment), 'At one?');
        expect(await text(marco, _second), 'By train?');

        await ana.saveNote(_comment, 'At two?');
        await sync();
        expect(await text(marco, _comment), 'At two?');

        await ana.storage.delete(_comment);
        await sync();
        await sync();
        expect(await text(marco, _comment), isNull);
        expect(await text(ana, _comment), isNull);
        expect(await text(marco, _second), 'By train?');
        expect(await loadSyncConflicts(marco), isEmpty);
      });

      test('a page they changed, added or deleted does not', () async {
        await start();
        await ana.saveNote(_page, 'Leave at one');
        await ana.saveNote('notes/mine.typ', 'Mine');
        await sync();
        await sync();
        expect(await text(marco, _page), 'Leave at noon');
        expect(await text(marco, 'notes/mine.typ'), isNull);
        await ana.storage.delete(_page);
        await sync();
        expect(await text(marco, _page), 'Leave at noon');
      });

      test("not another person's folder and not a subfolder", () async {
        await start();
        const others = 'notes/reviews/from-marco.comments/plan.typ';
        const nested = 'notes/reviews/from-ana.comments/old/plan.typ';
        const other = 'notes/reviews/from-ana.comments/plan.txt';
        for (final path in [others, nested, other]) {
          await ana.storage.createDirectory(
            path.substring(0, path.lastIndexOf('/')),
          );
          await ana.storage.writeText(path, 'Not mine to add');
        }
        await sync();
        await sync();
        for (final path in [others, nested, other]) {
          expect(await text(marco, path), isNull, reason: path);
        }
      });

      test('a page renamed into the comment folder stays a page', () async {
        await start();
        await ana.storage.createDirectory('notes/reviews/from-ana.comments');
        await ana.storage.writeText(_comment, 'Leave at noon');
        await ana.storage.delete(_page);
        await sync();
        await sync();
        expect(await text(marco, _page), 'Leave at noon');
      });

      test('what the editor changes still arrives', () async {
        await start();
        await marco.saveNote(_page, 'Leave at ten');
        await marco.saveNote('notes/new.typ', 'Bring a coat');
        await sync();
        expect(await text(ana, _page), 'Leave at ten');
        expect(await text(ana, 'notes/new.typ'), 'Bring a coat');
      });

      test('a plain reader gets nothing through', () async {
        comments = false;
        await start();
        await ana.saveNote(_comment, 'At one?');
        await sync();
        await sync();
        expect(await text(marco, _comment), isNull);
      });

      test('an editor gets everything through', () async {
        comments = false;
        role = GroupRole.edit;
        await start();
        await ana.saveNote(_page, 'Leave at one');
        await ana.saveNote('notes/mine.typ', 'Mine');
        await sync();
        expect(await text(marco, _page), 'Leave at one');
        expect(await text(marco, 'notes/mine.typ'), 'Mine');
      });
    });
  }

  test('a move is taken only within their own comment folder', () async {
    await pair();
    await marco.saveNote(_comment, 'At one?');
    Future<bool> may(String path) => peerMayChange(marco.storage, 'a', path);
    final server = VaultDavServer(
      storage: marco.storage,
      password: 'secret',
      mayWrite: (_, path) => may(path),
    );
    final port = await server.start();
    addTearDown(server.close);
    final client = HttpClient();
    addTearDown(client.close);
    Future<int> move(String from, String to) async {
      Uri at(String path) =>
          Uri.parse('http://127.0.0.1:$port${VaultDavServer.rootPath}$path');
      final request = await client.openUrl('MOVE', at(from));
      request.headers
        ..set('Authorization', 'Basic YTpzZWNyZXQ=') // a:secret
        ..set('Destination', at(to).toString());
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    }

    const refused = VaultDavServer.refusedStatus;
    expect(await move(_page, _second), refused);
    expect(await move(_comment, 'notes/moved.typ'), refused);
    expect(await text(marco, _page), 'Leave at noon');
    expect(await move(_comment, _second), HttpStatus.created);
    expect(await text(marco, _second), 'At one?');
  });
}
