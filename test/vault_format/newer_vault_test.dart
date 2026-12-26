import 'dart:convert';
import 'dart:io';

import 'package:anthorum_ui/anthorum_home.dart';
import 'package:anthorum_ui/error_text.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

/// A vault that a newer version converted is not touched (AUD.26).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('newer-vault');
  });
  tearDown(() => deleteTempDir(root));

  Map<String, String> files() => {
    for (final entry in root.listSync(recursive: true))
      entry.path: entry is File ? base64Encode(entry.readAsBytesSync()) : '',
  };

  test('opening it writes nothing and says to update', () async {
    final vault = Vault(root);
    await vault.ensureCreated();
    await vault.saveNote('notes/a.typ', 'My words');
    File(
      '${root.path}/$vaultFormatPath',
    ).writeAsStringSync('{"format": ${vaultFormat + 1}}');
    // As a newer version may leave them: this one would "repair" both.
    File('${root.path}/${Vault.helperPath}').writeAsStringSync('newer');
    File('${root.path}/${Vault.themePath}').deleteSync();
    final before = files();

    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    );
    addTearDown(controller.dispose);
    await controller.openVault(
      VaultEntry(id: 'mine', name: 'Mine', path: root.path),
    );
    expect(controller.vault, isNull);
    expect(controller.status, contains('Update Anthorum'));
    expect(files(), before);
    expect((await findNotesFolder(root.path)).notes, root.path);
  });

  test('the reason survives in plain words', () {
    expect(
      errorText(NewerVaultFormat(9), doing: 'open the vault'),
      startsWith('Could not open the vault. A newer version of Anthorum'),
    );
  });

  test('a phone folder is guarded too', () async {
    final written = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AndroidTreeVaultStorage.channel, (
      call,
    ) async {
      switch (call.method) {
        case 'existsNow':
          return true;
        case 'readNow':
          return utf8.encode('{"format": ${vaultFormat + 1}}');
      }
      written.add(call.method);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        AndroidTreeVaultStorage.channel,
        null,
      ),
    );
    final storage = AndroidTreeVaultStorage(uri: 'content://newer', name: 'n');
    for (final change in [
      () => storage.writeText('notes/a.typ', 'x'),
      () => storage.appendBytes('notes/a.typ', [1]),
      () => storage.delete('notes/a.typ'),
      () => storage.createDirectory('new'),
      () => storage.deleteEmptyDirectory('notes'),
    ]) {
      await expectLater(change(), throwsA(isA<NewerVaultFormat>()));
    }
    expect(written, isEmpty);
  });
}
