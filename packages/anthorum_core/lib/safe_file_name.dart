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

/// Whether a segment of [vaultPath] is a name Windows cannot store.
bool windowsInvalidPath(String vaultPath) => vaultPath
    .split('/')
    .any(
      (seg) =>
          seg.isNotEmpty &&
          (_forbidden.hasMatch(seg) ||
              seg.endsWith('.') ||
              seg.endsWith(' ') ||
              _reserved.hasMatch(seg.split('.').first)),
    );
