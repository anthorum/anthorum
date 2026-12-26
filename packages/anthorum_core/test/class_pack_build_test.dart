import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef _note(
  String id,
  String path, {
  required String title,
  List<String> outgoingLinks = const [],
  List<AttachmentRef> attachments = const [],
}) => NoteRef(
  id: id,
  path: path,
  title: title,
  outgoingLinks: outgoingLinks,
  attachments: attachments,
  // b* notes belong to another vault, so links to them leave the pack.
  properties: {
    'import_source_path':
        '${id.startsWith('b') ? 'vault-B' : 'vault-A'}/$id.md',
  },
);

VaultIndex _index(List<NoteRef> notes) => VaultIndex(
  notesByPath: {for (final note in notes) note.path: note},
  backlinksByTarget: const {},
);

ClassPackSpec _spec() => const ClassPackSpec(
  id: 'class-a',
  name: 'Class A',
  sourceMarkers: ['vault-A'],
  unit: 'lessons',
);

String _source(String body) => '#import "/_system/tylog.typ" as tylog\n$body\n';

Future<Directory> _vault() async {
  final dir = await Directory.systemTemp.createTemp('class-pack-build-');
  addTearDown(() => dir.delete(recursive: true));
  return dir;
}

Future<void> _write(Directory root, String path, String content) async {
  final file = File('${root.path}/$path');
  await file.parent.create(recursive: true);
  await file.writeAsString(content);
}

Future<Map<String, int>> _listing(LocalVaultStorage storage) async => {
  for (final entry in await storage.list(recursive: true))
    if (!entry.isDirectory) entry.path: entry.size ?? 0,
};

Map<String, Uint8List> _entries(Uint8List bytes) => {
  for (final file in ZipDecoder().decodeBytes(bytes).files)
    if (file.isFile) file.name: Uint8List.fromList(file.content),
};

void main() {
  test(
    'builds a self-contained pack with rewritten links and attachments',
    () async {
      final dir = await _vault();
      final storage = LocalVaultStorage(dir);
      final a = _source('''#tylog.link("b1.typ", text: "Glossary #1")
#tylog.link("b2.typ")
#tylog.link("a2.typ", text: "Inside")
#tylog.attachment("assets/obsidian/vault-A/f.pdf")
#tylog.attachment("/assets/obsidian/vault-A/g.pdf")''');
      final a2 = _source('A second note.');
      final b1 = _source('Glossary target.');
      final b2 = _source('Untitled target.');
      await _write(dir, 'notes/a1.typ', a);
      await _write(dir, 'notes/a2.typ', a2);
      await _write(dir, 'notes/b1.typ', b1);
      await _write(dir, 'notes/b2.typ', b2);
      await storage.writeBytes('assets/obsidian/vault-A/f.pdf', [1, 2, 3]);
      await storage.writeBytes('assets/obsidian/vault-A/g.pdf', [4, 5, 6]);
      final index = _index([
        _note(
          'a1',
          'notes/a1.typ',
          title: 'First',
          outgoingLinks: ['b1.typ', 'b2.typ', 'a2.typ'],
          attachments: const [
            AttachmentRef(path: 'assets/obsidian/vault-A/f.pdf'),
            AttachmentRef(path: 'assets/obsidian/vault-A/g.pdf'),
          ],
        ),
        _note('a2', 'notes/a2.typ', title: 'Second'),
        _note('b1', 'notes/b1.typ', title: 'Glossary title'),
        _note('b2', 'notes/b2.typ', title: 'C# [draft] @home *'),
      ]);
      final before = await _listing(storage);

      final result = await buildClassPack(storage, index, _spec());

      expect(await _listing(storage), before);
      final entries = _entries(result.zip);
      final pack = ModulePack.parse(entries);
      expect(pack.id, 'class-a');
      expect(pack.version, '1.0.0');
      expect(pack.unit, 'lessons');
      expect(
        entries.keys,
        containsAll([
          'notes/a1.typ',
          'notes/a2.typ',
          'assets/obsidian/vault-A/f.pdf',
          'assets/obsidian/vault-A/g.pdf',
        ]),
      );
      final packedA = utf8.decode(entries['notes/a1.typ']!);
      expect(packedA, contains('#tylog.link("a2.typ", text: "Inside")'));
      expect(packedA, contains(r'Glossary \#1'));
      expect(packedA, contains(r'C\# \[draft\] \@home \*'));
      expect(packedA, contains('assets/modules/{{id}}/obsidian/vault-A/f.pdf'));
      expect(packedA, contains('assets/modules/{{id}}/obsidian/vault-A/g.pdf'));
      expect(
        result.rewrittenLinks,
        containsAll(['notes/a1.typ -> b1.typ', 'notes/a1.typ -> b2.typ']),
      );
      expect(entries['notes/a2.typ'], utf8.encode(a2));
      for (final entry in pack.files.entries) {
        final declared =
            (jsonDecode(utf8.decode(entries['manifest.json']!)) as Map)['files']
                as List;
        final record = declared.cast<Map>().singleWhere(
          (item) => item['path'] == entry.key,
        );
        expect(record['sha256'], sha256.convert(entry.value).toString());
        if (entry.key.endsWith('.typ')) {
          final noteText = utf8.decode(entry.value);
          final imports = RegExp(
            r'^\s*#import\s+"([^"]+)"',
            multiLine: true,
          ).allMatches(noteText).map((match) => match[1]);
          expect(imports, everyElement('/_system/tylog.typ'));
        }
      }
    },
  );

  test('packs shown images and resolves their installed paths', () async {
    final dir = await _vault();
    final storage = LocalVaultStorage(dir);
    final source = _source('''#image("/assets/root.png")
#image("../../assets/relative.png")
// #image("/assets/comment.png")
/* #image("/assets/block.png") */
`#image("/assets/raw.png")`
#let unused = "/assets/unused.png"''');
    await _write(dir, 'notes/topic/a.typ', source);
    await storage.writeBytes('assets/root.png', [1, 2]);
    await storage.writeBytes('assets/relative.png', [3, 4]);
    final result = await buildClassPack(
      storage,
      _index([_note('a', 'notes/topic/a.typ', title: 'A')]),
      _spec(),
    );
    final pack = ModulePack.parse(_entries(result.zip));
    expect(pack.files.keys, contains('assets/root.png'));
    expect(pack.files['assets/root.png'], [1, 2]);
    expect(pack.files['assets/relative.png'], [3, 4]);
    expect(result.plan.assetPaths, ['assets/relative.png', 'assets/root.png']);
    final packed = utf8.decode(pack.files['notes/topic/a.typ']!);
    expect(
      packed,
      source
          .replaceFirst('/assets/root.png', '/assets/modules/{{id}}/root.png')
          .replaceFirst(
            '../../assets/relative.png',
            '/assets/modules/{{id}}/relative.png',
          ),
    );
    await installModule(storage, pack, DateTime(2026, 12, 26));
    expect(
      await storage.readText('projects/class-a/topic/a.typ'),
      packed.replaceAll('{{id}}', 'class-a'),
    );
    expect(await storage.readBytes('assets/modules/class-a/root.png'), [1, 2]);
    expect(await storage.readBytes('assets/modules/class-a/relative.png'), [
      3,
      4,
    ]);
  });

  test(
    'strips notes and projects prefixes and rejects colliding output paths',
    () async {
      final dir = await _vault();
      final storage = LocalVaultStorage(dir);
      await _write(dir, 'notes/topic/a.typ', _source('one'));
      await _write(dir, 'projects/topic/a.typ', _source('two'));
      final index = _index([
        _note('one', 'notes/topic/a.typ', title: 'One'),
        _note('two', 'projects/topic/a.typ', title: 'Two'),
      ]);

      await expectLater(
        buildClassPack(storage, index, _spec()),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            allOf(
              contains('notes/topic/a.typ'),
              contains('projects/topic/a.typ'),
            ),
          ),
        ),
      );
    },
  );

  test(
    'rejects a missing planned attachment instead of making a dangling pack',
    () async {
      final dir = await _vault();
      final storage = LocalVaultStorage(dir);
      await _write(
        dir,
        'notes/a.typ',
        _source('#tylog.attachment("assets/obsidian/vault-A/missing.pdf")'),
      );
      final index = _index([
        _note(
          'a',
          'notes/a.typ',
          title: 'A',
          attachments: const [
            AttachmentRef(path: 'assets/obsidian/vault-A/missing.pdf'),
          ],
        ),
      ]);

      await expectLater(
        buildClassPack(storage, index, _spec()),
        throwsA(
          anyOf(
            isA<FileSystemException>().having(
              (error) => error.message,
              'message',
              contains('assets/obsidian/vault-A/missing.pdf'),
            ),
            isA<StateError>().having(
              (error) => error.message,
              'message',
              contains('assets/obsidian/vault-A/missing.pdf'),
            ),
          ),
        ),
      );
    },
  );
}
