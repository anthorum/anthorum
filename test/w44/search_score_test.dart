// W44.15: search score on a vault copy. Skipped unless ANTHORUM_W44_VAULT is set.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/retrieval/cosine_search.dart';
import 'package:anthorum/retrieval/hybrid_search.dart';
import 'package:anthorum_core/search_index.dart';
import 'package:anthorum_core/storage.dart';

const _queries = [
  'Алешандрэ',
  'Alexandre',
  'Fernando Marson',
  'IADE',
  'Light',
  'Evaluation',
  'Portugal',
  'Blender',
];

void main() {
  final root = Platform.environment['ANTHORUM_W44_VAULT'];
  test('search rows are unique per page and say why they matched', () async {
    final storage = LocalVaultStorage(Directory(root!));
    final index = await PkmsSearchIndex.loadStorage(
      storage,
      '_index/search-index.json.gz',
    );
    var rows = 0, duplicates = 0, explained = 0, lookAlike = 0;
    for (final query in _queries) {
      final keyword = index.search(query, limit: 20);
      // Worst case for the old bug: every keyword hit also comes back from
      // the vector side under its path.
      final merged = mergeHybridSearchResults(
        keywordResults: keyword,
        vectorHits: [
          for (final hit in keyword) VectorHit(id: hit.path, score: 1),
        ],
        resolveMissing: (_) => null,
        limit: 20,
        query: query,
      );
      final paths = merged.map((r) => r.path).toList();
      rows += merged.length;
      duplicates += paths.length - paths.toSet().length;
      explained += merged.where((r) => r.matchedIn != null).length;
      // Rows a reader cannot tell apart: same title and kind, other page.
      final looks = merged.map((r) => '${r.title.toLowerCase()}|${r.kind}');
      lookAlike += looks.length - looks.toSet().length;
      final top = merged
          .take(3)
          .map((r) => '${r.title} [${r.matchedIn?.name}]')
          .join(' | ');
      // ignore: avoid_print
      print('W44SEARCH "$query" rows=${merged.length} top: $top');
    }
    // ignore: avoid_print
    print(
      'W44SEARCH total rows=$rows duplicates=$duplicates '
      'explained=$explained/$rows lookAlike=$lookAlike',
    );
    expect(duplicates, 0);
    expect(explained, rows);
  }, skip: root == null ? 'set ANTHORUM_W44_VAULT to a vault copy' : false);
}
