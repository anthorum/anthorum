import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

/// A vault whose `.anthorum/settings.json` was gone or unreadable did not
/// open: the app made a new empty vault beside it and showed that one.
void main() {
  const marker = AnthorumVaultPaths.settings;
  const damagedCopy = '$vaultStateDir/settings.damaged.json';
  late Directory root;
  late LocalVaultStorage storage;

  Future<void> open({bool createIfMissing = true}) => initializeVaultStorage(
    storage,
    managedFiles: {
      for (final path in [
        AnthorumVaultPaths.helper,
        AnthorumVaultPaths.theme,
        AnthorumVaultPaths.export,
      ])
        path: utf8.encode('// helper'),
    },
    currentHelper: '// helper',
    legacyHelper: '// legacy',
    createIfMissing: createIfMissing,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('vault-marker-');
    storage = LocalVaultStorage(root);
    await open();
    await storage.writeText('notes/a.typ', 'Still here.\n');
  });

  tearDown(() => root.delete(recursive: true));

  for (final (name, bytes) in [
    ('empty', <int>[]),
    ('cut', utf8.encode('{"name":"An')),
    ('zeroed', List.filled(64, 0)),
    ('not text', [0xff, 0xfe, 0x00]),
  ]) {
    test('a vault with an $name marker opens with its notes', () async {
      await storage.writeBytes(marker, bytes);
      await open(createIfMissing: false);
      expect(
        (await inspectVaultStorage(storage)).kind,
        VaultStorageKind.validVault,
      );
      expect(await storage.readText('notes/a.typ'), 'Still here.\n');
      expect(await storage.readBytes(damagedCopy), bytes);
    });
  }

  test('a vault copied without its hidden folder opens', () async {
    await Directory('${root.path}/$vaultStateDir').delete(recursive: true);
    await expectLater(open(createIfMissing: false), throwsStateError);
    await open();
    expect(await storage.readText('notes/a.typ'), 'Still here.\n');
    expect(await storage.exists(marker), isTrue);
  });

  test('a marker of another version is left alone', () async {
    await storage.writeText(marker, '{"version":9}');
    await expectLater(open(), throwsStateError);
    expect(await storage.readText(marker), '{"version":9}');
  });

  test('a folder with other files is still refused', () async {
    await storage.delete(marker);
    await storage.delete(AnthorumVaultPaths.helper);
    await expectLater(open(), throwsStateError);
    expect(await storage.exists(marker), isFalse);
  });
}
