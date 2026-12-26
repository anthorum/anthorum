import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

/// A settings file that can't be read is never saved over (AUD.4).
void main() {
  late Directory dir;
  late LocalVaultStorage storage;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('settings-file-');
    storage = LocalVaultStorage(dir);
    await storage.createDirectory('_system/settings');
  });
  tearDown(() => dir.delete(recursive: true));

  Future<DocumentTemplate> template() async {
    await storage.createDirectory('templates/iade');
    await storage.writeText(
      'templates/iade/template.json',
      '{"name":"IADE","main":"main.typ"}',
    );
    await storage.writeText('templates/iade/main.typ', '= Title\n');
    return (await listDocumentTemplates(storage)).single;
  }

  final savers = <String, Future<void> Function()>{
    aiSettingsFile: () => installAiSettingsPiece(storage, 'pack', {
      'connections': [
        {'id': 'new', 'label': 'New', 'url': 'http://new/v1'},
      ],
    }),
    extensionSettingsPath: () => writeExtensionChoice(storage, 'dev', true),
    kTypstProjectsPath: () async =>
        createDocumentFromTemplate(storage, await template(), name: 'New'),
  };
  for (final MapEntry(key: path, value: save) in savers.entries) {
    test('$path stays as it is when it cannot be read', () async {
      const text = '[{"mine": tru';
      await storage.writeText(path, text);
      await expectLater(save(), throwsA(anything));
      expect(await storage.readText(path), text);
      expect(await storage.exists('projects/new'), isFalse);
    });
  }

  test('a new document keeps entries this version cannot use', () async {
    await storage.writeText(
      kTypstProjectsPath,
      '[{"root":"projects/a","main":"m.typ","later":1},{"odd":true}]',
    );
    await createDocumentFromTemplate(storage, await template(), name: 'New');
    final list = jsonDecode(await storage.readText(kTypstProjectsPath)) as List;
    expect(list, hasLength(3));
    expect(list.first, containsPair('later', 1));
    expect(list[1], {'odd': true});
  });
}
