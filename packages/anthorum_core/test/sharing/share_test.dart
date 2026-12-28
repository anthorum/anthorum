import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

// Invented people only: no real family data in the repository.
String _person(
  String id,
  String title, {
  String props = '',
  String tags = '"family-tree", ',
  String body = '',
}) =>
    '''#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "$id",
  title: "$title",
  kind: "person",
  date: none,
  tags: ($tags),
  aliases: (),
  project: none,
  properties: ($props),
)
$body''';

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
  final root = await _dir('share-src-');
  await _write(root, '.anthorum/settings.json', '{"version": 1}');
  await _write(
    root,
    'notes/records/person/family-grandma.typ',
    _person(
      'family-grandma',
      'Grandma Example',
      props: '"born": "1931-02-03", "died": "2001", "email": "gm@example.org",',
      body:
          'Met #tylog.ref-note("family-grandpa")[her husband] and '
          '#tylog.ref-note("diary-1")[Private diary].\n'
          '#tylog.attachment("assets/photos/grandma.jpg", kind: "image")[Photo]\n',
    ),
  );
  await _write(
    root,
    'notes/records/person/family-grandpa.typ',
    _person(
      'family-grandpa',
      'Grandpa Example',
      props: '"died": "1999", "pictures": "assets/people/grandpa.jpg",',
    ),
  );
  await _write(
    root,
    'notes/records/person/family-cousin.typ',
    _person(
      'family-cousin',
      'Cousin Example',
      props:
          '"parents": ("family-grandma", ), "born": "1990-05-06", '
          '"email": "c@example.org", "phone": "123", "sex": "female", '
          '"names": ("Cousin Before, born", ), '
          '"adoptive_parents": ("[[family-grandpa|Grandpa]] adopted 1993-04-05", ), '
          '"partners": ("[[family-grandma|1950-01-02]] married 2010-07-08", ),',
      body: 'Lives at a private address.\n',
    ),
  );
  await _write(
    root,
    'notes/diary-1.typ',
    _person('diary-1', 'Private diary', tags: '"diary", '),
  );
  await _write(root, 'assets/photos/grandma.jpg', 'jpeg-bytes');
  await _write(root, 'assets/photos/other.jpg', 'not shared');
  await _write(root, 'assets/people/grandpa.jpg', 'jpeg-bytes');
  await _write(root, '_system/settings/ontology/family.json', familyPackJson());
  await _write(
    root,
    'boards/family.board.json',
    jsonEncode({
      'schema': 2,
      'id': 'family',
      'title': 'Family tree',
      'layout': 'free',
      'cards': [
        {'id': 'c1', 'type': 'note', 'ref': 'family-grandma'},
        {'id': 'c2', 'type': 'note', 'ref': 'diary-1'},
        {'id': 'c3', 'type': 'text', 'text': 'Notes'},
      ],
      'edges': [
        {'id': 'e1', 'from': 'c1', 'to': 'c2'},
        {'id': 'e2', 'from': 'c1', 'to': 'c3'},
      ],
    }),
  );
  final storage = LocalVaultStorage(root);
  return (storage, await scanVaultStorage(storage));
}

const _record = ShareRecord(
  id: 'family-tree',
  name: 'Family tree',
  select: ShareSelect(tags: ['family-tree']),
  boards: ['family'],
  ontologies: ['family'],
  dropFields: ['email'],
);

final _when = DateTime.utc(2026, 12, 15, 10);
const _owner = '0123456789abcdef0123456789abcdef';

Future<SharePackage> _build(
  LocalVaultStorage storage,
  VaultIndex index, [
  ShareRecord record = _record,
]) => buildSharePackage(
  storage,
  index,
  record,
  ownerId: _owner,
  ownerName: 'Owner',
  builtAt: _when,
);

Map<String, String> _texts(Uint8List zip) => {
  for (final f in ZipDecoder().decodeBytes(zip).files)
    if (f.isFile) f.name: utf8.decode(f.content, allowMalformed: true),
};

void main() {
  test('record round-trips and keeps unknown keys', () {
    final json = {
      ..._record.toJson(),
      'future': {'x': 1},
    };
    final back = ShareRecord.fromJson(json);
    expect(back.toJson(), json);
    expect(back.password, isTrue);
    expect(back.sync, 'wifi-charging');
    expect(
      () => ShareRecord.fromJson({
        ...json,
        'deliveries': ['fax'],
      }),
      throwsFormatException,
    );
    expect(
      () => ShareRecord.fromJson({...json, 'id': 'Bad Id'}),
      throwsFormatException,
    );
  });

  test('default living rule: full for family selections', () {
    expect(
      ShareRecord.defaultLiving(const ShareSelect(tags: ['family-tree'])),
      'full',
    );
    expect(
      ShareRecord.defaultLiving(const ShareSelect(tags: ['class-a'])),
      'limited',
    );
  });

  test('builds a package with only the selection, links cut', () async {
    final (storage, index) = await _vault();
    final package = await _build(storage, index);
    final texts = _texts(package.zip);

    expect(texts.keys.toSet(), {
      'manifest.json',
      'notes/records/person/family-grandma.typ',
      'notes/records/person/family-grandpa.typ',
      'notes/records/person/family-cousin.typ',
      'assets/photos/grandma.jpg',
      'assets/people/grandpa.jpg',
      '_system/settings/ontology/family.json',
      'boards/family.board.json',
    });
    final grandma = texts['notes/records/person/family-grandma.typ']!;
    expect(grandma, contains('#tylog.ref-note("family-grandpa")[her husband]'));
    expect(grandma, isNot(contains('diary-1')));
    expect(grandma, contains('Private diary'));
    expect(grandma, isNot(contains('gm@example.org')));
    expect(package.cutLinks, [
      'notes/records/person/family-grandma.typ -> diary-1',
    ]);
    expect(package.droppedFields, {'email': 2});

    final board = jsonDecode(texts['boards/family.board.json']!) as Map;
    expect([for (final c in board['cards'] as List) c['id']], ['c1', 'c3']);
    expect([for (final e in board['edges'] as List) e['id']], ['e2']);
    expect(package.droppedBoardCards, 1);

    final manifest = jsonDecode(texts['manifest.json']!) as Map;
    expect(manifest['schema'], 2);
    expect(manifest['kind'], 'share');
    expect(manifest['version'], 1);
    expect(manifest['open'], 'boards/family.board.json');
    expect(package.warnings, isEmpty);
  });

  test(
    'a package opens on the page its maker marked, before its board',
    () async {
      final (storage, _) = await _vault();
      const page = 'notes/records/person/family-cousin.typ';
      await storage.writeText(
        page,
        replaceNoteProperty(await storage.readText(page), firstPageField, true),
      );
      final package = await _build(storage, await scanVaultStorage(storage));
      final manifest = jsonDecode(_texts(package.zip)['manifest.json']!) as Map;
      expect(manifest['open'], page);
    },
  );

  test('equal input gives equal bytes', () async {
    final (storage, index) = await _vault();
    final a = await _build(storage, index);
    final b = await _build(storage, index);
    expect(sha256.convert(a.zip), sha256.convert(b.zip));
  });

  test(
    'limited living people keep name, birth year and family links',
    () async {
      final (storage, index) = await _vault();
      final record = ShareRecord.fromJson({
        ..._record.toJson(),
        'living': 'limited',
        'fields': {'drop': []},
      });
      final package = await _build(storage, index, record);
      final texts = _texts(package.zip);
      final cousin = texts['notes/records/person/family-cousin.typ']!;
      expect(cousin, contains('"born": "1990"'));
      expect(cousin, contains('family-grandma'));
      expect(cousin, isNot(contains('c@example.org')));
      expect(cousin, isNot(contains('"phone"')));
      expect(cousin, isNot(contains('"sex"')));
      expect(cousin, isNot(contains('Cousin Before')));
      expect(cousin, contains('[[family-grandpa|Grandpa]] adopted 1993"'));
      expect(cousin, contains('[[family-grandma|1950-01-02]] married 2010"'));
      expect(cousin, isNot(contains('private address')));
      expect(package.plan.limitedPeople, [
        'notes/records/person/family-cousin.typ',
      ]);
      // The dead keep everything that is not dropped.
      expect(
        texts['notes/records/person/family-grandma.typ'],
        contains('gm@example.org'),
      );
    },
  );

  test('a photo of a removed field or body stays out of the file', () async {
    final (storage, _) = await _vault();
    await storage.writeText('assets/people/cousin.jpg', 'cousin');
    await storage.writeText('assets/photos/garden 1.jpg', 'garden');
    await storage.writeText(
      'notes/records/person/family-uncle.typ',
      _person(
        'family-uncle',
        'Uncle Example',
        props: '"died": "1999",',
        body:
            '#tylog.attachment("/assets/photos/garden 1.jpg", kind: "image")[Garden]\n',
      ),
    );
    await storage.writeText(
      'notes/records/person/family-aunt.typ',
      _person(
        'family-aunt',
        'Aunt Example',
        body:
            '#tylog.attachment("assets/people/cousin.jpg", kind: "image")[Photo]\n',
      ),
    );
    final index = await scanVaultStorage(storage);
    final record = ShareRecord.fromJson({
      ..._record.toJson(),
      'living': 'limited',
      'fields': {
        'drop': ['pictures'],
      },
    });
    final package = await _build(storage, index, record);
    final names = _texts(package.zip).keys;
    expect(names, contains('assets/photos/grandma.jpg'));
    expect(names, isNot(contains('assets/people/grandpa.jpg')));
    expect(names, isNot(contains('assets/people/cousin.jpg')));
    // The preview counts what is in the file.
    expect(package.plan.assetPaths, [
      'assets/photos/garden 1.jpg',
      'assets/photos/grandma.jpg',
    ]);
  });

  Future<SharePackage> buildAunt(
    String body, [
    ShareRecord record = _record,
  ]) async {
    final (storage, _) = await _vault();
    for (final name in const ['old', 'shown', 'wide', 'typed']) {
      await storage.writeText('assets/sharing/$name.jpg', name);
    }
    await storage.writeText(
      'notes/records/person/family-aunt.typ',
      _person('family-aunt', 'Aunt Example', body: body),
    );
    final index = await scanVaultStorage(storage);
    return _build(storage, index, record);
  }

  List<String> sharing(SharePackage package) => [
    for (final path in package.plan.assetPaths)
      if (path.startsWith('assets/sharing/')) path,
  ];

  test('a path in a comment or raw text does not add its picture', () async {
    const call =
        '#tylog.attachment("/assets/sharing/old.jpg", kind: "image")[Old]';
    final dropPortrait = ShareRecord.fromJson({
      ..._record.toJson(),
      'fields': {
        'drop': ['portrait'],
      },
    });
    for (final extra in const [
      '// before: /assets/sharing/old.jpg',
      '/* before:\n/assets/sharing/old.jpg */',
      '`/assets/sharing/old.jpg`',
      '```\n#image("/assets/sharing/old.jpg")\n```',
      '#let path = "/assets/sharing/old.jpg"',
    ]) {
      // The line that shows the photo is removed; only this still names it.
      final package = await buildAunt(
        'portrait:: $call\n\n$extra\n',
        dropPortrait,
      );
      expect(sharing(package), isEmpty, reason: extra);
    }
    // Shown after text that only looks like the start of a comment.
    for (final before in const [
      'See https://example.org/a ',
      '`//` ',
      '#let p = "/assets/sharing/old.jpg"\n#image(p)\n',
    ]) {
      final package = await buildAunt('$before$call\n');
      expect(sharing(package), ['assets/sharing/old.jpg'], reason: before);
    }
  });

  test('a picture shown with a plain image call goes along', () async {
    final package = await buildAunt(
      '#let s = "/*"\n'
      '#link("//server/a")[x] #image("/assets/sharing/shown.jpg")\n'
      '#for p in ("//a",) [#p] '
      '#figure(image(width: 50%, "../../../assets/sharing/wide.jpg"))\n'
      '#let a = [#box(image("/assets/sharing/typed.jpg", alt: "a // b"))]\n'
      '#image("/assets/sharing/absent.jpg")\n'
      '// #image("/assets/sharing/old.jpg")\n',
    );
    expect(sharing(package), [
      'assets/sharing/shown.jpg',
      'assets/sharing/typed.jpg',
      'assets/sharing/wide.jpg',
    ]);
    expect(_texts(package.zip).keys, containsAll(package.plan.assetPaths));
  });

  test('a removed field goes from the body too', () async {
    final (storage, _) = await _vault();
    const path = 'notes/records/person/family-aunt.typ';
    await storage.writeText(
      path,
      _person(
        'family-aunt',
        'Aunt Example',
        body:
            '\n- Email:: aunt\\@example.org\nWork phone:: 555\n\nText.\n'
            'work-phone:: 556\nLikes:: tea\n',
      ),
    );
    final index = await scanVaultStorage(storage);
    final record = ShareRecord.fromJson({
      ..._record.toJson(),
      'fields': {
        'drop': ['email', 'work_phone'],
      },
    });
    final package = await _build(storage, index, record);
    final text = _texts(package.zip)[path]!;
    expect(text, isNot(contains('example.org')));
    expect(text, isNot(contains('555')));
    expect(text, isNot(contains('556')));
    expect(text, contains('Text.\nLikes:: tea'));
    expect(package.droppedFields, {'email': 3, 'work_phone': 1});
  });

  test('a removed field goes from the header in every spelling', () async {
    final (storage, _) = await _vault();
    const path = 'notes/records/person/family-aunt.typ';
    const limitedPath = 'notes/records/person/family-niece.typ';
    await storage.writeText('assets/people/aunt.jpg', 'aunt');
    await storage.writeText(
      path,
      _person(
        'family-aunt',
        'Aunt Example',
        props:
            '"died": "1999", "Work Phone": "555", "work-phone": "556", '
            '"Portrait Photo": "assets/people/aunt.jpg", "likes": "tea",',
      ),
    );
    await storage.writeText(
      limitedPath,
      _person(
        'family-niece',
        'Niece Example',
        props: '"born": "1990-05-06", "Work_Phone": "557",',
      ),
    );
    final index = await scanVaultStorage(storage);
    final record = ShareRecord.fromJson({
      ..._record.toJson(),
      'living': 'limited',
      'fields': {
        'drop': ['work_phone', 'portrait_photo', 'Born'],
      },
    });
    final package = await _build(storage, index, record);
    final text = _texts(package.zip)[path]!;
    expect(text, isNot(contains('555')));
    expect(text, isNot(contains('556')));
    expect(text, isNot(contains('aunt.jpg')));
    expect(text, contains('"likes": "tea"'));
    expect(_texts(package.zip), isNot(contains('assets/people/aunt.jpg')));
    final limited = _texts(package.zip)[limitedPath]!;
    expect(limited, isNot(contains('557')));
    expect(limited, isNot(contains('1990')));
  });

  test(
    'warns, never blocks, when person notes go without a password',
    () async {
      final (storage, index) = await _vault();
      final record = ShareRecord.fromJson({
        ..._record.toJson(),
        'password': false,
        'deliveries': ['file', 'github'],
      });
      final package = await _build(storage, index, record);
      expect(package.warnings, [
        ShareWarning.personNotesWithoutPassword,
        ShareWarning.personNotesToGithub,
      ]);
      expect(package.zip, isNotEmpty);
    },
  );

  test('one person, or one family page, is enough to warn', () async {
    final root = await _dir('share-warn-');
    await _write(root, 'notes/a.typ', _person('a', 'A', tags: '"team", '));
    await _write(
      root,
      'notes/b.typ',
      _person(
        'b',
        'B',
        tags: '"family-recipes", ',
      ).replaceFirst('kind: "person"', 'kind: "note"'),
    );
    final storage = LocalVaultStorage(root);
    final index = await scanVaultStorage(storage);
    for (final tag in ['team', 'family-recipes']) {
      final record = ShareRecord(
        id: 'x',
        name: 'x',
        select: ShareSelect(tags: [tag]),
        password: false,
      );
      final plan = await planShare(storage, index, record);
      expect(shareWarnings(record, plan), [
        ShareWarning.personNotesWithoutPassword,
      ], reason: tag);
    }
  });

  test('a removed field of a living person stays removed', () async {
    final (storage, index) = await _vault();
    final package = await _build(
      storage,
      index,
      ShareRecord.fromJson({
        ..._record.toJson(),
        'living': 'limited',
        'fields': {
          'drop': ['partners'],
        },
      }),
    );
    final cousin = _texts(
      package.zip,
    )['notes/records/person/family-cousin.typ']!;
    expect(cousin, isNot(contains('partners')));
    expect(cousin, isNot(contains('married')));
  });

  test('missing board is reported, empty selection warns', () async {
    final (storage, index) = await _vault();
    final record = ShareRecord.fromJson({
      ..._record.toJson(),
      'select': {
        'tags': ['nothing'],
      },
      'boards': ['gone'],
    });
    final package = await _build(storage, index, record);
    expect(package.plan.missing, ['boards/gone.board.json']);
    expect(package.warnings, [ShareWarning.empty, ShareWarning.missingParts]);
  });

  group('parse', () {
    Uint8List zipOf(Map<String, List<int>> files, Map<String, Object?> m) {
      final archive = Archive();
      final manifest = utf8.encode(jsonEncode(m));
      archive.addFile(ArchiveFile('manifest.json', manifest.length, manifest));
      for (final e in files.entries) {
        archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
      }
      return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
    }

    Map<String, Object?> manifest(Map<String, List<int>> files) => {
      'schema': 2,
      'kind': 'share',
      'id': 'x',
      'version': 1,
      'ownerId': _owner,
      'mode': 'read-only',
      'files': [
        for (final e in files.entries)
          {'path': e.key, 'sha256': sha256.convert(e.value).toString()},
      ],
    };

    test('accepts a built package', () async {
      final (storage, index) = await _vault();
      final contents = parseSharePackage((await _build(storage, index)).zip);
      expect(contents.id, 'family-tree');
      expect(contents.files, hasLength(7));
      expect(contents.spaceName, '$_owner-family-tree');
    });

    test('rejects unsafe, app-owned, unlisted and tampered files', () {
      final ok = {'notes/a.typ': utf8.encode('a')};
      expect(parseSharePackage(zipOf(ok, manifest(ok))).files, hasLength(1));
      for (final bad in [
        '../evil.typ',
        '_system/settings/ai.json',
        '.anthorum/settings.json',
        'mine/x.typ',
      ]) {
        final files = {bad: utf8.encode('x')};
        expect(
          () => parseSharePackage(zipOf(files, manifest(files))),
          throwsFormatException,
          reason: bad,
        );
      }
      expect(
        () => parseSharePackage(
          zipOf({...ok, 'notes/b.typ': utf8.encode('b')}, manifest(ok)),
        ),
        throwsFormatException,
      );
      expect(
        () => parseSharePackage(
          zipOf({'notes/a.typ': utf8.encode('changed')}, manifest(ok)),
        ),
        throwsFormatException,
      );
      expect(
        () => parseSharePackage(zipOf(ok, {...manifest(ok), 'schema': 1})),
        throwsFormatException,
      );
    });

    test('rejects a manifest with a wrong id, owner or version', () {
      final ok = {'notes/a.typ': utf8.encode('a')};
      for (final wrong in <Map<String, Object?>>[
        {'id': 1},
        {'id': '../x'},
        {'ownerId': null},
        {'ownerId': '../x'},
        {'version': '1'},
        {'version': 0},
      ]) {
        expect(
          () => parseSharePackage(zipOf(ok, {...manifest(ok), ...wrong})),
          throwsFormatException,
          reason: '$wrong',
        );
      }
      final odd = parseSharePackage(
        zipOf(ok, {
          ...manifest(ok),
          'open': '../x',
          'requires': {
            'builtin': [1, 'no-such-extension'],
          },
        }),
      );
      expect(odd.open, isNull);
      expect(odd.requiresBuiltin, isEmpty);
    });

    test('view/ snapshot files are verified but not installed', () {
      final files = {
        'notes/a.typ': utf8.encode('a'),
        'view/index.html': utf8.encode('<html>'),
      };
      final contents = parseSharePackage(zipOf(files, manifest(files)));
      expect(contents.files.keys, ['notes/a.typ']);
    });
  });

  group('install', () {
    SharePackageContents version(int v, Map<String, String> files) =>
        SharePackageContents(
          id: 'family-tree',
          name: 'Family tree',
          version: v,
          owner: 'Owner',
          ownerId: _owner,
          builtAt: '2026-12-15T10:00:00.000Z',
          files: {
            for (final e in files.entries)
              e.key: Uint8List.fromList(utf8.encode(e.value)),
          },
        );

    test('updates owner files, keeps edits and own notes', () async {
      final space = LocalVaultStorage(await _dir('share-space-'));
      final first = await installShare(
        space,
        version(1, {
          'notes/a.typ': 'a1',
          'notes/b.typ': 'b1',
          'notes/c.typ': 'c1',
        }),
      );
      expect(first.written, ['notes/a.typ', 'notes/b.typ', 'notes/c.typ']);
      await space.writeText('mine/comment.typ', 'my note');
      await space.writeText('notes/b.typ', 'edited here');

      final second = await installShare(
        space,
        version(2, {
          'notes/a.typ': 'a2',
          'notes/b.typ': 'b2',
          'notes/d.typ': 'd2',
        }),
      );
      expect(second.written, ['notes/a.typ', 'notes/d.typ']);
      expect(second.removed, ['notes/c.typ']);
      expect(second.keptEdited, ['notes/b.typ']);
      expect(second.previousVersion, 1);
      expect(await space.readText('notes/a.typ'), 'a2');
      expect(await space.readText('notes/b.typ'), 'edited here');
      expect(await space.exists('notes/c.typ'), isFalse);
      expect(await space.readText('mine/comment.typ'), 'my note');

      final record = (await readShareSpace(space))!;
      expect(record.version, 2);
      expect(isSharedPath(record, 'notes/a.typ'), isTrue);
      expect(isSharedPath(record, 'mine/comment.typ'), isFalse);
    });

    test('an update that was stopped is finished by the next one', () async {
      final dir = await _dir('share-space-');
      final space = _StopsStorage(dir);
      await installShare(
        space,
        version(1, {'notes/a.typ': 'a1', 'notes/b.typ': 'b1'}),
      );
      await space.writeText('notes/b.typ', 'edited here');
      for (final (v, writes) in [(2, 1), (3, 2)]) {
        space.left = writes;
        await expectLater(
          installShare(
            space,
            version(v, {
              'notes/a.typ': 'a$v',
              'notes/b.typ': 'b$v',
              'notes/c$v.typ': 'c$v',
              'notes/z.typ': 'z$v',
            }),
          ),
          throwsA(isA<FileSystemException>()),
        );
      }
      space.left = null;
      final last = await installShare(
        space,
        version(4, {
          'notes/a.typ': 'a4',
          'notes/b.typ': 'b4',
          'notes/z.typ': 'z4',
        }),
      );
      expect(last.keptEdited, ['notes/b.typ']);
      expect(await space.readText('notes/a.typ'), 'a4');
      expect(await space.readText('notes/b.typ'), 'edited here');
      expect(await space.readText('notes/z.typ'), 'z4');
      expect(await space.exists('notes/c3.typ'), isFalse);
      // Nothing is left over: a later edit is an edit again.
      await space.writeText('notes/a.typ', 'a3');
      final after = await installShare(
        space,
        version(5, {'notes/a.typ': 'a5'}),
      );
      expect(after.keptEdited, contains('notes/a.typ'));
    });

    test('refuses an older version or another share', () async {
      final space = LocalVaultStorage(await _dir('share-space-'));
      await installShare(space, version(2, {'notes/a.typ': 'a'}));
      expect(
        () => installShare(space, version(2, {'notes/a.typ': 'b'})),
        throwsStateError,
      );
      final other = SharePackageContents(
        id: 'other',
        name: 'Other',
        version: 3,
        owner: '',
        ownerId: _owner,
        builtAt: '',
        files: const {},
      );
      expect(() => installShare(space, other), throwsStateError);
    });

    test('a built package installs and opens on its board', () async {
      final (storage, index) = await _vault();
      final contents = parseSharePackage((await _build(storage, index)).zip);
      final spaceDir = await _dir('share-space-');
      final space = LocalVaultStorage(spaceDir);
      await installShare(space, contents);
      final spaceIndex = await scanVaultStorage(space);
      expect(spaceIndex.notes.map((n) => n.id).toSet(), {
        'family-grandma',
        'family-grandpa',
        'family-cousin',
      });
      expect((await readShareSpace(space))!.open, 'boards/family.board.json');
      // A family tree asks for Family tree, which the space switches on.
      expect(contents.requiresBuiltin, ['family']);
      expect(await extensionEnabled(space, 'family'), isTrue);
    });
  });

  test(
    'locked packages open for paired devices or with the passphrase',
    () async {
      final (storage, index) = await _vault();
      final zip = (await _build(storage, index)).zip;
      final device = await AgeIdentity.generate(random: Random(5));
      final locked = await lockSharePackage(
        zip,
        recipients: [device.recipient],
      );
      expect(isAgeFile(locked), isTrue);
      expect(
        (await readShareFile(locked, identities: [device])).id,
        'family-tree',
      );
      expect(() => readShareFile(locked), throwsA(isA<AgeNoMatch>()));

      final phrase = generateSharePassphrase(random: Random(6));
      expect(phrase, matches(RegExp(r'^([a-z]{4}-){4}[a-z]{4}$')));
      final withPhrase = await lockSharePackage(zip, passphrase: phrase);
      expect(
        (await readShareFile(withPhrase, passphrase: phrase)).files,
        hasLength(7),
      );
      // An unlocked package still reads.
      expect((await readShareFile(zip)).id, 'family-tree');
    },
  );

  test('owner id is created once', () async {
    final storage = LocalVaultStorage(await _dir('share-owner-'));
    final a = await ensureShareOwnerId(storage, random: Random(1));
    final b = await ensureShareOwnerId(storage, random: Random(2));
    expect(a, matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(b, a);
  });
}

/// Fails when more than [left] shared files are written, as when the app ends.
class _StopsStorage extends LocalVaultStorage {
  _StopsStorage(super.root);
  int? left;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (left case final n? when path.startsWith('notes/')) {
      if (n == 0) throw FileSystemException('stopped', path);
      left = n - 1;
    }
    return super.writeBytes(path, bytes);
  }
}
