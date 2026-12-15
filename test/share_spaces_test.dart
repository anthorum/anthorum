import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tylog/share_spaces.dart';
import 'package:tylog/vault_registry.dart';
import 'package:tylog_core/tylog_core.dart';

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
  await _write(root, '.tylog/settings.json', '{"version": 1}');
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
      ownerName: 'Ana',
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
      ownerName: 'Ana',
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
      ownerName: 'Ana',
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
      ownerName: 'Ana',
    );
    expect(mightBeShareFile('Family.tylogshare', null), isTrue);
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
}
