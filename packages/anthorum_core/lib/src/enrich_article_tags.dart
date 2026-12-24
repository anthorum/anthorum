import 'enrich.dart';
import 'models.dart';
import 'scanner.dart' show normalizeTag;

/// A tag the user may add to the article linked on a reading-log line.
class EnrichArticleTag {
  const EnrichArticleTag({
    required this.line,
    required this.article,
    required this.tag,
  });

  /// 1-based line of the `- Added:` / `- Read:` entry.
  final int line;
  final NoteRef article;
  final String tag;
}

/// Tags that already exist in the vault and appear in the title of the
/// article a reading-log line links, minus tags the article has and tags the
/// user rejected ([enrichTagEntity]).
List<EnrichArticleTag> enrichArticleTags(
  List<String> lines,
  VaultIndex index, {
  EnrichMemory? memory,
  Map<String, String> synonyms = const {},
}) {
  final notes = index.notes;
  final byId = <String, NoteRef>{};
  for (final note in notes) {
    byId.putIfAbsent(note.id, () => note);
  }
  final known = memory?.tags ?? {for (final note in notes) ...note.tags};
  final result = <EnrichArticleTag>[];
  final lineEntry = RegExp(r'^\s*[-+*]\s+(?:Added|Read):');
  final reference = RegExp(
    r'#(?:tylog|anthorum)\.ref-note\("((?:\\.|[^"\\])*)"\)\[([^\]]*)\]',
  );
  final wordsPattern = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  for (var lineIndex = 0; lineIndex < lines.length; lineIndex++) {
    final line = lines[lineIndex];
    if (!lineEntry.hasMatch(line)) continue;
    final seen = <String>{};
    for (final match in reference.allMatches(line)) {
      final id = match
          .group(1)!
          .replaceAllMapped(
            RegExp(r'\\(.)', dotAll: true),
            (escape) => escape.group(1)!,
          );
      final article = byId[id];
      if (article == null || article.kind != 'article') continue;
      final words = article.title
          .split(wordsPattern)
          .where((word) => word.isNotEmpty)
          .toList();
      final articleTags = article.tags.toSet();
      final candidates = <String>{};
      for (var start = 0; start < words.length; start++) {
        for (
          var length = 1;
          length <= 3 && start + length <= words.length;
          length++
        ) {
          final tag = normalizeTag(
            words.skip(start).take(length).join('-'),
            synonyms,
          );
          if (tag.isNotEmpty) candidates.add(tag);
        }
      }
      for (final tag in candidates) {
        if (known.contains(tag) &&
            tag != 'journal' &&
            !articleTags.contains(tag) &&
            memory?.isRejected(tag, enrichTagEntity(tag)) != true &&
            seen.add('${article.id}\n$tag')) {
          result.add(
            EnrichArticleTag(line: lineIndex + 1, article: article, tag: tag),
          );
        }
      }
    }
  }
  result.sort((a, b) {
    final byLine = a.line.compareTo(b.line);
    if (byLine != 0) return byLine;
    final byTag = a.tag.compareTo(b.tag);
    return byTag != 0 ? byTag : a.article.id.compareTo(b.article.id);
  });
  return result;
}
