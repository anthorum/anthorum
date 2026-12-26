import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/p2p/live_share.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/share_spaces.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_core/anthorum_core.dart';

// Invented people only: no real family data in the repository.
String _person(String id, String title, {String props = ''}) =>
    '''#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "$id",
  title: "$title",
  kind: "person",
  date: none,
  tags: ("family-tree", ),
  aliases: (),
  project: none,
  properties: ($props),
)
Met #tylog.ref-note("diary-1")[a private diary].
''';

Future<Directory> _dir(String name) async {
  final dir = await Directory.systemTemp.createTemp(name);
  addTearDown(() => dir.delete(recursive: true));
  return dir;
}

Future<void> _write(Directory root, String path, String content) async {
  final file = File('${root.path}/$path');
  await file.parent.create(recursive: true);
  await file.writeAsString(content);
}

Future<(LocalVaultStorage, VaultIndex)> _vault() async {
  final root = await _dir('share-app-src-');
  await _write(root, '.anthorum/settings.json', '{"version": 1}');
  await _write(
    root,
    'notes/records/person/family-a.typ',
    _person('family-a', 'Person A', props: '"born": "1931", "died": "2001",'),
  );
  await _write(
    root,
    'notes/records/person/family-b.typ',
    _person('family-b', 'Person B', props: '"born": "1990-05-06",'),
  );
  final storage = LocalVaultStorage(root);
  return (storage, await scanVaultStorage(storage));
}

void main() {
  test('newShareRecord makes a safe id and the family preset', () {
    final record = newShareRecord(
      name: 'Family tree!',
      tags: const ['family-tree'],
      family: true,
    );
    expect(record.id, 'family-tree');
    expect(record.boards, ['family']);
    expect(record.password, isTrue);
    expect(
      newShareRecord(name: '***', tags: const []).id,
      startsWith('share-'),
    );
  });

  test('preview counts notes and names what the filters change', () async {
    final (storage, index) = await _vault();
    final preview = await previewShare(
      storage,
      index,
      newShareRecord(
        name: 'Family',
        tags: const ['family-tree'],
      ).copyWith(living: 'limited', password: false),
    );
    expect(preview.contents, '2 notes');
    expect(
      preview.changes,
      contains('2 links to notes outside the share become plain text'),
    );
    expect(
      preview.changes,
      contains('1 living person shows name and birth year only'),
    );
    expect(preview.warnings, [
      shareWarningText(ShareWarning.personNotesWithoutPassword),
    ]);
  });

  test('opening a share creates a space, a newer one updates it', () async {
    final (storage, index) = await _vault();
    final support = await _dir('share-app-support-');
    final registry = VaultRegistry(File('${support.path}/vaults.json'), [], '');
    var record = newShareRecord(
      name: 'Family',
      tags: const ['family-tree'],
      password: false,
    ).copyWith(from: 'Ana');

    final first = await buildShareFile(
      storage,
      index,
      record,
      now: DateTime.utc(2026, 12, 15),
    );
    expect(first.passphrase, isNull);
    final opened = await openSharedPackage(
      registry,
      await readShareFile(first.bytes),
      supportDirectory: support,
    );
    expect(registry.entries, hasLength(1));
    final spaces = await sharedSpaces(registry.entries);
    expect(
      sharedSpaceSubtitle(spaces[opened.entry.id]!),
      'Shared by Ana · read-only · version 1',
    );

    record = (await listShareRecords(storage)).single;
    expect(record.version, 1);
    final second = await buildShareFile(
      storage,
      index,
      record,
      now: DateTime.utc(2026, 12, 16),
    );
    final again = await openSharedPackage(
      registry,
      await readShareFile(second.bytes),
      supportDirectory: support,
    );
    expect(again.entry.id, opened.entry.id);
    expect(registry.entries, hasLength(1));

    // The same version again is refused and the space stays.
    await expectLater(
      openSharedPackage(
        registry,
        await readShareFile(second.bytes),
        supportDirectory: support,
      ),
      throwsStateError,
    );
    expect(registry.entries, hasLength(1));
  });

  test('a locked file needs the passphrase it was built with', () async {
    final (storage, index) = await _vault();
    final file = await buildShareFile(
      storage,
      index,
      newShareRecord(name: 'Family', tags: const ['family-tree']),
    );
    expect(file.passphrase, isNotNull);
    await expectLater(readShareFile(file.bytes), throwsA(isA<AgeNoMatch>()));
    final contents = await readShareFile(
      file.bytes,
      passphrase: file.passphrase,
    );
    expect(contents.files.keys.where((p) => p.endsWith('.typ')), hasLength(2));
  });

  test('a renamed share file is still recognised', () async {
    final (storage, index) = await _vault();
    final file = await buildShareFile(
      storage,
      index,
      newShareRecord(
        name: 'Family',
        tags: const ['family-tree'],
        password: false,
      ),
    );
    expect(mightBeShareFile('Family.anthorumshare', null), isTrue);
    expect(mightBeShareFile('Old.TYLOGSHARE', null), isTrue);
    expect(mightBeShareFile('file-123', 'application/octet-stream'), isTrue);
    expect(mightBeShareFile('photo.jpg', 'image/jpeg'), isFalse);
    expect(looksLikeShareFile('file-123', file.bytes), isTrue);
    expect(
      looksLikeShareFile('notes.zip', Uint8List.fromList([0x50, 0x4b, 3, 4])),
      isFalse,
    );
    expect(
      looksLikeShareFile('x.bin', Uint8List.fromList(utf8.encode('hello'))),
      isFalse,
    );
  });

  test(
    'a live recipient fetches newer versions and reaches nothing else',
    () async {
      final (storage, index) = await _vault();
      final support = await _dir('share-live-support-');
      final registry = VaultRegistry(
        File('${support.path}/vaults.json'),
        [],
        '',
      );
      final record = newShareRecord(
        name: 'Family',
        tags: const ['family-tree'],
        password: false,
      );
      final first = await buildShareFile(
        storage,
        index,
        record,
        now: DateTime.utc(2026, 12, 15),
      );
      final opened = await openSharedPackage(
        registry,
        await readShareFile(first.bytes),
        supportDirectory: support,
      );

      final server = VaultDavServer(
        storage: storage,
        authorize: (user, password) => password == 'secret',
        shareAccess: (user) => user == 'family' ? {'family'} : null,
        sharePackage: (id) async {
          final package = await currentLivePackage(
            storage,
            await scanVaultStorage(storage),
            id,
          );
          return package == null
              ? null
              : (version: package.version, bytes: package.bytes);
        },
      );
      final port = await server.start();
      addTearDown(server.close);
      final base = 'http://127.0.0.1:$port';

      Future<LiveShareFetch> fetch({String password = 'secret'}) =>
          fetchLiveShare(
            space: opened.entry.storage,
            baseUrl: base,
            user: 'family',
            password: password,
          );

      expect((await fetch()).status, LiveShareStatus.upToDate);
      expect(
        (await fetch(password: 'nope')).status,
        LiveShareStatus.unavailable,
      );

      await storage.writeText(
        'notes/records/person/family-c.typ',
        _person('family-c', 'Person C', props: '"died": "2000",'),
      );
      // No build by hand: the owner's device rebuilds when the notes changed.
      final update = await fetch();
      expect(update.status, LiveShareStatus.updated);
      expect(update.version, 2);
      expect(
        await opened.entry.storage.exists('notes/records/person/family-c.typ'),
        isTrue,
      );
      expect((await fetch()).status, LiveShareStatus.upToDate);

      // The recipient reaches neither the vault nor another share.
      final client = HttpClient();
      addTearDown(client.close);
      Future<int> call(String method, String path) async {
        final request = await client.openUrl(method, Uri.parse('$base$path'));
        request.headers.set(
          HttpHeaders.authorizationHeader,
          'Basic ${base64Encode(utf8.encode('family:secret'))}',
        );
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      }

      final dav = VaultDavServer.rootPath;
      expect(await call('GET', '${dav}notes/diary-1.typ'), 403);
      expect(await call('PROPFIND', dav), 403);
      expect(await call('POST', '/tylog-notify'), 403);
      expect(await call('GET', '${VaultDavServer.sharePath}other'), 403);
      expect(await call('PUT', '${VaultDavServer.sharePath}family'), 405);
    },
  );

  test(
    'family AI: a recipient sends pictures and recordings, fetches the notes',
    () async {
      final (storage, index) = await _vault();
      final support = await _dir('share-drop-support-');
      final registry = VaultRegistry(
        File('${support.path}/vaults.json'),
        [],
        '',
      );
      final record = newShareRecord(
        name: 'Family',
        tags: const ['family-tree'],
        password: false,
      );
      final built = await buildShareFile(
        storage,
        index,
        record,
        now: DateTime.utc(2026, 12, 15),
      );
      final opened = await openSharedPackage(
        registry,
        await readShareFile(built.bytes),
        supportDirectory: support,
      );
      var readsScreenshots = false;
      final server = VaultDavServer(
        storage: storage,
        authorize: (user, password) => password == 'secret',
        shareAccess: (user) => user == 'mama' ? {record.id} : null,
        onDrop: (share, user, name, bytes) async {
          if (!readsScreenshots) return false;
          return await saveDrop(
                storage,
                share: share,
                recipient: user,
                name: name,
                bytes: bytes,
              ) !=
              null;
        },
        dropResults: (share, user) =>
            readDropResults(storage, share: share, recipient: user),
      );
      final port = await server.start();
      addTearDown(server.close);
      final base = 'http://127.0.0.1:$port';
      final png = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 1, 2, 3]);

      Future<int> send(List<(String, Uint8List)> files) => sendLiveShareDrops(
        space: opened.entry.storage,
        baseUrl: base,
        user: 'mama',
        password: 'secret',
        files: files,
      );

      // Off until the owner switches it on for this share.
      await expectLater(
        send([('Screenshot_1.png', png)]),
        throwsA(isA<HttpException>()),
      );
      readsScreenshots = true;
      expect(
        await send([
          ('Screenshot_1.png', png),
          ('Gravação 1.m4a', png),
          ('a.sh', png),
        ]),
        2,
      );
      final name = dropSendName('Screenshot_1.png', png);
      final note = '${name.substring(0, name.length - 4)}.typ';
      expect(name, matches(r'^Screenshot_1-[0-9a-f]{6}\.png$'));
      expect(await storage.readBytes('$dropsDir/${record.id}/mama/$name'), png);
      expect(
        await pendingDrops(storage, share: record.id, recipient: 'mama'),
        2,
      );

      // The AI machine wrote a note; the recipient fetches it into mine/.
      await storage.createDirectory('$dropsOutDir/${record.id}/mama');
      await storage.writeText(
        '$dropsOutDir/${record.id}/mama/$note',
        '#import "/_system/tylog.typ" as tylog\nnote text\n',
      );
      expect(
        await pendingDrops(storage, share: record.id, recipient: 'mama'),
        1,
      );
      Future<List<String>?> fetch() => fetchLiveShareDropResults(
        space: opened.entry.storage,
        baseUrl: base,
        user: 'mama',
        password: 'secret',
      );
      expect(await fetch(), ['$dropResultsDir/$note']);
      // The note shows the picture this device kept.
      expect(
        await opened.entry.storage.readText('$dropResultsDir/$note'),
        '#import "/_system/tylog.typ" as tylog\nnote text\n\n'
        '#tylog.attachment("/$dropResultsDir/$name", kind: "image")'
        '[#image("/$dropResultsDir/$name", width: 100%)]\n',
      );
      expect(await fetch(), isEmpty);

      // Another share, or a vault peer, gets nothing.
      final client = HttpClient();
      addTearDown(client.close);
      Future<int> call(String user, String path) async {
        final request = await client.getUrl(Uri.parse('$base$path'));
        request.headers.set(
          HttpHeaders.authorizationHeader,
          'Basic ${base64Encode(utf8.encode('$user:secret'))}',
        );
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      }

      expect(
        await call('mama', '${VaultDavServer.dropPath}other/results'),
        403,
      );
      expect(
        await call('peer', '${VaultDavServer.dropPath}${record.id}/results'),
        403,
      );
    },
  );
}
