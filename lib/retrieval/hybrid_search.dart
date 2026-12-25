import 'cosine_search.dart';

import 'package:anthorum_core/search_index.dart';

class HybridHit {
  const HybridHit({required this.id, required this.score});

  final String id;
  final double score;
}

class ChunkCitation {
  const ChunkCitation({
    required this.chunkId,
    required this.sourceId,
    required this.sourceKind,
    required this.sourceLocator,
    required this.sourceVersionId,
    required this.startOffset,
    required this.endOffset,
    required this.content,
    this.sourceTitle,
  });

  final String chunkId;
  final String sourceId;
  final String sourceKind;
  final String sourceLocator;
  final String? sourceTitle;
  final String sourceVersionId;
  final int startOffset;
  final int endOffset;
  final String content;
}

/// Resolves citation locators without treating any punctuation in a path or
/// title as a delimiter.
String? resolveCitationPath({
  required String sourceId,
  required String sourceLocator,
  String? sourceTitle,
  required Map<String, String> pathsById,
  required Map<String, String> locatorsById,
  required Map<String, String> titlesByPath,
}) {
  final candidates = <String?>[
    pathsById[sourceId],
    locatorsById[sourceId],
    sourceLocator,
    if (sourceId.startsWith('note:')) sourceId.substring('note:'.length),
  ];
  for (final path in candidates) {
    if (path != null && titlesByPath.containsKey(path)) return path;
  }
  if (sourceTitle != null) {
    for (final entry in titlesByPath.entries) {
      if (entry.value == sourceTitle) return entry.key;
    }
  }
  return null;
}

/// Merges keyword and vector rankings without comparing incompatible scores.
/// Reciprocal-rank fusion keeps this query path backend-independent. Keyword
/// and vector IDs must use the same entity ID namespace for agreement to work.
List<HybridHit> fuseSearchHits({
  required Iterable<String> keywordIds,
  required Iterable<VectorHit> vectorHits,
  int limit = 10,
  int rankConstant = 60,
}) {
  if (limit <= 0 || rankConstant < 1) return const [];
  final scores = <String, double>{};
  var rank = 0;
  final seenKeywords = <String>{};
  for (final id in keywordIds) {
    if (!seenKeywords.add(id)) continue;
    scores[id] = (scores[id] ?? 0) + 1 / (rankConstant + ++rank);
  }
  rank = 0;
  final seenVectors = <String>{};
  for (final hit in vectorHits) {
    if (!seenVectors.add(hit.id)) continue;
    if (scores.containsKey(hit.id)) {
      scores[hit.id] = scores[hit.id]! + 1 / (rankConstant + ++rank);
    } else {
      scores[hit.id] = 1 / (rankConstant + ++rank);
    }
  }
  final hits = [
    for (final entry in scores.entries)
      HybridHit(id: entry.key, score: entry.value),
  ];
  hits.sort((a, b) {
    final score = b.score.compareTo(a.score);
    return score == 0 ? a.id.compareTo(b.id) : score;
  });
  return hits.take(limit).toList(growable: false);
}

/// Applies the fused ID order to metadata already loaded by the keyword path.
///
/// Vector-only IDs are skipped until the chunk/node identity mapping is
/// finalized; this keeps the UI from rendering incomplete result rows.
List<PkmsSearchResult> mergeHybridSearchResults({
  required Iterable<PkmsSearchResult> keywordResults,
  required Iterable<VectorHit> vectorHits,
  PkmsSearchResult? Function(String id)? resolveMissing,
  int limit = 10,
  String query = '',
}) {
  final results = [for (final result in keywordResults) result];
  final byKey = <String, PkmsSearchResult>{
    for (final result in results) _hitKey(result): result,
  };
  // A vector hit is a page, never one of the tasks written on it.
  final pathById = <String, String>{
    for (final result in results)
      if (result.kind != 'task') result.id: result.path,
  };
  final vectors = [
    for (final hit in vectorHits)
      VectorHit(id: pathById[hit.id] ?? hit.id, score: hit.score),
  ];
  // Fuse everything and cut after the name grouping below: cutting first
  // dropped a page titled exactly like the query when fusion ranked it low.
  if (limit <= 0) return const [];
  final fused = fuseSearchHits(
    keywordIds: results.map(_hitKey),
    vectorHits: vectors,
    limit: results.length + vectors.length,
  );
  final seen = <String>{};
  final merged = [
    for (final result
        in fused
            .map((hit) => byKey[hit.id] ?? resolveMissing?.call(hit.id))
            .whereType<PkmsSearchResult>())
      if (seen.add(_hitKey(result))) result,
  ];
  // Name matches go first, strongest first: rank fusion put "Anthorum sync test"
  // third for "Anthorum sync", and the page titled "Lighting" (or aliased
  // "Lights") fifth under longer titles (1197). Stable, so fused order holds
  // within each group.
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return List.unmodifiable(merged.take(limit));
  return List.unmodifiable(
    [
      for (var g = 0; g < 4; g++)
        ...merged.where((r) => _nameGroup(r, needle) == g),
    ].take(limit),
  );
}

/// One hit per page, and one for each task: tasks share the path of the page
/// they are written on, and two pages can hold a task with the same id.
String _hitKey(PkmsSearchResult r) =>
    r.kind == 'task' ? 'task:${r.path}#${r.id}' : r.path;

/// How well the name of [r] fits [needle] (lower case): 0 the name itself,
/// 1 begins with it, 2 holds it or all its words, 3 found in the text only.
int _nameGroup(PkmsSearchResult r, String needle) {
  final title = r.title.toLowerCase();
  if (title == needle ||
      r.id.toLowerCase() == needle ||
      r.matchedAlias?.toLowerCase() == needle) {
    return 0;
  }
  if (title.startsWith(needle)) return 1;
  return needle.split(RegExp(r'\s+')).every(title.contains) ? 2 : 3;
}

/// The SQLite projection can lag synced files; keep live-vault keyword hits,
/// and [recent] ones: pages written since the last scan.
///
/// Names that match [query] go first. The scores of the two lists count
/// different things (a rank, words in the text), so ordering by them alone
/// put long journal days above the page named like the query.
List<PkmsSearchResult> mergeKeywordResults(
  Iterable<PkmsSearchResult> projected,
  Iterable<PkmsSearchResult> live, {
  Iterable<PkmsSearchResult> recent = const [],
  String query = '',
}) {
  final byKey = {
    for (final hit in [...projected, ...live]) _hitKey(hit): hit,
  };
  final fresh = [for (final hit in recent) byKey.remove(_hitKey(hit)) ?? hit];
  final merged = [
    ...fresh,
    ...byKey.values.toList()..sort((a, b) => b.score.compareTo(a.score)),
  ];
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return merged;
  return [
    for (var g = 0; g < 4; g++)
      ...merged.where((r) => _nameGroup(r, needle) == g),
  ];
}
