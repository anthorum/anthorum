import 'models.dart';
import 'query_needles.dart';
import 'values.dart';

/// The names of a page, folded once: a big vault is asked at each letter.
class PageNames {
  PageNames(this.note)
    : title = foldSearch(note.title),
      id = foldSearch(note.id),
      aliases = [for (final alias in note.aliases) foldSearch(alias)];

  final NoteRef note;
  final String title, id;
  final List<String> aliases;
}

/// The one rule for a page whose name matches what is typed: `@`, `[[` and
/// every page picker rank with it. Case and accents don't count, and a name in
/// the other script (Cyrillic or Latin) is found too.
class NameQuery {
  NameQuery(String typed, {this.recency = const {}})
    : _spellings = [
        for (final spelling in transliterationVariants(typed.trim()))
          if (foldSearch(spelling) case final folded when folded.isNotEmpty)
            folded,
      ];

  /// The place of a page in the list of pages opened last, 0 for the newest.
  final Map<String, int> recency;
  final List<String> _spellings;

  bool get isEmpty => _spellings.isEmpty;

  /// How well a page answers; 0 when its names don't match.
  ///
  /// The place of the match counts most. Between equal matches an entity or a
  /// project comes before a note, a note before an imported article, and a
  /// page opened a short time ago before others.
  int score(PageNames names) {
    var place = 0;
    for (final typed in _spellings) {
      final found = _place(names, typed);
      if (found > place) place = found;
    }
    if (place == 0) return 0;
    final kind = switch (names.note.kind) {
      'person' || 'place' || 'organization' || 'event' || 'website' => 120,
      'project' => 120,
      'article' || 'screenshot' => 0,
      _ => 60,
    };
    final opened = recency[names.note.path];
    return place * 200 +
        kind +
        (opened == null || opened >= 50 ? 0 : 50 - opened);
  }

  static int _place(PageNames names, String typed) {
    final PageNames(:title, :id, :aliases) = names;
    if (title == typed) return 9;
    if (aliases.contains(typed)) return 8;
    if (title.startsWith(typed)) return 7;
    final inTitle = title.contains(typed);
    if (inTitle && _startsWord(title, typed)) return 6;
    if (aliases.any((alias) => alias.startsWith(typed))) return 5;
    if (id.startsWith(typed)) return 4;
    if (inTitle) return 3;
    if (aliases.any((alias) => alias.contains(typed))) return 2;
    return id.contains(typed) ? 1 : 0;
  }

  static bool _startsWord(String title, String typed) {
    for (
      var at = title.indexOf(typed);
      at >= 0;
      at = title.indexOf(typed, at + 1)
    ) {
      if (at == 0 || !_wordEnd.hasMatch(title.substring(0, at))) return true;
    }
    return false;
  }

  static final _wordEnd = RegExp(r'[\p{L}\p{N}]$', unicode: true);

  /// Best first; equal ones stand by title, then by path.
  static int compare(
    ({int score, NoteRef note}) a,
    ({int score, NoteRef note}) b,
  ) {
    final score = b.score.compareTo(a.score);
    if (score != 0) return score;
    final title = a.note.title.compareTo(b.note.title);
    return title != 0 ? title : a.note.path.compareTo(b.note.path);
  }

  /// All pages of [pages] that match, best first.
  List<NoteRef> rank(Iterable<PageNames> pages) {
    final found = [
      for (final names in pages)
        if (score(names) case final score when score > 0)
          (score: score, note: names.note),
    ]..sort(compare);
    return [for (final match in found) match.note];
  }
}
