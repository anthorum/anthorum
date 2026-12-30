/// One search out of several: words, meaning and links.
library;

import 'dart:math' as math;

import 'graph.dart';

/// How sure a joined search is that a page fits the question.
enum SearchSure {
  /// All words, or words and meaning agree.
  sure,

  /// One way of searching found it.
  maybe,

  /// Only a weak likeness, or only a link to a page that was found.
  weak,
}

typedef JoinedHit = ({String path, double score, SearchSure sure, bool linked});

/// Joins what [words] (pages with every word, best first), [someWords] (pages
/// with a part of the words) and [meaning] (pages close in meaning, `score` a
/// cosine) found, and adds the pages linked with the best five of them.
///
/// Places are compared, never scores (reciprocal rank fusion): the scores of
/// the lists have nothing in common.
List<JoinedHit> joinSearch({
  List<String> words = const [],
  List<({String path, double share})> someWords = const [],
  List<({String path, double score})> meaning = const [],
  NoteLinks? links,
  double linkWeight = 0.5,
  double closeMeaning = 0.86,
  double mostWords = 0.6,
  int limit = 50,
}) {
  const constant = 60;
  final scores = <String, double>{};
  void add(Iterable<String> paths, double weight) {
    var rank = 0;
    for (final path in {...paths}) {
      scores[path] = (scores[path] ?? 0) + weight / (constant + ++rank);
    }
  }

  final all = words.toSet();
  add([...words, for (final hit in someWords) hit.path], 1);
  add([for (final hit in meaning) hit.path], 1);
  final found = _best(scores);
  final linked = <String>{};
  if (links != null) {
    final near = <String, double>{};
    for (final (place, path) in found.take(5).indexed) {
      final around = {...?links.outgoing[path], ...?links.backlinks[path]};
      // A page that everything links with says little about any one of them.
      final share = 1 / (place + 1) / math.log(math.e + around.length);
      for (final other in around) {
        near[other] = (near[other] ?? 0) + share;
      }
    }
    linked.addAll([
      for (final path in near.keys)
        if (!scores.containsKey(path)) path,
    ]);
    add(_best(near).take(20), linkWeight);
  }
  final shares = {for (final hit in someWords) hit.path: hit.share};
  final close = {for (final hit in meaning) hit.path: hit.score};
  return [
    for (final path in _best(scores).take(limit))
      (
        path: path,
        score: scores[path]!,
        linked: linked.contains(path),
        sure: switch ((
          all.contains(path) || (shares[path] ?? 0) >= mostWords,
          (close[path] ?? 0) >= closeMeaning,
        )) {
          (true, true) => SearchSure.sure,
          (true, false) when all.contains(path) => SearchSure.sure,
          (true, false) || (false, true) => SearchSure.maybe,
          (false, false) => SearchSure.weak,
        },
      ),
  ];
}

List<String> _best(Map<String, double> scores) =>
    scores.keys.toList()..sort((a, b) {
      final score = scores[b]!.compareTo(scores[a]!);
      return score != 0 ? score : a.compareTo(b);
    });
