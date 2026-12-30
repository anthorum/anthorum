/// One search out of several: every word, some of the words, and meaning.
library;

/// How sure a joined search is that a page fits the question.
enum SearchSure {
  /// Every word is on the page, and it is close in meaning too.
  sure,

  /// Every word, or most of them on a page that is close in meaning.
  maybe,

  /// Only a part of the words, or only close in meaning.
  weak,
}

/// What one wording of a question found, each list best first: the pages with
/// every word, those with some of the words (`share` of them, 0 to 1), and
/// those close in meaning.
typedef FoundPages = ({
  List<String> words,
  List<({String path, double share})> someWords,
  List<String> meaning,
});

typedef JoinedHit = ({String path, SearchSure sure});

/// Joins what the wordings of one question found into one list, best first.
///
/// Places are compared, never scores (reciprocal rank fusion): the scores of
/// the lists have nothing in common, and meaning gives a page that does not
/// fit nearly the score of one that does.
///
/// Pages linked with the best ones are left out on purpose: measured with 30
/// real questions they pushed right pages down and brought none into the first
/// five (docs/dev/search-index.md, Search quality).
List<JoinedHit> joinSearch(Iterable<FoundPages> wordings, {int? limit}) {
  final scores = <String, double>{};
  final sure = <String, SearchSure>{};
  void add(Iterable<String> paths) {
    var rank = 0;
    for (final path in {...paths}) {
      scores[path] = (scores[path] ?? 0) + 1 / (60 + ++rank);
    }
  }

  for (final (:words, :someWords, :meaning) in wordings) {
    add([...words, for (final hit in someWords) hit.path]);
    add(meaning);
    final every = words.toSet();
    final most = {
      for (final hit in someWords)
        if (hit.share >= 0.6) hit.path,
    };
    final close = meaning.take(10).toSet();
    for (final path in {...every, ...most, ...close}) {
      final here = every.contains(path)
          ? close.contains(path)
                ? SearchSure.sure
                : SearchSure.maybe
          : most.contains(path) && close.contains(path)
          ? SearchSure.maybe
          : SearchSure.weak;
      final known = sure[path];
      if (known == null || here.index < known.index) sure[path] = here;
    }
  }
  final paths = scores.keys.toList()
    ..sort((a, b) {
      final score = scores[b]!.compareTo(scores[a]!);
      return score != 0 ? score : a.compareTo(b);
    });
  return [
    for (final path in paths.take(limit ?? paths.length))
      (path: path, sure: sure[path] ?? SearchSure.weak),
  ];
}
