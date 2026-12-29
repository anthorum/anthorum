import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test(
    'vault inspection is read-only and distinguishes folder states',
    () async {
      final empty = await Directory.systemTemp.createTemp(
        'anthorum_inspect_empty_',
      );
      final valid = await Directory.systemTemp.createTemp(
        'anthorum_inspect_valid_',
      );
      final other = await Directory.systemTemp.createTemp(
        'anthorum_inspect_other_',
      );
      final broken = await Directory.systemTemp.createTemp(
        'anthorum_inspect_broken_',
      );
      addTearDown(() async {
        for (final directory in [empty, valid, other, broken]) {
          await directory.delete(recursive: true);
        }
      });

      await File('${empty.path}/.DS_Store').writeAsString('ignored');
      await Directory('${valid.path}/.anthorum').create();
      await File(
        '${valid.path}/.anthorum/settings.json',
      ).writeAsString(jsonEncode({'name': 'TyLogVault', 'version': 5}));
      await File('${other.path}/photo.jpg').writeAsBytes([1, 2, 3]);
      await Directory('${broken.path}/.anthorum').create();
      await File(
        '${broken.path}/.anthorum/settings.json',
      ).writeAsString('{bad');

      expect(
        (await inspectVaultStorage(LocalVaultStorage(empty))).kind,
        VaultStorageKind.empty,
      );
      expect(
        (await inspectVaultStorage(LocalVaultStorage(valid))).kind,
        VaultStorageKind.validVault,
      );
      expect(
        (await inspectVaultStorage(LocalVaultStorage(other))).kind,
        VaultStorageKind.nonVault,
      );
      expect(
        (await inspectVaultStorage(LocalVaultStorage(broken))).kind,
        VaultStorageKind.incompatibleVault,
      );

      await expectLater(
        initializeVaultStorage(
          LocalVaultStorage(other),
          managedFiles: const {},
          currentHelper: '',
          legacyHelper: '',
        ),
        throwsStateError,
      );
      expect(await File('${other.path}/photo.jpg').readAsBytes(), [1, 2, 3]);
      expect(await Directory('${other.path}/daily').exists(), isFalse);
    },
  );

  test('a vault whose making was cut off is made again', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_cut_off_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    // The app was closed after the folders and before the marker.
    for (final path in AnthorumVaultPaths.directories) {
      await storage.createDirectory(path);
    }
    expect((await inspectVaultStorage(storage)).kind, VaultStorageKind.empty);

    // One file of a person, and it is not ours to fill.
    final note = File('${root.path}/notes/mine.txt');
    await note.writeAsString('mine');
    expect(
      (await inspectVaultStorage(storage)).kind,
      VaultStorageKind.nonVault,
    );
    await note.delete();
    final other = await Directory('${root.path}/Holiday').create();
    expect(
      (await inspectVaultStorage(storage)).kind,
      VaultStorageKind.nonVault,
    );
    await other.delete();
    expect((await inspectVaultStorage(storage)).kind, VaultStorageKind.empty);
  });
}
