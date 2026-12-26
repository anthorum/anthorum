import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

/// The vault commonly lives inside `~/Nextcloud`, and the desktop client
/// uploads whatever it finds there — including the search index, which
/// tokenises whole note bodies and so carries note text.
///
/// The app wrote this file; `initializeVaultStorage` did not. So the CLI, the
/// context most likely to be pointed at a desktop vault inside a synced folder,
/// was the one that never got it.
void main() {
  late Directory root;
  late LocalVaultStorage storage;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('anthorum_excludes_');
    storage = LocalVaultStorage(root);
  });
  tearDown(() => root.delete(recursive: true));

  test('a list that could not be written is reported (26.7)', () async {
    expect(await writeSyncExcludes(storage), isNull);
    await root.delete(recursive: true);
    await File(root.path).writeAsString('a file, not a folder');
    expect(await writeSyncExcludes(storage), isNotNull);
  });

  test('the one who opens the vault hears of it', () async {
    await storage.writeText(AnthorumVaultPaths.settings, '{"version":5}');
    await Directory('${root.path}/.sync-exclude.lst').create();
    final told = <Object>[];
    await initializeVaultStorage(
      storage,
      managedFiles: {
        for (final path in [
          AnthorumVaultPaths.helper,
          AnthorumVaultPaths.theme,
          AnthorumVaultPaths.export,
        ])
          path: utf8.encode('// $path\n'),
      },
      currentHelper: '',
      legacyHelper: '',
      onSyncExcludesFailed: told.add,
    );
    expect(told, hasLength(1));
  });

  test('an existing exclude list is never overwritten', () async {
    await storage.writeText('.sync-exclude.lst', '# hand written\nmine\n');
    await writeSyncExcludes(storage);

    expect(
      await storage.readText('.sync-exclude.lst'),
      '# hand written\nmine\n',
      reason: "the user's own rules must survive",
    );
  });
}
