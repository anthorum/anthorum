import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/sync_paths.dart';
import 'package:test/test.dart';

import '../../bin/anthorum.dart' as cli;

void main() {
  late Directory root;
  late LocalVaultStorage storage;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('vault-format');
    storage = LocalVaultStorage(root);
    File('${root.path}/.anthorum/settings.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"name":"Anthorum","version":5}');
    File('${root.path}/notes/a.typ')
      ..createSync(recursive: true)
      ..writeAsStringSync('My words');
  });
  tearDown(() => root.delete(recursive: true));

  /// As another device or a newer version does it.
  void setFormat(Object? value) => File('${root.path}/$vaultFormatPath')
    ..createSync(recursive: true)
    ..writeAsStringSync(jsonEncode({'format': value}));

  Map<String, String> files() => {
    for (final entry in root.listSync(recursive: true))
      entry.path: entry is File
          ? '${base64Encode(entry.readAsBytesSync())} ${entry.lastModifiedSync()}'
          : 'folder',
  };

  Matcher refused() => throwsA(
    isA<NewerVaultFormat>().having(
      (e) => '$e',
      'text',
      allOf(contains('Update Anthorum'), isNot(contains('Bad state'))),
    ),
  );

  test('nothing is written to a vault of a newer format', () async {
    setFormat(vaultFormat + 1);
    final before = files();
    await expectLater(
      initializeVaultStorage(
        storage,
        managedFiles: {
          for (final path in [
            AnthorumVaultPaths.helper,
            AnthorumVaultPaths.newHelper,
            AnthorumVaultPaths.theme,
            AnthorumVaultPaths.export,
          ])
            path: utf8.encode('mine'),
        },
        currentHelper: 'mine',
        legacyHelper: 'old',
      ),
      refused(),
    );
    await expectLater(inspectVaultStorage(storage), refused());
    for (final change in [
      () => storage.writeText('notes/a.typ', 'x'),
      () => storage.writeText('_index/index.json', 'x'),
      () => storage.appendBytes('notes/a.typ', utf8.encode('x')),
      () => storage.delete('notes/a.typ'),
      () => storage.createDirectory('new'),
      () => storage.deleteEmptyDirectory('notes'),
      () => storage.renameDirectory('notes', 'other'),
    ]) {
      await expectLater(change(), refused());
    }
    expect(files(), before);
    expect(await storage.readText('notes/a.typ'), 'My words');
  });

  test('the command line stops before it does anything', () async {
    setFormat(vaultFormat + 1);
    final before = files();
    for (final args in [
      ['index', root.path],
      ['rename-helper', root.path],
      ['init', root.path],
    ]) {
      await expectLater(cli.runAnthorum(args), refused());
    }
    expect(files(), before);
  });

  test('a conversion that arrives while the vault is open counts at once, '
      'for every storage of that vault', () async {
    await storage.writeText('notes/a.typ', 'still mine');
    await LocalVaultStorage(
      root,
    ).writeText(vaultFormatPath, '{"format": ${vaultFormat + 1}}');
    await expectLater(storage.writeText('notes/a.typ', 'x'), refused());
    expect(await storage.readText('notes/a.typ'), 'still mine');
  });

  test('no number, a known one and a damaged file all open', () async {
    await inspectVaultStorage(storage);
    for (final value in [1, vaultFormat, 'x']) {
      setFormat(value);
      await inspectVaultStorage(storage);
      await storage.writeText('notes/a.typ', '$value');
    }
    File('${root.path}/$vaultFormatPath').writeAsBytesSync([0, 0, 0]);
    await inspectVaultStorage(storage);
  });

  test('the number goes up only, and syncs', () async {
    await raiseVaultFormat(storage, 2);
    await raiseVaultFormat(storage, 1);
    expect(await readVaultFormat(storage), 2);
    expect(isSyncableVaultPath(vaultFormatPath), isTrue);
  });

  test('the notes conversion raises it, a count does not', () async {
    File('${root.path}/_system/anthorum.typ')
      ..createSync(recursive: true)
      ..writeAsStringSync('');
    await renameVaultHelper(root);
    expect(await readVaultFormat(storage), isNull);
    final backup = await Directory.systemTemp.createTemp('backup');
    addTearDown(() => backup.delete(recursive: true));
    await renameVaultHelper(root, backup: backup);
    expect(await readVaultFormat(storage), 2);
    addTearDown(() => helperName = oldHelperName);
  });
}
