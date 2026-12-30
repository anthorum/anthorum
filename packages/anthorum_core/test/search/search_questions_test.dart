import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

import '../support/search_questions.dart';

void main() {
  late Directory root;
  late LocalVaultStorage storage;
  late VaultIndex vault;
  late PkmsSearchIndex index;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('search_questions_');
    storage = LocalVaultStorage(root);
    for (final MapEntry(key: path, value: source) in searchPages.entries) {
      final file = File('${root.path}/$path');
      await file.parent.create(recursive: true);
      await file.writeAsString(source);
    }
    vault = VaultIndex(
      notesByPath: {
        for (final MapEntry(key: path, value: source) in searchPages.entries)
          path: scanNote(path, source),
      },
      backlinksByTarget: const {},
    );
    index = await PkmsSearchIndex.buildStorage(storage, vault);
  });
  tearDownAll(() => root.delete(recursive: true));

  for (final MapEntry(key: question, value: path) in searchQuestions.entries) {
    test('"$question" gives $path first', () {
      expect(index.search(question).firstOrNull?.path, path);
    });
  }

  List<(String, SearchMatch?)> some(String query) => [
    for (final hit in index.search(query, someWords: true))
      (hit.path, hit.matchedIn),
  ];

  test('a whole question finds the page with most of its words', () {
    const question = 'who did we meet at the harbour, was it Maria?';
    expect(index.search(question), isEmpty);
    expect(some(question).first, ('notes/person.typ', SearchMatch.someWords));
  });

  test('a word with another ending finds its page', () {
    expect(index.search('пробежку района'), isEmpty);
    expect(some('пробежку района').first.$1, 'notes/run.typ');
  });

  test('pages with every word come first, one entry for each page', () {
    final hits = some('sync test');
    final every = index.search('sync test').length;
    expect(hits.first.$1, 'notes/sync-test.typ');
    expect(
      hits.indexWhere((hit) => hit.$2 == SearchMatch.someWords),
      anyOf(-1, every),
    );
    expect({for (final hit in hits) hit.$1}, hasLength(hits.length));
  });

  test('one word that is found brings no page with only its beginning', () {
    expect(some('lighting'), hasLength(index.search('lighting').length));
  });

  test('some of the words keep to the chosen tag', () {
    final hits = index.search(
      'which soup has pumpkin and walrus',
      tag: 'recipe',
      someWords: true,
    );
    expect(hits.map((hit) => hit.path), ['notes/recipe.typ']);
    expect(some('walrus xylophone'), isEmpty);
  });

  test('the first folder and the file ending are no words of a page', () {
    expect(index.search('daily typ'), isEmpty);
    expect(index.search('greenhouse'), hasLength(1));
  });

  test('й and и find each other', () {
    expect(index.search('мои').single.path, 'notes/run.typ');
    expect(index.search('раион').single.path, 'notes/run.typ');
  });

  test('a search file of format 6 finds й by и, no page read', () async {
    await index.saveStorage(storage, 'six.gz');
    final file =
        jsonDecode(utf8.decode(gzip.decode(await storage.readBytes('six.gz'))))
            as Map<String, Object?>;
    // Format 6 kept й in its words.
    final words = (file['vocabulary']! as List).cast<String>();
    expect(words, contains('мои'));
    file['version'] = 6;
    file['vocabulary'] = [
      for (final word in words) word == 'мои' ? 'мой' : word,
    ];
    await storage.writeBytes(
      'six.gz',
      gzip.encode(utf8.encode(jsonEncode(file))),
    );
    final loaded = await PkmsSearchIndex.loadStorage(storage, 'six.gz');
    expect(loaded.derivedStale, isTrue, reason: 'written again as format 7');
    expect(loaded.search('мои').single.path, 'notes/run.typ');
    expect(loaded.search('мой').single.path, 'notes/run.typ');
  });

  test('a search file of format 5 answers the same, no page read', () async {
    // Format 5 kept the words as they are written, and no file names.
    final counts = [
      for (final MapEntry(key: path, value: source) in searchPages.entries)
        (vault.notesByPath[path]!, _oldWords(source)),
    ];
    final vocabulary = {
      for (final (_, words) in counts) ...words.keys,
    }.toList();
    await storage.writeBytes(
      'old.gz',
      gzip.encode(
        utf8.encode(
          jsonEncode({
            'version': 5,
            'indexVersion': kVaultIndexVersion,
            'vocabulary': vocabulary,
            'documents': [
              for (final (note, words) in counts)
                [
                  note.path, note.id, note.path, note.title, note.kind, //
                  note.tags, note.aliases,
                  [
                    for (final word in words.keys) vocabulary.indexOf(word),
                    ...words.values,
                  ],
                  note.fingerprint, note.contentHash, null, null, null, //
                ],
            ],
          }),
        ),
      ),
    );
    final loaded = await PkmsSearchIndex.loadStorage(storage, 'old.gz');
    expect(loaded.derivedStale, isTrue, reason: 'written again as format 7');
    expect(loaded.search('acao').single.path, 'notes/plan.typ');
    final reads = _CountingStorage(root);
    final converted = await PkmsSearchIndex.buildStorage(
      reads,
      vault,
      previous: loaded,
    );
    expect(reads.reads, 0);
    for (final MapEntry(key: question, value: path)
        in searchQuestions.entries) {
      // Format 5 cut a word at an accent that is a mark of its own: such a
      // page is found again when its text changes or the index is rebuilt.
      if (path == 'notes/homework.typ') continue;
      expect(
        converted.search(question).firstOrNull?.path,
        path,
        reason: question,
      );
    }
  });
}

/// The words of format 5, copied from the code before format 6.
Map<String, int> _oldWords(String source) {
  final words = <String, int>{};
  void add(String word) => words.update(word, (n) => n + 1, ifAbsent: () => 1);
  final text = source.toLowerCase();
  for (final m in RegExp(r'[\p{L}\p{N}]+', unicode: true).allMatches(text)) {
    add(m[0]!);
  }
  for (final m in RegExp(r'\d+(?:[-./:]\d+)+').allMatches(text)) {
    add('~${m[0]!.replaceAll(RegExp(r'[-./:]'), '-')}');
  }
  return words;
}

class _CountingStorage extends LocalVaultStorage {
  _CountingStorage(super.root);
  int reads = 0;

  @override
  Future<String> readText(String path) {
    reads++;
    return super.readText(path);
  }
}
