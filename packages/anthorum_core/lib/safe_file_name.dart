/// Windows-safe file names for vault files.
library;

final _forbidden = RegExp(r'[\x00-\x1f\x7f\\/:*?"<>|]');
final _reserved = RegExp(
  r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])$',
  caseSensitive: false,
);

/// [title] as a file name (no extension) that every platform can store.
String safeNoteFileName(String title) {
  final result = title
      .replaceAll(': ', ' - ')
      .replaceAll(_forbidden, '-')
      .replaceAll(RegExp(r'[.\- ]+$'), '');
  if (result.isEmpty) return 'untitled';
  return _reserved.hasMatch(result.split('.').first) ? '${result}_' : result;
}

/// The name (no extension) of a file that leaves the app, made from [name],
/// usually a page title: safe as above and short enough for any file system
/// (150 bytes). [fallback] is used when [name] has nothing to keep.
String exportFileStem(String name, {String fallback = ''}) {
  var bytes = 0;
  final short = String.fromCharCodes(
    name.trim().runes.takeWhile((rune) {
      bytes += rune < 0x80
          ? 1
          : rune < 0x800
          ? 2
          : rune < 0x10000
          ? 3
          : 4;
      return bytes <= 150;
    }),
  );
  final safe = safeNoteFileName(short);
  // Only punctuation: every character became a dash or was trimmed away.
  final empty = safe.replaceAll(RegExp(r'[-. ]'), '').isEmpty;
  if ((empty || safe == 'untitled') && fallback.isNotEmpty) {
    return exportFileStem(fallback);
  }
  return safe;
}

/// Whether a segment of [vaultPath] is a name Windows cannot store.
bool windowsInvalidPath(String vaultPath) =>
    windowsNameProblem(vaultPath) != null;

/// Why Windows cannot store [vaultPath], for the person who has to rename it;
/// null when it can.
String? windowsNameProblem(String vaultPath) {
  for (final name in vaultPath.split('/')) {
    if (name.isEmpty) continue;
    final marks = {
      for (final match in _forbidden.allMatches(name))
        if (match[0]!.codeUnitAt(0) case > 0x1f && != 0x7f) match[0]!,
    };
    if (marks.isNotEmpty) {
      return 'Windows does not allow ${marks.join(' ')} in a name';
    }
    if (_forbidden.hasMatch(name)) {
      return 'Windows does not allow an invisible character in a name';
    }
    if (name.endsWith('.')) return 'Windows does not allow a dot at the end';
    if (name.endsWith(' ')) return 'Windows does not allow a space at the end';
    if (_reserved.hasMatch(name.split('.').first)) {
      return 'Windows keeps the name ${name.split('.').first} for itself';
    }
  }
  return null;
}
