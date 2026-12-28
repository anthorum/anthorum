import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef _note(
  String kind,
  String path, {
  Map<String, Object?> properties = const {},
  List<String> tags = const [],
}) => NoteRef(
  id: path,
  path: path,
  title: path,
  kind: kind,
  outgoingLinks: const [],
  properties: properties,
  tags: tags,
);

void main() {
  test('names what a vault already uses (CX.2, SIM.4)', () {
    expect(
      extensionsUsed([
        _note('daily', 'daily/2026/12/2026-12-15.typ'),
        _note('article', 'articles/a.typ'),
        _note('equipment', 'notes/records/equipment/x.typ'),
        _note('news-item', 'notes/records/news-item/n.typ'),
        _note(
          'person',
          'notes/anna.typ',
          properties: {'parents': '[[ana|Ana Example]]'},
        ),
        _note('note', 'notes/repo.typ', properties: {'github': 'owner/repo'}),
        _note('note', 'notes/words.typ', tags: [flashcardTag]),
      ]),
      {'research', 'web', 'olt', 'news', 'family', 'dev', 'flashcards'},
    );
  });

  test('a journal-only vault uses nothing', () {
    expect(
      extensionsUsed([
        _note('daily', 'daily/2026/12/2026-12-15.typ'),
        _note(
          'person',
          'notes/mara.typ',
          properties: {'email': 'mara@example.org'},
        ),
      ]),
      isEmpty,
    );
  });

  test('AI settings count once they name a server or a model', () {
    expect(aiIsSetUp(null), isFalse);
    expect(
      aiIsSetUp({
        'connections': <Object>[],
        'tasks': {
          'transcribe': {'quality': 'best'},
        },
      }),
      isFalse,
    );
    expect(
      aiIsSetUp({
        'connections': [
          {'id': 'home'},
        ],
      }),
      isTrue,
    );
    expect(
      aiIsSetUp({
        'tasks': {
          'transcribe': {'model': 'small'},
        },
      }),
      isTrue,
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

  test('a choice by hand wins over what the vault holds', () {
    bool on(Map<String, bool> choices, String id) =>
        extensionOn(choices, id, used: {id});
    expect(on(const {}, 'family'), isTrue);
    expect(on(const {'family': false}, 'family'), isFalse);
    // These two have a switch only.
    expect(on(const {}, 'dev'), isFalse);
    expect(on(const {}, 'olt'), isFalse);
    expect(on(const {'dev': true}, 'dev'), isTrue);
  });

  test('a choice can be taken back', () async {
    final root = await Directory.systemTemp.createTemp('ext-back');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await writeExtensionChoice(storage, 'family', false);
    await writeExtensionChoice(storage, 'family', null);
    expect(await readExtensionChoices(storage), isEmpty);
  });

  test('marking a new vault makes no choice for it', () async {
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
}
