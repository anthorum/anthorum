import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/write_turns.dart';

import '../support/unread_storage.dart';

Map<String, Uint8List> archive(
  Map<String, String> files, {
  String id = 'p1',
  Object? unit,
  Object? requires,
}) {
  Uint8List b(String s) => Uint8List.fromList(utf8.encode(s));
  final out = {for (final e in files.entries) e.key: b(e.value)};
  out['manifest.json'] = b(
    jsonEncode({
      'schema': 1,
      'id': id,
      'name': 'P',
      'version': '1',
      'unit': ?unit,
      'requires': ?requires,
      'files': [
        for (final e in out.entries)
          {'path': e.key, 'sha256': sha256.convert(e.value).toString()},
      ],
    }),
  );
  // manifest lists itself above only transiently; drop it from the list.
  final m = jsonDecode(utf8.decode(out['manifest.json']!)) as Map;
  (m['files'] as List).removeWhere(
    (f) => (f as Map)['path'] == 'manifest.json',
  );
  out['manifest.json'] = b(jsonEncode(m));
  return out;
}

void main() {
  group('vault packs', () {
    Uint8List bytes(String text) => Uint8List.fromList(utf8.encode(text));
    Map<String, Uint8List> unzip(Uint8List zip) => {
      for (final f in ZipDecoder().decodeBytes(zip)) f.name: f.content,
    };
    Uint8List build(List<String> paths) => buildVaultPack(
      id: 'demo',
      name: 'Demo',
      version: '1.0.0',
      files: {for (final p in paths) p: bytes('__iso_p3__ {{id}}')},
    );
    ModulePack parse(
      List<String> paths, [
      Map<String, Object?> extra = const {},
    ]) {
      final content = bytes('x');
      return ModulePack.parse({
        'manifest.json': bytes(
          jsonEncode({
            'schema': 1,
            'id': 'demo',
            'files': [
              for (final p in paths)
                {'path': p, 'sha256': sha256.convert(content).toString()},
            ],
            ...extra,
          }),
        ),
        for (final p in paths) p: content,
      });
    }

    test('round trip keeps bytes and allows the listed _system files', () {
      const paths = [
        'notes/a.typ',
        '_system/databases/a/b.json',
        '_system/templates/t.typ',
        '_system/bibliography.yml',
        '_system/favorites.json',
        '_system/saved-searches.json',
        '_system/settings/extensions.json',
      ];
      final pack = ModulePack.parse(unzip(build(paths)));
      expect(pack.isVault, isTrue);
      expect(pack.vaultFiles.keys, unorderedEquals(paths));
      expect(utf8.decode(pack.vaultFiles['notes/a.typ']!), '__iso_p3__ {{id}}');
    });

    test('same input, same bytes, stamped 1980-01-01', () {
      final zip = build(['b', 'a']);
      expect(zip, build(['a', 'b']));
      expect(zip.sublist(10, 14), [0, 0, 0x21, 0]);
    });

    test('the app\'s own sample folder makes a pack the market can list', () {
      final root = Directory('../../assets/sample_vault');
      final files = {
        for (final f in root.listSync(recursive: true).whereType<File>())
          f.path.substring(root.path.length + 1).replaceAll(r'\\', '/'): f
              .readAsBytesSync(),
      };
      final bytes = buildVaultPack(
        id: 'anthorum-tutorial',
        name: 'Tutorial',
        version: '1.0.0',
        files: files,
      );
      final pack = ModulePack.parse({
        for (final f in ZipDecoder().decodeBytes(bytes))
          if (f.isFile) f.name: f.content,
      });
      expect(pack.vaultFiles.keys.toSet(), files.keys.toSet());
      expect(files, isNotEmpty);
    });

    test('refuses other _system and _index paths and unsafe ones', () {
      for (final path in [
        '.git/config',
        'notes/.hidden/a.typ',
        '_system/settings/ai.json',
        '_system/settings/mounts.json',
        '_system/settings/sync.json',
        '_system/jobs/a.json',
        '_system/workers/a.json',
        '_system/modules/a.json',
        '_system',
        '_System/settings/ai.json',
        '_SYSTEM/templates/a.typ',
        '_system./settings/ai.json',
        '_index/a.json',
        '_Index/a.json',
        '../a',
        '/a',
        'a//b',
        r'a\b',
      ]) {
        expect(() => build([path]), throwsFormatException, reason: path);
      }
    });

    test('kind rules', () {
      expect(parse(['notes/a.typ']).kind, 'module');
      expect(parse(['notes/a.typ'], {'kind': 'module'}).vaultFiles, isEmpty);
      for (final (paths, extra) in <(List<String>, Map<String, Object?>)>[
        (['notes/a.typ'], {'kind': 'other'}),
        (['notes/a.typ'], {'kind': 1}),
        (['notes/a.typ'], {'kind': 'vault'}),
        (['vault/a'], {}),
        (['vault/a'], {'kind': 'vault', 'commands': <Object?>[]}),
      ]) {
        expect(
          () => parse(paths, extra),
          throwsFormatException,
          reason: '$paths $extra',
        );
      }
    });

    test('is never installed into a vault', () async {
      final dir = await Directory.systemTemp.createTemp('vault_pack_');
      addTearDown(() => dir.delete(recursive: true));
      await expectLater(
        installModule(
          LocalVaultStorage(dir),
          parse(['vault/a'], {'kind': 'vault'}),
          DateTime(2026),
        ),
        throwsArgumentError,
      );
      expect(dir.listSync(), isEmpty);
    });

    test('appSatisfies', () {
      expect(appSatisfies(null, 'anything'), isTrue);
      expect(appSatisfies('>=0.41.0', '0.41.0+254'), isTrue);
      expect(appSatisfies('>=0.41.0', '1.0.0'), isTrue);
      expect(appSatisfies('>=0.41.0', '0.40.9'), isFalse);
      expect(appSatisfies('^0.41.0', '0.41.0'), isFalse);
      expect(appSatisfies('>=soon', '0.41.0'), isFalse);
    });
  });

  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pack_');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => dir.delete(recursive: true));

  final files = {
    'notes/1.typ': 'due: "{{due:0}}" next: "{{due:8}}" id {{id}}',
    'assets/a.mp3': 'AUDIO',
  };

  test('a pack installs and uninstalls its domain ontology', () async {
    const ontology = '{"schema":1,"classes":{"lab":{"is_a":"place"}}}';
    final pack = ModulePack.parse(archive({'ontology.json': ontology}));
    await installModule(storage, pack, DateTime(2026, 1, 1));
    expect(await storage.readText('$ontologyDir/p1.json'), ontology);
    expect((await loadOntology(storage)).ontology.isA('lab', 'place'), isTrue);
    await uninstallModule(storage, pack.id);
    expect(await storage.exists('$ontologyDir/p1.json'), isFalse);
  });

  test(
    'uninstall removes empty module folders and preserves unrelated files',
    () async {
      final pack = ModulePack.parse(
        archive({
          'notes/lessons/1.typ': 'Lesson',
          'assets/audio/1.mp3': 'AUDIO',
        }),
      );
      await storage.writeText('projects/unrelated.typ', 'Keep');
      await storage.writeText('assets/modules/other/keep.txt', 'Keep');
      await installModule(storage, pack, DateTime(2026, 1, 1));
      await uninstallModule(storage, pack.id);

      expect(await storage.exists('projects/p1'), isFalse);
      expect(await storage.exists('assets/modules/p1'), isFalse);
      expect(await storage.exists('projects'), isTrue);
      expect(await storage.exists('assets/modules'), isTrue);
      expect(await storage.readText('projects/unrelated.typ'), 'Keep');
      expect(await storage.readText('assets/modules/other/keep.txt'), 'Keep');
      expect(await dir.exists(), isTrue);
    },
  );

  test('unit defaults to tasks in packs and legacy install records', () async {
    final pack = ModulePack.parse(archive(files));
    expect(pack.unit, 'tasks');
    await installModule(storage, pack, DateTime(2026, 1, 1));
    expect((await listInstalledModules(storage)).single.unit, 'tasks');
    await storage.writeText(moduleRecordPath('p1'), '{"files":{}}');
    expect((await listInstalledModules(storage)).single.unit, 'tasks');
  });

  test('unit survives install, listing, reschedule and upgrade', () async {
    final pack = ModulePack.parse(archive(files, unit: 'lessons'));
    expect(pack.unit, 'lessons');
    await installModule(storage, pack, DateTime(2026, 1, 1));
    final record = jsonDecode(await storage.readText(moduleRecordPath('p1')));
    expect(record['unit'], 'lessons');
    expect((await listInstalledModules(storage)).single.unit, 'lessons');
    await rescheduleModule(
      storage,
      'p1',
      DateTime(2026, 1, 2),
      DateTime(2026, 1, 1),
    );
    expect((await listInstalledModules(storage)).single.unit, 'lessons');
    await installModule(
      storage,
      ModulePack.parse(archive(files, unit: 'exercises')),
      DateTime(2026, 1, 2),
    );
    expect((await listInstalledModules(storage)).single.unit, 'exercises');
  });

  test(
    'a reschedule keeps what a sync wrote since the notes were read',
    () async {
      const task = '#tylog.task(id: "a", due: "{{due:0}}", status: "todo")';
      final pack = ModulePack.parse(
        archive({
          for (final n in ['1', '2', '3']) 'notes/$n.typ': task,
        }),
      );
      final first = DateTime(2026, 1, 1);
      await installModule(storage, pack, first);
      final syncing = _WritesAfterFirst(dir);
      await rescheduleModule(syncing, 'p1', DateTime(2026, 1, 8), first);
      for (final n in ['1', '2', '3']) {
        expect(
          await storage.readText('projects/p1/$n.typ'),
          contains('due: "2026-01-08"'),
        );
      }
      final text = await storage.readText(syncing.changed!);
      expect(text, contains('From the phone'));
      expect((await uninstallModule(storage, 'p1')).skipped, [syncing.changed]);
    },
  );

  test('a reschedule stopped halfway shifts no note twice', () async {
    const task = '#tylog.task(id: "a", due: "{{due:0}}", status: "todo")';
    final pack = ModulePack.parse(
      archive({
        for (final n in ['1', '2', '3']) 'notes/$n.typ': task,
      }),
    );
    final first = DateTime(2026, 1, 1);
    await installModule(storage, pack, first);
    // The disk is full at the third note.
    final full = _FullAfter(dir, notes: 2);
    await expectLater(
      rescheduleModule(full, 'p1', DateTime(2026, 1, 8), first),
      throwsA(isA<FileSystemException>()),
    );
    // Someone writes in a note that was reached.
    final written = [
      for (final n in ['1', '2', '3'])
        if ((await storage.readText('projects/p1/$n.typ')).contains('01-08')) n,
    ];
    expect(written, hasLength(2));
    final edited = 'projects/p1/${written.first}.typ';
    await storage.writeText(edited, '${await storage.readText(edited)}\nMine');

    final start = (await listInstalledModules(storage)).single.start!;
    await rescheduleModule(storage, 'p1', DateTime(2026, 1, 15), start);
    for (final n in ['1', '2', '3']) {
      expect(
        await storage.readText('projects/p1/$n.typ'),
        contains('due: "2026-01-15"'),
      );
    }
    expect(
      (await listInstalledModules(storage)).single.start,
      DateTime(2026, 1, 15),
    );
    // Only the edited note counts as the user's.
    expect((await uninstallModule(storage, 'p1')).skipped, [edited]);
  });

  test(
    'a damaged record stops nothing and is repaired by installing',
    () async {
      final pack = ModulePack.parse(archive(files));
      await installModule(storage, pack, DateTime(2026, 1, 1));
      for (final damaged in ['{"id": "p1", "fi', '{"id": "p1"}', '[]']) {
        await storage.writeText(moduleRecordPath('p1'), damaged);
        expect((await moduleProgress(storage, 'p1')).total, 0);
      }
      await installModule(storage, pack, DateTime(2026, 1, 1));
      expect((await listInstalledModules(storage)).single.name, pack.name);
      expect((await uninstallModule(storage, 'p1')).skipped, isEmpty);
    },
  );

  test('unit must be a string', () {
    expect(
      () => ModulePack.parse(archive(files, unit: 72)),
      throwsFormatException,
    );
  });

  test(
    'install maps paths, resolves tokens across month ends, records',
    () async {
      final pack = ModulePack.parse(archive(files));
      final r = await installModule(storage, pack, DateTime(2026, 1, 28));
      expect(r.written, hasLength(2));
      expect(
        await storage.readText('projects/p1/1.typ'),
        'due: "2026-01-28" next: "2026-02-05" id p1',
      );
      expect(await storage.readText('assets/modules/p1/a.mp3'), 'AUDIO');
      expect(await storage.exists('_system/modules/p1.json'), isTrue);
    },
  );

  test(
    'reinstall is a no-op; edited files survive; uninstall spares them',
    () async {
      final pack = ModulePack.parse(archive(files));
      await installModule(storage, pack, DateTime(2026, 1, 1));
      final again = await installModule(storage, pack, DateTime(2026, 1, 1));
      expect(again.written, isEmpty);
      await storage.writeText('projects/p1/1.typ', 'mine');
      final r = await installModule(storage, pack, DateTime(2026, 1, 1));
      expect(r.skipped, ['projects/p1/1.typ']);
      final u = await uninstallModule(storage, 'p1');
      expect(u.written, ['assets/modules/p1/a.mp3']);
      expect(u.skipped, ['projects/p1/1.typ']);
      expect(await storage.readText('projects/p1/1.typ'), 'mine');
      expect(await storage.exists('_system/modules/p1.json'), isFalse);
    },
  );

  test('pre-existing foreign file is never overwritten', () async {
    await storage.writeText('assets/modules/p1/a.mp3', 'THEIRS');
    final r = await installModule(
      storage,
      ModulePack.parse(archive(files)),
      DateTime(2026, 1, 1),
    );
    expect(r.skipped, ['assets/modules/p1/a.mp3']);
    expect(await storage.readText('assets/modules/p1/a.mp3'), 'THEIRS');
  });

  test('upgrade deletes obsolete owned files but keeps edited ones', () async {
    await installModule(
      storage,
      ModulePack.parse(
        archive({
          'notes/old.typ': 'old',
          'notes/edited.typ': 'original',
          'assets/old.bin': 'asset',
          'notes/missing.typ': 'missing',
        }),
      ),
      DateTime(2026, 1, 1),
    );
    await storage.writeText('projects/p1/edited.typ', 'mine');
    await storage.delete('projects/p1/missing.typ');
    final result = await installModule(
      storage,
      ModulePack.parse(archive({'notes/new.typ': 'new'})),
      DateTime(2026, 1, 1),
    );
    expect(result.written, [
      'projects/p1/old.typ',
      'assets/modules/p1/old.bin',
      'projects/p1/new.typ',
    ]);
    expect(result.skipped, ['projects/p1/edited.typ']);
    expect(await storage.exists('projects/p1/old.typ'), isFalse);
    expect(await storage.exists('assets/modules/p1/old.bin'), isFalse);
    expect(await storage.readText('projects/p1/edited.typ'), 'mine');
    final record = jsonDecode(await storage.readText(moduleRecordPath('p1')));
    expect((record['files'] as Map).keys, ['projects/p1/new.typ']);
    expect((await uninstallModule(storage, 'p1')).skipped, isEmpty);
    expect(await storage.readText('projects/p1/edited.typ'), 'mine');
  });

  test('only a pack that counts days from its start has dates', () {
    ModulePack pack(String note) =>
        ModulePack.parse(archive({'notes/1.typ': note}));
    expect(pack('due: "{{due:3}}"').hasDates, isTrue);
    expect(pack('id {{id}}, due soon').hasDates, isFalse);
  });

  test(
    'reschedule surgically shifts open tasks even in edited notes',
    () async {
      const source = r'''Prose due: "2026-01-28"
#tylog.task(id: "a", text: "due: \"2026-01-28\"", properties: (due: "2026-01-28",), due :  "{{due:0}}", status: "todo")
#tylog.task(id: "b", due: "{{due:8}}", status: "doing")[Body]
#tylog.task(id: "c", due: "{{due:0}}", status: "done")
#tylog.task(id: "d", due: "{{due:0}}", status: "cancelled")
#tylog.task(id: "e", due: none)
#tylog.task(id: "f", due: "2026-02-30")
// #tylog.task(id: "comment", due: "2026-01-28")
`#tylog.task(id: "raw", due: "2026-01-28")`
''';
      final pack = ModulePack.parse(
        archive({
          'notes/1.typ': source,
          'notes/edited.typ': '#tylog.task(id: "x", due: "{{due:0}}")',
          'assets/a.typ': '#tylog.task(id: "asset", due: "2026-01-28")',
        }),
      );
      await installModule(storage, pack, DateTime(2026, 1, 28));
      await storage.writeText(
        'projects/p1/edited.typ',
        '#tylog.task(id: "x", due: "2026-01-28")\nMy edits',
      );
      await storage.writeText(
        'projects/p1/unowned.typ',
        '#tylog.task(id: "foreign", due: "2026-01-28")',
      );
      // Old records without a start field remain readable.
      final recordPath = moduleRecordPath('p1');
      final oldRecord = jsonDecode(await storage.readText(recordPath)) as Map;
      oldRecord.remove('start');
      await storage.writeText(recordPath, jsonEncode(oldRecord));
      final before = await storage.readText('projects/p1/1.typ');
      final result = await rescheduleModule(
        storage,
        'p1',
        DateTime(2026, 2, 5, 1),
        DateTime(2026, 1, 28, 23),
      );
      expect(result.written, ['projects/p1/1.typ', 'projects/p1/edited.typ']);
      expect(result.skipped, isEmpty);
      expect(
        await storage.readText('projects/p1/1.typ'),
        before
            .replaceFirst('due :  "2026-01-28"', 'due :  "2026-02-05"')
            .replaceFirst('due: "2026-02-05"', 'due: "2026-02-13"'),
      );
      expect(
        await storage.readText('projects/p1/edited.typ'),
        '#tylog.task(id: "x", due: "2026-02-05")\nMy edits',
      );
      expect(
        await storage.readText('projects/p1/unowned.typ'),
        '#tylog.task(id: "foreign", due: "2026-01-28")',
      );
      expect(
        await storage.readText('assets/modules/p1/a.typ'),
        '#tylog.task(id: "asset", due: "2026-01-28")',
      );
      final record = jsonDecode(await storage.readText(recordPath));
      expect(record['start'], '2026-02-05');
      expect(
        record['files']['projects/p1/1.typ'],
        await storage.hash('projects/p1/1.typ'),
      );
      // The user-edited note must stay "edited": uninstall may not delete it.
      expect(
        record['files']['projects/p1/edited.typ'],
        isNot(await storage.hash('projects/p1/edited.typ')),
      );
      await rescheduleModule(
        storage,
        'p1',
        DateTime(2026, 1, 28),
        DateTime(2026, 2, 5),
      );
      expect(await storage.readText('projects/p1/1.typ'), before);
    },
  );

  test('progress counts current module tasks and score properties', () async {
    await storage.writeText('projects/p1/1.typ', r'''
#tylog.task(id: "a", status: "done")
#tylog.task(id: "b", status: "cancelled")
#tylog.task(id: "c", text: "status: \"done\"")
// #tylog.task(id: "comment", status: "done")
`#tylog.task(id: "raw", status: "done")`
score:: 32/40
''');
    await storage.writeText(
      'projects/p1/sub/2.typ',
      '#tylog.task(id: "d", status: "done")\nscore:: 5/10',
    );
    await storage.writeText(
      'projects/p10/other.typ',
      '#tylog.task(id: "other", status: "done")\nscore:: 1/1',
    );
    await storage.writeText(
      'projects/p1/asset.txt',
      '#tylog.task(id: "asset")',
    );
    await storage.writeText(
      moduleRecordPath('p1'),
      jsonEncode({
        'files': {
          'projects/p1/1.typ': '',
          'projects/p1/sub/2.typ': '',
          'projects/p1/asset.txt': '',
        },
      }),
    );
    final progress = await moduleProgress(storage, 'p1');
    expect(progress.total, 4);
    expect(progress.done, 2);
    expect(
      progress.scores,
      unorderedEquals([
        (path: 'projects/p1/1.typ', score: '32/40'),
        (path: 'projects/p1/sub/2.typ', score: '5/10'),
      ]),
    );
    final missing = await moduleProgress(storage, 'missing');
    expect(missing.total, 0);
    expect(missing.done, 0);
    expect(missing.scores, isEmpty);
  });

  test('parse rejects tampering, traversal, extras and bad ids', () {
    final ok = archive(files);
    final tampered = {
      ...ok,
      'assets/a.mp3': Uint8List.fromList([1]),
    };
    expect(() => ModulePack.parse(tampered), throwsFormatException);
    final extra = {...ok, 'notes/evil.typ': Uint8List(1)};
    expect(() => ModulePack.parse(extra), throwsFormatException);
    expect(
      () => ModulePack.parse(archive({'notes/../x.typ': 'x'})),
      throwsFormatException,
    );
    expect(
      () => ModulePack.parse(archive({'other/x.typ': 'x'})),
      throwsFormatException,
    );
    expect(
      () => ModulePack.parse(archive(files, id: 'Bad Id')),
      throwsFormatException,
    );
  });

  group('requires.builtin', () {
    ModulePack needing(String id, List<String> builtin) => ModulePack.parse(
      archive(
        {'notes/1.typ': 'x'},
        id: id,
        requires: {'app': '>=0.41.0', 'builtin': builtin},
      ),
    );

    test('parses app and built-ins, rejects unknown ids', () {
      final pack = needing('p1', ['family']);
      expect(pack.requiresBuiltin, ['family']);
      expect(pack.requiresApp, '>=0.41.0');
      expect(() => needing('p1', ['nope']), throwsA(isA<FormatException>()));
      expect(
        () => ModulePack.parse(archive({}, requires: 'family')),
        throwsA(isA<FormatException>()),
      );
    });

    test(
      'install turns the extension on; last uninstall turns it off',
      () async {
        expect(await extensionEnabled(storage, 'family'), isFalse);
        await installModule(storage, needing('a', ['family']), DateTime(2026));
        await installModule(storage, needing('b', ['family']), DateTime(2026));
        expect(await extensionEnabled(storage, 'family'), isTrue);
        await uninstallModule(storage, 'a');
        expect(await extensionEnabled(storage, 'family'), isTrue);
        await uninstallModule(storage, 'b');
        expect(await extensionEnabled(storage, 'family'), isFalse);
      },
    );

    test('restores an earlier off choice through another pack', () async {
      await writeExtensionChoice(storage, 'family', false);
      await installModule(storage, needing('a', ['family']), DateTime(2026));
      await installModule(storage, needing('b', ['family']), DateTime(2026));
      await uninstallModule(storage, 'a');
      await uninstallModule(storage, 'b');
      expect((await readExtensionChoices(storage))['family'], isFalse);
    });

    test('a pack of an older version leaves no choice behind', () async {
      await installModule(storage, needing('a', ['family']), DateTime(2026));
      await changeModuleRecord(storage, moduleRecordPath('a'), (record) {
        record.remove('priorChoices');
        return true;
      });
      await installModule(storage, needing('a', ['family']), DateTime(2026));
      await uninstallModule(storage, 'a');
      expect(await readExtensionChoices(storage), isEmpty);
    });

    test('uninstall keeps a changed extension choice', () async {
      await installModule(storage, needing('a', ['family']), DateTime(2026));
      await writeExtensionChoice(storage, 'family', false);
      await uninstallModule(storage, 'a');
      expect((await readExtensionChoices(storage))['family'], isFalse);
    });

    test('stays on when it is not known who else needs it', () async {
      final unread = UnreadStorage(dir);
      await installModule(unread, needing('a', ['family']), DateTime(2026));
      await installModule(unread, needing('b', ['family']), DateTime(2026));
      unread.unread = (path) => path == moduleRecordPath('b');
      await uninstallModule(unread, 'a');
      expect(await extensionEnabled(storage, 'family'), isTrue);
    });

    test('an update that needs nothing more drops the old needs', () async {
      await installModule(storage, needing('a', ['family']), DateTime(2026));
      await installModule(storage, needing('a', const []), DateTime(2026));
      final record =
          jsonDecode(await storage.readText(moduleRecordPath('a'))) as Map;
      expect(record['requires'], isNull);
    });

    test('uninstall keeps an extension the user had switched on', () async {
      await writeExtensionChoice(storage, 'research', true);
      await installModule(storage, needing('a', ['research']), DateTime(2026));
      await uninstallModule(storage, 'a');
      expect(await extensionEnabled(storage, 'research'), isTrue);
    });
  });

  test('a damaged record is listed by its id and hides no other', () async {
    await installModule(
      storage,
      ModulePack.parse(archive(files)),
      DateTime(2026, 1, 1),
    );
    await storage.writeText(moduleRecordPath('a-cut'), '{"name":"A');
    await storage.writeText(moduleRecordPath('b-list'), '[]');
    await storage.writeText(
      moduleRecordPath('c-types'),
      '{"name":1,"start":2}',
    );
    final modules = await listInstalledModules(storage);
    expect(modules.map((m) => m.id), ['a-cut', 'b-list', 'c-types', 'p1']);
    expect(modules.first.name, 'a-cut');
  });

  test('an update waits for a save of a file it takes away', () async {
    await installModule(
      storage,
      ModulePack.parse(archive(files)),
      DateTime(2026, 1, 1),
    );
    const path = 'projects/p1/1.typ';
    final saving = inWriteTurn(storage, path, () async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await storage.writeText(path, 'typed');
    });
    final result = await installModule(
      storage,
      ModulePack.parse(archive({'assets/a.mp3': 'AUDIO'})),
      DateTime(2026, 1, 1),
    );
    await saving;
    expect(await storage.readText(path), 'typed');
    expect(result.skipped, [path]);
  });

  test('two reschedules at once shift the notes once each', () async {
    const task = '#tylog.task(id: "a", due: "{{due:0}}", status: "todo")';
    final pack = ModulePack.parse(archive({'notes/1.typ': task}));
    final first = DateTime(2026, 1, 1);
    await installModule(storage, pack, first);
    await Future.wait([
      rescheduleModule(storage, 'p1', DateTime(2026, 1, 8), first),
      rescheduleModule(storage, 'p1', DateTime(2026, 1, 8), first),
    ]);
    expect(
      await storage.readText('projects/p1/1.typ'),
      contains('due: "2026-01-08"'),
    );
  });
}

/// A disk with room for so many [notes].
class _FullAfter extends LocalVaultStorage {
  _FullAfter(super.root, {required this.notes});
  int notes;

  @override
  Future<void> writeText(String path, String text) async {
    if (path.startsWith('projects/') && notes-- <= 0) {
      throw const FileSystemException('No space left');
    }
    await super.writeText(path, text);
  }
}

/// After the first note, another program adds a line to a second one.
class _WritesAfterFirst extends LocalVaultStorage {
  _WritesAfterFirst(super.root);
  String? changed;

  @override
  Future<void> writeText(String path, String text) async {
    await super.writeText(path, text);
    if (changed != null || !path.endsWith('.typ')) return;
    changed = 'projects/p1/2.typ';
    expect(path, isNot(changed), reason: 'the notes go from an end');
    await super.writeText(
      changed!,
      '${await super.readText(changed!)}\nFrom the phone',
    );
  }
}
