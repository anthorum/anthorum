import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

Future<PkmsSearchIndex> _buildIndex(
  Directory root,
  Map<String, String> notes,
) async {
  final storage = LocalVaultStorage(root);
  // scanVaultStorage only needs the files to exist on disk, so fixtures
  // write directly instead of through storage.writeText's atomic (fsync'd
  // write + rename) path -- correct for real vault saves, but at 10k+
  // notes the per-file fsync makes fixture setup slow enough to flirt
  // with `dart test`'s 30s default timeout on CI's slower disk.
  final notesDir = await Directory('${root.path}/notes').create();
  for (final entry in notes.entries) {
    await File('${notesDir.path}/${entry.key}.typ').writeAsString(entry.value);
  }
  final vault = await scanVaultStorage(storage);
  return PkmsSearchIndex.buildStorage(storage, vault);
}

String _note({
  required String id,
  required String title,
  List<String> aliases = const [],
}) =>
    '#show: tylog.note.with(id: "$id", title: "$title", aliases: (${aliases.map((value) => '"$value"').join(', ')}))\n'
    'Body of $title.';

Future<Map<String, Object?>> _readSearchJson(VaultStorage storage) async =>
    jsonDecode(
          utf8.decode(
            gzip.decode(await storage.readBytes('_index/search-index.json.gz')),
          ),
        )
        as Map<String, Object?>;

Future<void> _writeSearchJson(
  VaultStorage storage,
  Map<String, Object?> json,
) => storage.writeBytes(
  '_index/search-index.json.gz',
  gzip.encode(utf8.encode(jsonEncode(json))),
);

void main() {
  test('T38 a result shows the note title; only a note without any title '
      'falls back to its file name', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_search_t38_');
    addTearDown(() => root.delete(recursive: true));
    final index = await _buildIndex(root, {
      'file-name-one': _note(id: 'one', title: 'Real Title Words'),
      'current': 'Original words only',
    });
    final titled = index.search('Real Title Words').single;
    expect(titled.path, 'notes/file-name-one.typ');
    expect(titled.title, 'Real Title Words');
    // The fixture of the reported tile: no title anywhere in the file, so
    // the index holds no title but the file name.
    expect(index.search('Original').single.title, 'current');
  });

  test('an exact alias ranks first and every row says why it matched '
      '(1197)', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_search_why_');
    addTearDown(() => root.delete(recursive: true));
    final index = await _buildIndex(root, {
      'lighting': _note(
        id: 'lighting',
        title: 'Lighting',
        aliases: ['Light', 'Lights'],
      ),
      'home': _note(id: 'home', title: 'Home Lights NL Lighting Collection'),
      'selfie':
          '#show: tylog.note.with(id: "selfie", title: "Office Selfie")\n'
          'A desk under a lightstrip.',
    });

    final results = index.search('Lights');
    expect(results.first.id, 'lighting');
    expect(results.first.matchedAlias, 'Lights');
    for (final result in results) {
      expect(result.matchedIn, isNotNull, reason: result.title);
    }
    // The title `Lighting` also contains `light`, but the row ranks first
    // because of the exact alias, so that is the reason it shows (W45.35).
    final light = index.search('Light').first;
    expect(light.id, 'lighting');
    expect(light.matchedIn, SearchMatch.alias);
    expect(light.matchedAlias, 'Light');
  });

  test('search results retain the reason they matched', () async {
    final root = await Directory.systemTemp.createTemp(
      'anthorum_search_reason_',
    );
    addTearDown(() => root.delete(recursive: true));
    final index = await _buildIndex(root, {
      'id-note': _note(id: 'exact-id', title: 'Exact Title'),
      'alias-note': _note(
        id: 'alias-id',
        title: 'Other Note',
        aliases: ['Known Alias'],
      ),
      'body-note':
          '#show: tylog.note.with(id: "body-id", title: "Body Note")\n'
          'Distinctive quasarword appears only here.',
    });

    expect(index.search('Exact Title').single.matchedIn, SearchMatch.title);
    final aliasResult = index.search('known alias').single;
    expect(aliasResult.matchedIn, SearchMatch.alias);
    expect(aliasResult.matchedAlias, 'Known Alias');
    final textResult = index.search('quasarword').single;
    expect(textResult.matchedIn, SearchMatch.text);
    expect(textResult.textHits, greaterThanOrEqualTo(1));
    expect(index.search('EXACT-ID').single.matchedIn, SearchMatch.id);
  });

  test('a one-letter prefix counts every matching word, and fast', () async {
    final root = await Directory.systemTemp.createTemp(
      'anthorum_search_prefix_',
    );
    addTearDown(() => root.delete(recursive: true));
    // Many distinct words starting with "a": the prefix matches thousands of
    // vocabulary terms, which once cost one binary search per term per note.
    final index = await _buildIndex(root, {
      for (var n = 0; n < 300; n++)
        'n$n':
            '#show: tylog.note.with(id: "n$n", title: "Note $n")\n'
            '${[for (var w = 0; w < 40; w++) 'a${n}x$w'].join(' ')} '
            '${n == 7 ? 'apple apple apple' : ''} zebra',
    });
    final watch = Stopwatch()..start();
    final hits = index.search('a', limit: 1000);
    expect(watch.elapsedMilliseconds, lessThan(2000));
    expect(hits, hasLength(300));
    // 40 unique a-words each, plus three "apple" in note 7.
    final byId = {for (final hit in hits) hit.id: hit.textHits};
    expect(byId['n7'], 43);
    expect(byId['n8'], 40);
    expect(index.search('apple').single.textHits, 3);
  });

  test('title prefix outranks arbitrarily many body hits', () async {
    final root = await Directory.systemTemp.createTemp(
      'anthorum_search_title_',
    );
    addTearDown(() => root.delete(recursive: true));
    final repeated = List.filled(1200, 'agri-edge').join(' ');
    final index = await _buildIndex(root, {
      'thesis':
          '#show: tylog.note.with(id: "thesis", title: "Agri-Edge Circular Framework: A Modular Digital Twin")\n'
          'agri-edge',
      'article':
          '#show: tylog.note.with(id: "article", title: "Unrelated article")\n$repeated',
    });

    expect(index.search('agri-edge').first.id, 'thesis');
  });

  test(
    'a derive-only index bump refreshes metadata without re-reading notes',
    () async {
      // Documents are cached against a note's content hash, so a bump that
      // changes tags without touching a byte of any note left search holding
      // pre-fold spellings forever - silently disagreeing with the index it was
      // built from. The file-format version cannot catch it.
      final root = await Directory.systemTemp.createTemp(
        'anthorum_search_ver_',
      );
      addTearDown(() => root.delete(recursive: true));
      final storage = LocalVaultStorage(root);
      await storage.writeText('notes/a.typ', 'alpha beta');
      VaultIndex indexWith(List<String> tags) => VaultIndex(
        notesByPath: {
          'notes/a.typ': NoteRef(
            id: 'a',
            path: 'notes/a.typ',
            title: 'Alpha',
            tags: tags,
            contentHash: 'h1',
            outgoingLinks: const [],
          ),
        },
        backlinksByTarget: const {},
      );
      final index = indexWith(const ['Old-Spelling']);
      final built = await PkmsSearchIndex.buildStorage(storage, index);
      await built.saveStorage(storage, '_index/search-index.json.gz');

      // Rewrite the stamp as an older derivation, as an upgrade would leave it.
      final raw =
          jsonDecode(
                utf8.decode(
                  gzip.decode(
                    await storage.readBytes('_index/search-index.json.gz'),
                  ),
                ),
              )
              as Map<String, Object?>;
      expect(raw['indexVersion'], kVaultIndexVersion);
      raw['indexVersion'] = kVaultIndexVersion - 1;
      await storage.writeBytes(
        '_index/search-index.json.gz',
        gzip.encode(utf8.encode(jsonEncode(raw))),
      );

      final reloaded = await PkmsSearchIndex.loadStorage(
        storage,
        '_index/search-index.json.gz',
      );
      expect(reloaded.derivedStale, isTrue);
      // The note file is gone: a rebuild that re-read it would lose the
      // document, so finding it proves the terms were reused.
      await storage.delete('notes/a.typ');
      final rebuilt = await PkmsSearchIndex.buildStorage(
        storage,
        indexWith(const ['new-spelling']),
        previous: reloaded,
      );
      expect(rebuilt.derivedStale, isFalse);
      expect(rebuilt.search('alpha').map((r) => r.path), ['notes/a.typ']);
      expect(rebuilt.search('alpha', tag: 'new-spelling').map((r) => r.path), [
        'notes/a.typ',
      ], reason: 'tags come from the current index, not the stale file');
      expect(rebuilt.search('alpha', tag: 'Old-Spelling'), isEmpty);
    },
  );

  test('packed save/load preserves 50 generated search results', () async {
    final root = await Directory.systemTemp.createTemp(
      'anthorum_search_packed_',
    );
    addTearDown(() => root.delete(recursive: true));
    final built = await _buildIndex(root, {
      for (var i = 0; i < 240; i++)
        'n$i':
            '#show: tylog.note.with(id: "n$i", title: "Project ${i % 17} note $i", tags: ("tag${i % 9}",))\n'
            'Shared corpus term${i % 13} project${i % 17} unique$i.',
    });
    final storage = LocalVaultStorage(root);
    await built.saveStorage(storage, '_index/search-index.json.gz');
    final loaded = await PkmsSearchIndex.loadStorage(
      storage,
      '_index/search-index.json.gz',
    );

    List<List<Object?>> signature(List<PkmsSearchResult> results) => [
      for (final result in results)
        [
          result.id,
          result.path,
          result.title,
          result.kind,
          result.tags,
          result.score,
          result.snippet,
        ],
    ];

    for (var i = 0; i < 50; i++) {
      final query = i.isEven
          ? 'project${i % 17} term${i % 13}'
          : 'unique${i % 23}';
      expect(
        signature(loaded.search(query, limit: 100)),
        signature(built.search(query, limit: 100)),
        reason: 'packed index changed results for "$query"',
      );
    }
  });

  test('rejects corrupt packed v4 postings and maintenance rebuilds', () async {
    final corruptions = <String, void Function(Map<String, Object?>)>{
      'truncated frequencies': (json) {
        final documents = (json['documents'] as List).cast<List<Object?>>();
        final terms = (documents.first[7] as Map).cast<String, Object?>();
        final bytes = base64Decode(terms['frequencies'] as String);
        terms['frequencies'] = base64Encode(bytes.sublist(0, bytes.length - 2));
      },
      'unsorted ids': (json) {
        final documents = (json['documents'] as List).cast<List<Object?>>();
        final terms = (documents.first[7] as Map).cast<String, Object?>();
        final bytes = Uint8List.fromList(base64Decode(terms['ids'] as String));
        final ids = Uint32List.view(bytes.buffer);
        ids[1] = ids[0];
        terms['ids'] = base64Encode(bytes);
      },
      'id beyond vocabulary': (json) {
        final documents = (json['documents'] as List).cast<List<Object?>>();
        final terms = (documents.first[7] as Map).cast<String, Object?>();
        final bytes = Uint8List.fromList(base64Decode(terms['ids'] as String));
        final ids = Uint32List.view(bytes.buffer);
        ids[0] = (json['vocabulary'] as List).length;
        terms['ids'] = base64Encode(bytes);
      },
    };

    for (final entry in corruptions.entries) {
      final root = await Directory.systemTemp.createTemp(
        'anthorum_search_bad_',
      );
      addTearDown(() => root.delete(recursive: true));
      final storage = LocalVaultStorage(root);
      await storage.writeText('notes/a.typ', _note(id: 'a', title: 'Alpha'));
      await storage.writeText('notes/b.typ', _note(id: 'b', title: 'Beta'));
      final vault = await scanVaultStorage(storage);
      final valid = await PkmsSearchIndex.buildStorage(storage, vault);
      await valid.saveStorage(storage, '_index/search-index.json.gz');
      final json = await _readSearchJson(storage);
      entry.value(json);
      await _writeSearchJson(storage, json);

      expect(
        () =>
            PkmsSearchIndex.loadStorage(storage, '_index/search-index.json.gz'),
        throwsA(isA<FormatException>()),
        reason: entry.key,
      );

      final maintenance = VaultMaintenance(storage, publishDonor: false);
      // Loading a corrupt body answers empty and drops the file, so the
      // header-only validity check then reports it missing.
      expect(
        (await maintenance.loadSearch()).search('Alpha'),
        isEmpty,
        reason: entry.key,
      );
      expect(
        await maintenance.hasValidSearchFile(),
        isFalse,
        reason: entry.key,
      );
      final rebuilt = await maintenance.buildSearch(vault);
      expect(rebuilt.search('Alpha'), isNotEmpty, reason: entry.key);
      expect(rebuilt.search('Beta'), isNotEmpty, reason: entry.key);
    }
  });

  // The scanner re-stamps every warm note's fingerprint to the new mtime, so
  // keying this cache on the fingerprint meant a sync that only moved
  // timestamps invalidated the WHOLE corpus: the scanner correctly reused every
  // note via its content hash while this index re-read, re-tokenised and
  // re-posted all of it. Measured on a real device as a "warm" scan that still
  // burned ten minutes at full CPU.
  test('touching mtimes does not invalidate the search index', () async {
    final root = await Directory.systemTemp.createTemp(
      'anthorum_search_mtime_',
    );
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    final notesDir = await Directory('${root.path}/notes').create();
    for (var i = 0; i < 5; i++) {
      await File(
        '${notesDir.path}/n$i.typ',
      ).writeAsString(_note(id: 'n$i', title: 'Note $i'));
    }

    final first = await PkmsSearchIndex.buildStorage(
      storage,
      await scanVaultStorage(storage),
    );

    // Move every mtime without changing a byte — exactly what a sync does.
    for (final file in notesDir.listSync().whereType<File>()) {
      file.setLastModifiedSync(DateTime.now().add(const Duration(hours: 1)));
    }

    var reread = 0;
    await PkmsSearchIndex.buildStorage(
      storage,
      await scanVaultStorage(storage),
      previous: first,
      onProgress: (done, total) => reread = total,
    );

    expect(
      reread,
      0,
      reason: 'identical bytes must not be re-tokenised because mtime moved',
    );
  });
  // The warm rebuild used to reconstruct (and re-save) 107k posting sets even
  // when every document hit the cache. Returning the previous instance lets
  // the worker skip both the posting rebuild and the multi-megabyte
  // re-encode/re-write.
  test('a fully-cached rebuild returns the previous instance', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_search_same_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    final notesDir = await Directory('${root.path}/notes').create();
    for (var i = 0; i < 3; i++) {
      await File(
        '${notesDir.path}/n$i.typ',
      ).writeAsString(_note(id: 'n$i', title: 'Note $i'));
    }

    final vault = await scanVaultStorage(storage);
    final first = await PkmsSearchIndex.buildStorage(storage, vault);
    final second = await PkmsSearchIndex.buildStorage(
      storage,
      await scanVaultStorage(storage, previous: vault),
      previous: first,
    );
    expect(
      identical(second, first),
      isTrue,
      reason: 'no misses and an unchanged document set must reuse previous',
    );

    // Any content change must still produce a fresh index.
    await File(
      '${notesDir.path}/n0.typ',
    ).writeAsString(_note(id: 'n0', title: 'Renamed'));
    final third = await PkmsSearchIndex.buildStorage(
      storage,
      await scanVaultStorage(storage),
      previous: second,
    );
    expect(identical(third, second), isFalse);
    expect(third.search('Renamed'), isNotEmpty);
  });

  // The identity early-out now runs *before* task/attachment docs are built
  // (they were re-tokenised every rebuild and then discarded). A deletion must
  // still invalidate: fewer note docs than before means a real rebuild.
  test('deleting a note invalidates the cached index', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_search_del_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    final notesDir = await Directory('${root.path}/notes').create();
    for (var i = 0; i < 3; i++) {
      await File(
        '${notesDir.path}/n$i.typ',
      ).writeAsString(_note(id: 'n$i', title: 'Note $i'));
    }
    final first = await PkmsSearchIndex.buildStorage(
      storage,
      await scanVaultStorage(storage),
    );
    expect(first.search('Note 1'), isNotEmpty);

    await File('${notesDir.path}/n1.typ').delete();
    final second = await PkmsSearchIndex.buildStorage(
      storage,
      await scanVaultStorage(storage),
      previous: first,
    );

    expect(identical(second, first), isFalse);
    expect(second.search('Note 1'), isEmpty);
  });

  group('searchPrefix', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('anthorum_search_prefix_');
    });

    tearDown(() => root.delete(recursive: true));

    test('empty prefix returns no results', () async {
      final index = await _buildIndex(root, {
        'a': _note(id: 'a', title: 'Alpha'),
      });

      expect(index.searchPrefix(''), isEmpty);
      expect(index.searchPrefix('   '), isEmpty);
    });

    test('matches by title prefix, case-insensitively', () async {
      final index = await _buildIndex(root, {
        'fabricio': _note(id: 'fabricio', title: 'FabricioMardel'),
        'other': _note(id: 'other', title: 'Someone Else'),
      });

      final results = index.searchPrefix('fab');

      expect(results, hasLength(1));
      expect(results.single.title, 'FabricioMardel');
    });

    test('matches by id prefix', () async {
      final index = await _buildIndex(root, {
        'proj-alpha': _note(id: 'proj-alpha', title: 'Alpha Project'),
      });

      final results = index.searchPrefix('proj-a');

      expect(results, hasLength(1));
      expect(results.single.id, 'proj-alpha');
    });

    test('matches by alias prefix', () async {
      final index = await _buildIndex(root, {
        'fabricio': _note(
          id: 'fabricio',
          title: 'Fabricio Mardel',
          aliases: ['Nando', 'FM'],
        ),
      });

      final results = index.searchPrefix('nan');

      expect(results, hasLength(1));
      expect(results.single.title, 'Fabricio Mardel');
    });

    test('respects the limit', () async {
      final index = await _buildIndex(root, {
        for (var i = 0; i < 20; i++) 'n$i': _note(id: 'n$i', title: 'Match $i'),
      });

      final results = index.searchPrefix('match', limit: 5);

      expect(results, hasLength(5));
    });

    test(
      'ranks exact title match above title prefix above alias/id prefix',
      () async {
        final index = await _buildIndex(root, {
          'exact': _note(id: 'exact', title: 'Fab'),
          'title-prefix': _note(id: 'title-prefix', title: 'FabricioMardel'),
          'alias-prefix': _note(
            id: 'alias-prefix',
            title: 'Someone',
            aliases: ['Fab the Great'],
          ),
          'id-prefix': _note(id: 'fab-project', title: 'Unrelated'),
        });

        final results = index.searchPrefix('fab');

        expect(results.map((result) => result.title).toList(), [
          'Fab',
          'FabricioMardel',
          'Someone',
          'Unrelated',
        ]);
      },
    );

    test('does not match a non-prefix substring', () async {
      final index = await _buildIndex(root, {
        'a': _note(id: 'a', title: 'The Great Fabricio'),
      });

      expect(index.searchPrefix('fab'), isEmpty);
    });

    test('a prefix query over 10k documents stays fast', () async {
      final notes = <String, String>{
        for (var i = 0; i < 10000; i++)
          'n$i': _note(id: 'n$i', title: 'Note $i'),
        'fabricio': _note(id: 'fabricio', title: 'FabricioMardel'),
      };
      final index = await _buildIndex(root, notes);

      final stopwatch = Stopwatch()..start();
      final results = index.searchPrefix('Fab');
      stopwatch.stop();

      expect(results, hasLength(1));
      expect(results.single.title, 'FabricioMardel');
      expect(stopwatch.elapsed, lessThan(const Duration(milliseconds: 50)));
    });
  });

  test('unknown query does not return every note', () async {
    final dir = await Directory.systemTemp.createTemp(
      'anthorum_search_unknown_',
    );
    addTearDown(() => dir.delete(recursive: true));
    await Directory('${dir.path}/notes').create();
    await File('${dir.path}/notes/unrelated.typ').writeAsString(
      '#show: tylog.note.with(title: "Unrelated")\n\nBlender project notes',
    );
    final index = VaultIndex(
      notesByPath: {
        'notes/unrelated.typ': const NoteRef(
          id: 'unrelated',
          path: 'notes/unrelated.typ',
          title: 'Unrelated',
          outgoingLinks: [],
          fingerprint: 'unrelated',
        ),
      },
      backlinksByTarget: const {},
    );
    final search = await PkmsSearchIndex.buildStorage(
      LocalVaultStorage(dir),
      index,
    );

    expect(search.search('пробежка'), isEmpty);
  });

  group('number phrases', () {
    test('exact date phrase ranks first inside the same title tier', () async {
      final root = await Directory.systemTemp.createTemp(
        'anthorum_search_num_',
      );
      addTearDown(() => root.delete(recursive: true));
      final scattered = List.filled(
        20,
        'Year 2026. Item 11. Row 12.',
      ).join(' ');
      final index = await _buildIndex(root, {
        'journal':
            '#show: tylog.note.with(id: "journal", title: "2026-11-12")\nDay.',
        'exact':
            '#show: tylog.note.with(id: "exact", title: "Meeting")\nCall on 2026-11-12 with Ana.',
        'scattered':
            '#show: tylog.note.with(id: "scattered", title: "Budget")\n$scattered',
      });

      expect(index.search('2026-11-12').map((r) => r.id), [
        'journal',
        'exact',
        'scattered',
      ]);
      expect(index.search('2026-11-12', limit: 2).map((r) => r.id), [
        'journal',
        'exact',
      ]);
    });

    test('normalizes separators but preserves number order', () async {
      final root = await Directory.systemTemp.createTemp(
        'anthorum_search_num_',
      );
      addTearDown(() => root.delete(recursive: true));
      final index = await _buildIndex(root, {
        'dotted':
            '#show: tylog.note.with(id: "dotted", title: "Dotted")\nDue 12.11.2026.',
        'scattered2':
            '#show: tylog.note.with(id: "scattered2", title: "Apart")\n12 and 11 and 2026 apart',
        'scattered':
            '#show: tylog.note.with(id: "scattered", title: "Aardvark")\nYear 2026. Item 11. Row 12.',
      });

      expect(index.search('12/11/2026').first.id, 'dotted');
      // No phrase match for either: the tie falls to the title, so "Aardvark" (scattered) sorts above "Dotted".
      final ids = index.search('2026-11-12').map((r) => r.id).toList();
      expect(ids.indexOf('scattered'), lessThan(ids.indexOf('dotted')));
    });

    test('matches decimal sequences', () async {
      final root = await Directory.systemTemp.createTemp(
        'anthorum_search_num_',
      );
      addTearDown(() => root.delete(recursive: true));
      final index = await _buildIndex(root, {
        'pi': '#show: tylog.note.with(id: "pi", title: "Pi")\npi is 3.14',
        'apples':
            '#show: tylog.note.with(id: "apples", title: "Fruit")\n3 apples and 14 pears',
      });

      expect(index.search('3.14').first.id, 'pi');
    });

    test('plain queries and a single number keep their existing behavior', () async {
      final root = await Directory.systemTemp.createTemp(
        'anthorum_search_num_',
      );
      addTearDown(() => root.delete(recursive: true));
      final index = await _buildIndex(root, {
        'alpha': '#show: tylog.note.with(id: "alpha", title: "Alpha")\nBody.',
        'beta':
            '#show: tylog.note.with(id: "beta", title: "Beta")\nalpha alpha alpha',
        'exact':
            '#show: tylog.note.with(id: "exact", title: "Meeting")\nCall on 2026-11-12 with Ana.',
        'journal':
            '#show: tylog.note.with(id: "journal", title: "2026-11-12")\nDay.',
      });

      expect(index.search('alpha').map((r) => r.id), ['alpha', 'beta']);
      final numberResults = index.search('2026');
      expect(numberResults.map((r) => r.id), containsAll(['exact', 'journal']));
      expect(numberResults, hasLength(2));
      expect(numberResults.where((r) => r.id == 'exact').single.textHits, 1);
      expect(
        numberResults
            .where((r) => r.matchedIn == SearchMatch.text)
            .every((r) => r.textHits <= 1),
        isTrue,
      );
    });

    test('format version 5 saves and version 4 cache is discarded', () async {
      final root = await Directory.systemTemp.createTemp(
        'anthorum_search_num_',
      );
      addTearDown(() => root.delete(recursive: true));
      final index = await _buildIndex(root, {
        'exact':
            '#show: tylog.note.with(id: "exact", title: "Meeting")\nCall on 2026-11-12 with Ana.',
      });
      final storage = LocalVaultStorage(root);
      await index.saveStorage(storage, '_index/search-index.json.gz');
      final json = await _readSearchJson(storage);
      expect(json['version'], 5);

      json['version'] = 4;
      await _writeSearchJson(storage, json);
      final loaded = await PkmsSearchIndex.loadStorage(
        storage,
        '_index/search-index.json.gz',
      );
      expect(loaded.search('2026-11-12'), isEmpty);
    });
  });

  test('W64.55 cross-script query finds the other spelling', () async {
    final root = await Directory.systemTemp.createTemp('xscript');
    addTearDown(() => root.delete(recursive: true));
    final index = await _buildIndex(root, {
      'a': '#show: tylog.note.with(id: "a", title: "Shot")\nStravinsky concert',
      'b': '#show: tylog.note.with(id: "b", title: "Other")\nplain words',
    });
    expect(index.search('Стравинский').map((r) => r.id), ['a']);
    expect(index.search('Stravinsky').map((r) => r.id), ['a']);
    expect(index.search('plain').map((r) => r.id), ['b']);
    expect(index.search('ПЛЕЙН').map((r) => r.id), isEmpty);
  });
}
