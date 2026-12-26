import 'dart:async';

/// Note paths whose body matches the typed query, fetched off the typing path.
///
/// Local filters answer at once; [paths] joins them when [search] resolves.
/// A response for a query that is no longer current is dropped.
class DebouncedSearchPaths {
  DebouncedSearchPaths({
    required this.search,
    required this.onChanged,
    this.delay = const Duration(milliseconds: 250),
  });

  final Future<Set<String>> Function(String query)? search;
  final void Function() onChanged;
  final Duration delay;
  Set<String> paths = const {};
  String _query = '';
  Timer? _timer;

  void update(String text) {
    final query = text.trim();
    _query = query;
    _timer?.cancel();
    if (search == null) return;
    if (query.isEmpty) {
      if (paths.isNotEmpty) {
        paths = const {};
        onChanged();
      }
      return;
    }
    _timer = Timer(delay, () async {
      Set<String> found;
      try {
        found = await search!(query);
      } catch (_) {
        // The hits of the query before are wrong for this one. The local filter
        // still answers, and [search] tells the person.
        found = const {};
      }
      if (query != _query) return;
      paths = found;
      onChanged();
    });
  }

  void dispose() => _timer?.cancel();
}
