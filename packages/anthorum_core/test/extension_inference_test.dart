import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

({String kind, String path, Iterable<String> properties}) _note(
  String kind,
  String path, [
  List<String> properties = const [],
]) => (kind: kind, path: path, properties: properties);

void main() {
  test('infers what a vault already uses (CX.2)', () {
    expect(
      inferExtensions(
        notes: [
          _note('daily', 'daily/2026/12/2026-12-15.typ'),
          _note('article', 'articles/a.typ'),
          _note('equipment', 'notes/records/equipment/x.typ'),
          _note('news-item', 'notes/records/news-item/n.typ'),
          _note('person', 'notes/anna.typ', ['parents']),
          _note('note', 'notes/repo.typ', ['github']),
        ],
        hasAiSettings: true,
      ),
      {'research', 'olt', 'news', 'family', 'dev', 'ai'},
    );
  });

  test('a journal-only vault infers nothing', () {
    expect(
      inferExtensions(
        notes: [
          _note('daily', 'daily/2026/12/2026-12-15.typ'),
          _note('person', 'notes/mara.typ', ['email']),
        ],
      ),
      isEmpty,
    );
  });

  test('applying keeps explicit choices and runs once', () async {
    final root = await Directory.systemTemp.createTemp('ext-infer');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await writeExtensionChoice(storage, 'olt', false);
    expect(await extensionsInferred(storage), isFalse);
    await applyInferredExtensions(storage, {'olt', 'research'});
    final choices = await readExtensionChoices(storage);
    expect(choices, {'olt': false, 'research': true});
    expect(await extensionsInferred(storage), isTrue);
    final json = jsonDecode(await storage.readText(extensionSettingsPath));
    expect(json['inferred'], 1);
  });

  test('extensionOn: core ids are always on', () {
    expect(extensionOn(const {}, 'github'), isTrue);
    expect(extensionOn(const {}, 'research'), isFalse);
    expect(extensionOn(const {'research': true}, 'research'), isTrue);
  });

  test('a new vault keeps the core only, whatever is written later', () async {
    final root = await Directory.systemTemp.createTemp('ext-new');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await applyInferredExtensions(storage, const {});
    expect(await readExtensionChoices(storage), isEmpty);
    expect(await extensionsInferred(storage), isTrue);
  });

  test('only a never-used vault is set to the core alone', () async {
    final dir = await Directory.systemTemp.createTemp('fresh-vault');
    addTearDown(() => dir.delete(recursive: true));
    final storage = LocalVaultStorage(dir);
    await Directory('${dir.path}/_system/settings').create(recursive: true);
    expect(await vaultIsFresh(storage), isTrue);
    // an existing vault opened at first start after an update (0.43.2, PC)
    await Directory('${dir.path}/daily/2026/12').create(recursive: true);
    await File('${dir.path}/daily/2026/12/2026-12-16.typ').writeAsString('x');
    expect(await vaultIsFresh(storage), isFalse);
    await Directory('${dir.path}/daily').delete(recursive: true);
    await File('${dir.path}/$extensionSettingsPath').writeAsString('{}');
    expect(await vaultIsFresh(storage), isFalse);
  });

  test('a page tagged flashcards needs Flashcards', () {
    expect(inferExtensions(notes: [], hasFlashcards: true), {'flashcards'});
  });
}
