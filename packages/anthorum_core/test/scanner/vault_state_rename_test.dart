import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  setUp(() async => root = await Directory.systemTemp.createTemp('state-'));
  tearDown(() => root.delete(recursive: true));

  test('a .tylog vault opens as .anthorum after one rename', () async {
    File('${root.path}/.tylog/settings.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"name":"TyLogVault","version":5}');
    File('${root.path}/.tylog/undo/1/notes/a.typ')
      ..createSync(recursive: true)
      ..writeAsStringSync('a');
    final storage = LocalVaultStorage(root);
    final inspection = await inspectVaultStorage(storage);
    expect(inspection.kind, VaultStorageKind.validVault);
    expect(Directory('${root.path}/.tylog').existsSync(), isFalse);
    expect(
      File('${root.path}/.anthorum/undo/1/notes/a.typ').readAsStringSync(),
      'a',
    );
    expect(await adoptLegacyVaultState(storage), isFalse);
  });

  test('files already in .anthorum win when both exist', () async {
    File('${root.path}/.anthorum/settings.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('new');
    File('${root.path}/.tylog/settings.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('old');
    File('${root.path}/.tylog/sync_state.json').writeAsStringSync('{}');
    final storage = LocalVaultStorage(root);
    expect(await adoptLegacyVaultState(storage), isTrue);
    // The other one is kept beside it.
    expect(
      File(
        '${root.path}/.anthorum/undo/before-rename/settings.json',
      ).readAsStringSync(),
      'old',
    );
    expect(
      File('${root.path}/.anthorum/settings.json').readAsStringSync(),
      'new',
    );
    expect(File('${root.path}/.anthorum/sync_state.json').existsSync(), isTrue);
    expect(Directory('${root.path}/.tylog').existsSync(), isFalse);
  });

  test('an old sync-exclude file gains .anthorum once', () async {
    const old = '\n# Written by TyLog. Device-local caches.\n_index\n.tylog\n';
    File('${root.path}/.sync-exclude.lst').writeAsStringSync(old);
    final storage = LocalVaultStorage(root);
    await writeSyncExcludes(storage);
    await writeSyncExcludes(storage);
    expect(
      File('${root.path}/.sync-exclude.lst').readAsStringSync(),
      '$old.anthorum\n',
    );
  });
}
