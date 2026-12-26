import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_core/search_index.dart';

/// Pages written since the last scan began, searched from memory.
///
/// In a very large vault the scan that puts an edit in the search index ends
/// more than a minute later: until then this finds what was just written.
class RecentWrites {
  /// A bulk import must not keep a second copy of the vault in memory.
  static const maxPages = 100;

  final _pages = <String, _Page>{};
  final _deleted = <String, int>{};
  int _stamp = 0;

  /// Give this to [forgetUntil] when a scan that began now has ended.
  int get stamp => _stamp;

  void add(String path, String? source) {
    _pages.remove(path);
    if (source == null) {
      _deleted[path] = ++_stamp;
      return;
    }
    _deleted.remove(path);
    if (!path.endsWith('.typ')) return;
    _pages[path] = _Page(path, ++_stamp, source);
    if (_pages.length > maxPages) _pages.remove(_pages.keys.first);
  }

  String? sourceFor(String path) => _pages[path]?.source;

  void forgetUntil(int stamp) {
    _pages.removeWhere((_, page) => page.stamp <= stamp);
    _deleted.removeWhere((_, deleted) => deleted <= stamp);
  }

  /// A page made again on a path that was deleted before.
  void created(String path) => _deleted.remove(path);

  /// Pages deleted after a scan began at [stamp]: that scan may still have
  /// read them.
  List<String> deletedAfter(int stamp) => [
    for (final MapEntry(key: path, value: deleted) in _deleted.entries)
      if (deleted > stamp) path,
  ];

  /// Pages written after a scan began at [stamp], as path and source: that
  /// scan may have read them before.
  Map<String, String> writtenAfter(int stamp) => {
    for (final MapEntry(key: path, value: page) in _pages.entries)
      if (page.stamp > stamp) path: page.source,
  };

  void clear() {
    _pages.clear();
    _deleted.clear();
  }

  /// Pages where each word of [query] begins a word, newest first.
  List<PkmsSearchResult> search(String query, {String? tag, String? status}) {
    if (_pages.isEmpty || query.trim().isEmpty) return const [];
    final variants = [
      for (final variant in transliterationVariants(query)) _words(variant),
    ]..removeWhere((words) => words.isEmpty);
    final hits = <PkmsSearchResult>[];
    for (final MapEntry(key: path, value: page)
        in _pages.entries.toList().reversed) {
      final note = page.note;
      if (tag != null && !note.tags.contains(tag)) continue;
      if (status != null && note.properties['status'] != status) continue;
      final found = variants.any(
        (wanted) => wanted.every(
          (word) => page.words.any((candidate) => candidate.startsWith(word)),
        ),
      );
      if (!found) continue;
      hits.add(
        PkmsSearchResult(
          id: note.id,
          path: path,
          title: note.title,
          kind: note.kind,
          tags: note.tags,
          score: 0,
          matchedIn: SearchMatch.text,
        ),
      );
    }
    return hits;
  }
}

/// One written page; read once, however many queries follow.
class _Page {
  _Page(this.path, this.stamp, this.source);
  final String path, source;
  final int stamp;
  late final note = scanNote(path, source);
  late final words = _words(
    '${note.title} ${note.aliases.join(' ')} ${note.tags.join(' ')} $source',
  );
}

Set<String> _words(String text) => {
  for (final match in RegExp(
    r'[\p{L}\p{N}]+',
    unicode: true,
  ).allMatches(text.toLowerCase()))
    match.group(0)!,
};
