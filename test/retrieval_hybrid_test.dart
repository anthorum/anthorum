import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/retrieval/cosine_search.dart';
import 'package:anthorum/retrieval/hybrid_search.dart';
import 'package:anthorum_core/search_index.dart';

void main() {
  test('names that hold the words come before long journal days', () {
    PkmsSearchResult r(String id, String title, int score) => PkmsSearchResult(
      id: id,
      path: '$id.typ',
      title: title,
      kind: 'note',
      tags: const [],
      score: score,
    );
    final article = r('articles/tips', 'Winter garden tips', 2);
    final other = r('notes/other', 'The garden in winter', 1);
    final fresh = r('daily/today', '2026-10-22', 0);
    final merged = mergeKeywordResults(
      [for (var i = 0; i < 40; i++) r('daily/$i', 'Day $i', 50 - i)],
      [article, other],
      recent: [fresh],
      query: 'Winter garden',
    );
    expect(merged.take(3), [article, other, fresh]);
    expect(merged.length, 43);
  });

  test('tasks with the same id on two pages are both found', () {
    PkmsSearchResult task(String page) => PkmsSearchResult(
      id: 't1',
      path: page,
      title: 'Water the plants',
      kind: 'task',
      tags: const [],
      score: 1,
    );
    final one = task('daily/a.typ'), two = task('daily/b.typ');
    final keyword = mergeKeywordResults([one], [two, task('daily/a.typ')]);
    expect(keyword.map((r) => r.path), ['daily/a.typ', 'daily/b.typ']);
    final merged = mergeHybridSearchResults(
      keywordResults: keyword,
      vectorHits: const [VectorHit(id: 'daily/c.typ', score: 0.9)],
      query: 'water',
    );
    expect(
      merged.map((r) => r.path),
      unorderedEquals(['daily/a.typ', 'daily/b.typ']),
    );
  });

  test('every task of a page is found, beside the page itself', () {
    PkmsSearchResult r(String id, String title, String kind) =>
        PkmsSearchResult(
          id: id,
          path: 'daily/2026-10-22.typ',
          title: title,
          kind: kind,
          tags: const [],
          score: 1,
        );
    final day = r('day', '2026-10-22', 'daily');
    final call = r('t1', 'Call Ines about Sunday', 'task');
    final paint = r('t2', 'Paint the fence', 'task');
    final keyword = mergeKeywordResults([day], [call, paint, day]);
    expect(keyword, unorderedEquals([day, call, paint]));
    // The page's own vector hit stays with the page and hides no task.
    final merged = mergeHybridSearchResults(
      keywordResults: keyword,
      vectorHits: const [VectorHit(id: 'daily/2026-10-22.typ', score: 0.9)],
      query: 'call ines',
    );
    expect(merged, unorderedEquals([day, call, paint]));
    expect(merged.first, call);
  });

  test('resolves a long locator and title without splitting semicolons', () {
    const path = 'articles/long;title.typ';
    expect(
      resolveCitationPath(
        sourceId: 'node-1',
        sourceLocator: 'articles/truncated.typ',
        sourceTitle: 'A long; title',
        pathsById: const {'node-1': path},
        locatorsById: const {},
        titlesByPath: const {path: 'A long; title'},
      ),
      path,
    );
    expect(
      resolveCitationPath(
        sourceId: 'note:$path',
        sourceLocator: 'articles/truncated.typ',
        sourceTitle: 'A long; title',
        pathsById: const {},
        locatorsById: const {},
        titlesByPath: const {path: 'A long; title'},
      ),
      path,
    );
  });

  test(
    'an exact title match survives the limit even when fusion ranks it low',
    () {
      PkmsSearchResult r(String id, String title) => PkmsSearchResult(
        id: id,
        path: 'notes/$id.typ',
        title: title,
        kind: 'note',
        tags: const [],
        score: 1,
      );
      // Keyword search found the page titled "Lighting" last; ten other pages
      // match both ways, so rank fusion alone puts it eleventh.
      final others = [
        for (var i = 0; i < 10; i++) r('n$i', 'Note about lighting $i'),
      ];
      final merged = mergeHybridSearchResults(
        keywordResults: [...others, r('lighting', 'Lighting')],
        vectorHits: [for (final o in others) VectorHit(id: o.path, score: 0.9)],
        query: 'Lighting',
      );
      expect(merged.length, 10);
      expect(merged.first.id, 'lighting');
    },
  );

  test('reciprocal-rank fusion rewards agreement and is deterministic', () {
    final hits = fuseSearchHits(
      keywordIds: const ['b', 'a'],
      vectorHits: const [
        VectorHit(id: 'a', score: 0.9),
        VectorHit(id: 'c', score: 0.8),
      ],
    );
    expect(hits.map((hit) => hit.id), ['a', 'b', 'c']);
    expect(
      fuseSearchHits(keywordIds: const [], vectorHits: const [], limit: 0),
      isEmpty,
    );
  });

  test('duplicate IDs contribute once per ranking', () {
    final hits = fuseSearchHits(
      keywordIds: const ['a', 'a', 'b'],
      vectorHits: const [
        VectorHit(id: 'a', score: 1),
        VectorHit(id: 'a', score: 0.9),
        VectorHit(id: 'b', score: 0.8),
      ],
    );
    expect(hits.map((hit) => hit.id), ['a', 'b']);
    expect(hits.first.score, closeTo(2 / 61, 0.000001));
  });

  test('typed merger preserves metadata for fused IDs', () {
    const keyword = [
      PkmsSearchResult(
        id: 'a',
        path: 'a.typ',
        title: 'A',
        kind: 'note',
        tags: [],
        score: 1,
      ),
      PkmsSearchResult(
        id: 'b',
        path: 'b.typ',
        title: 'B',
        kind: 'note',
        tags: [],
        score: 1,
      ),
    ];
    final merged = mergeHybridSearchResults(
      keywordResults: keyword,
      vectorHits: const [
        VectorHit(id: 'b', score: 0.9),
        VectorHit(id: 'missing', score: 0.8),
      ],
    );

    expect(merged.map((result) => result.id), ['b', 'a']);
    expect(merged.first.path, 'b.typ');
  });

  test('typed merger resolves vector-only IDs when requested', () {
    final merged = mergeHybridSearchResults(
      keywordResults: const [],
      vectorHits: const [VectorHit(id: 'notes/a.typ', score: 1)],
      resolveMissing: (id) => PkmsSearchResult(
        id: id,
        path: id,
        title: 'A',
        kind: 'note',
        tags: const [],
        score: 0,
      ),
      limit: 1,
    );
    expect(merged.single.path, 'notes/a.typ');
  });

  test('a note found by keyword id and by vector path gives one row', () {
    const keyword = PkmsSearchResult(
      id: 'n1',
      path: 'notes/a.typ',
      title: 'A',
      kind: 'note',
      tags: [],
      score: 1,
    );
    final merged = mergeHybridSearchResults(
      keywordResults: const [keyword],
      vectorHits: const [VectorHit(id: 'notes/a.typ', score: 0.9)],
      resolveMissing: (id) => PkmsSearchResult(
        id: id,
        path: 'notes/a.typ',
        title: 'A',
        kind: 'note',
        tags: const [],
        score: 0,
      ),
    );

    expect(merged, hasLength(1));
    expect(merged.single.id, 'n1');
  });

  test('the same path from resolveMissing is not added twice', () {
    const other = PkmsSearchResult(
      id: 'other',
      path: 'notes/other.typ',
      title: 'Other',
      kind: 'note',
      tags: [],
      score: 1,
    );
    final merged = mergeHybridSearchResults(
      keywordResults: const [other],
      vectorHits: const [
        VectorHit(id: 'notes/b.typ', score: 0.9),
        VectorHit(id: 'notes/b.typ', score: 0.8),
      ],
      resolveMissing: (id) => PkmsSearchResult(
        id: id,
        path: 'notes/b.typ',
        title: 'B',
        kind: 'note',
        tags: const [],
        score: 0,
      ),
    );

    expect(
      merged.where((result) => result.path == 'notes/b.typ'),
      hasLength(1),
    );
  });

  test('agreement between keyword and vector ranks lifts a note', () {
    PkmsSearchResult result(String id, String path) => PkmsSearchResult(
      id: id,
      path: path,
      title: id,
      kind: 'note',
      tags: const [],
      score: 1,
    );
    final merged = mergeHybridSearchResults(
      keywordResults: [result('k1', 'p1'), result('k2', 'p2')],
      vectorHits: const [VectorHit(id: 'p2', score: 0.9)],
    );

    expect(merged.first.id, 'k2');
  });

  test('a title containing the whole query outranks fused hits', () {
    PkmsSearchResult r(String id, String title) => PkmsSearchResult(
      id: id,
      path: '$id.typ',
      title: title,
      kind: 'note',
      tags: const [],
      score: 1,
    );
    final merged = mergeHybridSearchResults(
      keywordResults: [
        r('digest', 'Digest 2026-W34'),
        r('test', 'TyLog sync test'),
      ],
      vectorHits: const [VectorHit(id: 'digest', score: 0.9)],
      query: 'TyLog sync',
    );
    expect(merged.map((result) => result.id), ['test', 'digest']);
  });

  test('an exact title or alias outranks titles that only contain the query '
      '(1197)', () {
    PkmsSearchResult r(String id, String title, {String? alias}) =>
        PkmsSearchResult(
          id: id,
          path: '$id.typ',
          title: title,
          kind: 'note',
          tags: const [],
          score: 1,
          matchedIn: alias == null ? SearchMatch.title : SearchMatch.alias,
          matchedAlias: alias,
        );
    final keyword = [
      r('class', 'Class 03 - Lighting Materials Shaders'),
      r('color', 'Lighting and Color'),
      r('lighting', 'Lighting'),
      r('home', 'Home Lights NL'),
      r('lamp', 'Lamp', alias: 'Lights'),
    ];
    // Vector hits favour the long titles, as on the A24.
    const vectors = [
      VectorHit(id: 'class', score: 0.9),
      VectorHit(id: 'home', score: 0.8),
    ];
    expect(
      mergeHybridSearchResults(
        keywordResults: keyword,
        vectorHits: vectors,
        query: 'Lighting',
      ).map((result) => result.id).take(3),
      ['lighting', 'color', 'class'],
    );
    expect(
      mergeHybridSearchResults(
        keywordResults: keyword,
        vectorHits: vectors,
        query: 'lights',
      ).first.id,
      'lamp',
    );
  });
}
