import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

import '../../bin/mcp.dart' show callMcpTool;
import '../support/search_questions.dart';

void main() {
  late Directory vault;

  Future<void> write(String path, String text) async {
    final file = File('${vault.path}/$path');
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  Future<List<String>> search(String query, {NoteLookup? lookup}) async {
    final result =
        await callMcpTool(vault, {
              'name': 'search',
              'arguments': {'query': query, 'limit': 100},
            }, lookup: lookup)
            as Map;
    expect(result['isError'], isNot(true), reason: '$result');
    final rows = jsonDecode((result['content'] as List).first['text']) as List;
    return [for (final row in rows) row['path'] as String];
  }

  Future<Map<String, (int, DateTime)>> files() async => {
    await for (final entry in vault.list(recursive: true))
      if (entry is File)
        entry.path: (await entry.length(), await entry.lastModified()),
  };

  setUp(() async {
    vault = await Directory.systemTemp.createTemp('agent_search_');
    addTearDown(() => vault.delete(recursive: true));
    await write('.anthorum/settings.json', '{"version":5}');
    for (final MapEntry(key: path, value: source) in searchPages.entries) {
      await write(path, source);
    }
  });

  test('an agent gets the pages of the app, and nothing is written', () async {
    final storage = LocalVaultStorage(vault);
    final index = await scanVaultStorage(storage);
    final app = await PkmsSearchIndex.buildStorage(storage, index);
    final before = await files();
    final lookup = NoteLookup(vault);
    for (final MapEntry(key: question, value: first)
        in searchQuestions.entries) {
      final found = await search(question, lookup: lookup);
      expect(found.first, first, reason: question);
      expect(found, {
        for (final hit in app.search(question, someWords: true)) hit.path,
      }, reason: question);
    }
    expect(await files(), before);
  });

  test("the app's saved files are used, with what changed since", () async {
    final storage = LocalVaultStorage(vault);
    final index = await scanVaultStorage(storage);
    await storage.writeBytes(
      AnthorumVaultPaths.index,
      encodeVaultIndexBytes(index),
    );
    await (await PkmsSearchIndex.buildStorage(
      storage,
      index,
    )).saveStorage(storage, AnthorumVaultPaths.searchIndex);
    await write('notes/new.typ', 'A walrus on the ice');
    final before = await files();
    expect(await search('walrus'), ['notes/new.typ']);
    expect(await search('pumpkin soup'), contains('notes/recipe.typ'));
    // A damaged search file is no reason to fail, or to touch it.
    await write(AnthorumVaultPaths.searchIndex, 'not a search file');
    expect(await search('walrus'), ['notes/new.typ']);
    expect((await files()).keys, before.keys);
  });

  test(
    'a page with only some of the words says so, after the others',
    () async {
      await write('notes/one.typ', 'The walrus sleeps on the ice.');
      await write('notes/two.typ', 'The walrus sleeps.');
      final result =
          await callMcpTool(vault, {
                'name': 'search',
                'arguments': {'query': 'walrus sleeps ice'},
              })
              as Map;
      final rows =
          jsonDecode((result['content'] as List).first['text']) as List;
      expect(
        [for (final row in rows) (row['path'], row['some_words'])],
        [('notes/one.typ', null), ('notes/two.typ', true)],
      );
    },
  );

  test('quotes and a question without a result search the files', () async {
    await write('notes/b.typ', '#let total(a, b) = a + b\nwalrus ice');
    await write('notes/a.typ', 'ice walrus');
    expect(await search('"total(a, b) ="'), ['notes/b.typ']);
    expect(await search('"Walrus ice"'), ['notes/b.typ']);
    expect(
      await search('walrus ice'),
      unorderedEquals(['notes/a.typ', 'notes/b.typ']),
    );
    expect(await search('alrus'), ['notes/a.typ', 'notes/b.typ']);
    expect(await search('"no such text"'), isEmpty);
  });
}
