/// Replaces occurrences of the user's home directory with `~`.
String redactHomePaths(String text, String? home) {
  if (home == null || home.isEmpty) return text;
  final normalized = home
      .replaceAll('\\', '/')
      .replaceFirst(RegExp(r'/+$'), '');
  if (normalized.isEmpty) return text;
  final pattern = RegExp.escape(normalized).replaceAll('/', r'[\\/]+');
  return text.replaceAll(RegExp(pattern, caseSensitive: false), '~');
}
