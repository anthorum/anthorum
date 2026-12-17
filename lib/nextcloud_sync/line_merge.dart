import 'dart:convert';
import 'dart:typed_data';

/// Merges two versions of a note that both gained lines since they split,
/// or returns null when they really disagree.
///
/// The common case is a daily note where two devices each added an entry
/// ("- 17:38 …" on the PC, "- 17:45 …" on the phone, 2026-12-11). Without a
/// merge the later upload replaced the other, or sync stopped for a choice
/// with one obviously right answer: keep both.
///
/// With [base], the text both sides last agreed on, a line one side kept
/// from the base and the other side removed or rewrote stays removed: the
/// side that changed it wins, as in a three-way merge. Without a base there
/// is no common ancestor, only the two copies, so the rule is conservative:
/// every line of both sides is kept, in order. Where the two
/// sides differ at the same place, the merge only goes ahead when both
/// sides' lines there are timed journal entries (`- HH:MM …`, with their
/// indented continuation lines); those are interleaved by time, local first
/// on a tie, and an entry present on both sides is kept once. Anything else
/// there (a changed title, tag row or paragraph) stays a conflict.
///
/// Only notes (`.typ`, `.md`, `.txt`), only valid UTF-8, and only when both
/// sides use the same line endings.
Uint8List? mergeAddedLines({
  required List<int> local,
  required List<int> remote,
  required String path,
  List<int>? base,
}) {
  final lower = path.toLowerCase();
  if (!(lower.endsWith('.typ') ||
      lower.endsWith('.md') ||
      lower.endsWith('.txt'))) {
    return null;
  }
  if (lower.startsWith('_system/') ||
      lower.startsWith('.anthorum/') ||
      lower.startsWith('.tylog/')) {
    return null;
  }
  final String localText;
  final String remoteText;
  try {
    localText = utf8.decode(local);
    remoteText = utf8.decode(remote);
  } on FormatException {
    return null;
  }
  if (localText == remoteText) return null;
  final crlf = localText.contains('\r\n');
  if (crlf != remoteText.contains('\r\n')) return null;
  final newline = crlf ? '\r\n' : '\n';
  final a = localText.split(newline);
  final b = remoteText.split(newline);
  // A file ending in a newline splits into a last empty element; keep the
  // ending of whichever side had one.
  final trailing =
      (a.isNotEmpty && a.last.isEmpty) || (b.isNotEmpty && b.last.isEmpty);
  if (a.isNotEmpty && a.last.isEmpty) a.removeLast();
  if (b.isNotEmpty && b.last.isEmpty) b.removeLast();
  if (a.length * b.length > _maxCells) return null;
  // Which lines each side still has from the base. A base in other line
  // endings, or not text, is no base.
  var fromBaseA = List.filled(a.length, false);
  var fromBaseB = List.filled(b.length, false);
  if (base != null) {
    String? baseText;
    try {
      baseText = utf8.decode(base);
    } on FormatException {
      baseText = null;
    }
    // A base equal to one side means only the other side changed; sync has
    // its own rules for that (an unconfirmed upload stays a conflict), so
    // the base only decides where both sides really changed.
    if (baseText != null &&
        baseText != localText &&
        baseText != remoteText &&
        baseText.contains('\r\n') == crlf) {
      final o = baseText.split(newline);
      if (o.isNotEmpty && o.last.isEmpty) o.removeLast();
      if (o.length * a.length <= _maxCells &&
          o.length * b.length <= _maxCells) {
        fromBaseA = _keptFrom(o, a);
        fromBaseB = _keptFrom(o, b);
      }
    }
  }

  final merged = <String>[];
  var i = 0;
  var j = 0;
  final lcs = _lcsTable(a, b);
  final localOnly = <String>[];
  final remoteOnly = <String>[];
  bool flush() {
    // A base line only one side still has: the other side removed or
    // rewrote it, so it goes. Lines the sides added stay.
    if (localOnly.isNotEmpty || remoteOnly.isNotEmpty) {
      localOnly.removeWhere((line) => identical(line, _dropped));
      remoteOnly.removeWhere((line) => identical(line, _dropped));
    }
    if (localOnly.isEmpty || remoteOnly.isEmpty) {
      merged
        ..addAll(localOnly)
        ..addAll(remoteOnly);
    } else {
      final entries = _interleave(localOnly, remoteOnly);
      if (entries == null) return false;
      merged.addAll(entries);
    }
    localOnly.clear();
    remoteOnly.clear();
    return true;
  }

  while (i < a.length || j < b.length) {
    if (i < a.length && j < b.length && a[i] == b[j]) {
      if (!flush()) return null;
      merged.add(a[i]);
      i++;
      j++;
    } else if (j >= b.length ||
        (i < a.length &&
            lcs[(i + 1) * (b.length + 1) + j] >=
                lcs[i * (b.length + 1) + j + 1])) {
      localOnly.add(fromBaseA[i] ? _dropped : a[i]);
      i++;
    } else {
      remoteOnly.add(fromBaseB[j] ? _dropped : b[j]);
      j++;
    }
  }
  if (!flush()) return null;
  final text = merged.join(newline) + (trailing ? newline : '');
  return utf8.encode(text);
}

/// Stands in for a base line the other side removed; dropped on flush.
/// Identity, not text, marks it, so a real line with this text is kept.
final String _dropped = String.fromCharCodes([0]);

/// For each line of [side], whether it is a line of [base] that [side]
/// kept (on the longest common subsequence of the two).
List<bool> _keptFrom(List<String> base, List<String> side) {
  final kept = List.filled(side.length, false);
  final lcs = _lcsTable(base, side);
  final width = side.length + 1;
  var i = 0;
  var j = 0;
  while (i < base.length && j < side.length) {
    if (base[i] == side[j]) {
      kept[j] = true;
      i++;
      j++;
    } else if (lcs[(i + 1) * width + j] >= lcs[i * width + j + 1]) {
      i++;
    } else {
      j++;
    }
  }
  return kept;
}

/// Line pairs compared at most; past this the files are not notes two
/// people typed into, and a conflict is the honest answer.
const _maxCells = 4000000;

final _timedEntry = RegExp(r'^\s*[-+*] (\d{1,2}):(\d{2})\b');

/// lcs[i][j] = length of the longest common subsequence of a[i..] and b[j..].
Uint32List _lcsTable(List<String> a, List<String> b) {
  final width = b.length + 1;
  final table = Uint32List((a.length + 1) * width);
  for (var i = a.length - 1; i >= 0; i--) {
    for (var j = b.length - 1; j >= 0; j--) {
      table[i * width + j] = a[i] == b[j]
          ? table[(i + 1) * width + j + 1] + 1
          : (table[(i + 1) * width + j] > table[i * width + j + 1]
                ? table[(i + 1) * width + j]
                : table[i * width + j + 1]);
    }
  }
  return table;
}

/// Both sides' differing lines, as timed entries in time order; null when
/// either side has a line that is not part of a timed entry.
List<String>? _interleave(List<String> local, List<String> remote) {
  final left = _entries(local);
  final right = _entries(remote);
  if (left == null || right == null) return null;
  final all =
      [
        for (final (index, entry) in left.indexed) (entry, 0, index),
        for (final (index, entry) in right.indexed) (entry, 1, index),
      ]..sort((x, y) {
        final byTime = x.$1.minutes.compareTo(y.$1.minutes);
        if (byTime != 0) return byTime;
        final bySide = x.$2.compareTo(y.$2);
        return bySide != 0 ? bySide : x.$3.compareTo(y.$3);
      });
  final seen = <String>{};
  return [
    for (final (entry, _, _) in all)
      if (seen.add(entry.lines.join('\n'))) ...entry.lines,
  ];
}

typedef _Entry = ({int minutes, List<String> lines});

List<_Entry>? _entries(List<String> lines) {
  final entries = <_Entry>[];
  for (final line in lines) {
    final match = _timedEntry.firstMatch(line);
    if (match != null) {
      entries.add((
        minutes: int.parse(match.group(1)!) * 60 + int.parse(match.group(2)!),
        lines: [line],
      ));
    } else if (entries.isNotEmpty &&
        (line.trim().isEmpty ||
            line.startsWith(' ') ||
            line.startsWith('\t'))) {
      entries.last.lines.add(line);
    } else {
      return null;
    }
  }
  return entries;
}

/// Merges two versions of a vault's extension choices
/// (`_system/settings/extensions.json`), or returns null when either side
/// isn't such a file.
///
/// Two vaults made apart and then paired each wrote their own choices (the
/// purpose picked on each device), so the first sync found two copies with
/// no common history and stopped for a choice (2026-12-17, a24 and Mac).
/// The rule: with [base], an extension one side switched since the base
/// takes that side's value; otherwise an extension on in either copy stays
/// on, since turning one on never hides a note. Other keys come from the
/// local copy, filled in from the remote one.
Uint8List? mergeExtensionChoices({
  required List<int> local,
  required List<int> remote,
  required String path,
  List<int>? base,
}) {
  if (path != '_system/settings/extensions.json') return null;
  Map<String, dynamic>? read(List<int>? bytes) {
    if (bytes == null) return null;
    try {
      final json = jsonDecode(utf8.decode(bytes));
      if (json is! Map<String, dynamic>) return null;
      if (json['enabled'] != null && json['enabled'] is! Map) return null;
      return json;
    } on FormatException {
      return null;
    }
  }

  final mine = read(local);
  final theirs = read(remote);
  if (mine == null || theirs == null) return null;
  final before = (read(base)?['enabled'] as Map?) ?? const {};
  final a = (mine['enabled'] as Map?) ?? const {};
  final b = (theirs['enabled'] as Map?) ?? const {};
  final enabled = <String, dynamic>{};
  for (final key in {...a.keys, ...b.keys}.cast<String>()) {
    final x = a[key];
    final y = b[key];
    final was = before[key];
    if (x == null || y == null) {
      enabled[key] = x ?? y;
    } else if (base != null && x == was) {
      enabled[key] = y;
    } else if (base != null && y == was) {
      enabled[key] = x;
    } else {
      enabled[key] = x == true || y == true;
    }
  }
  final merged = <String, dynamic>{...theirs, ...mine, 'enabled': enabled};
  return Uint8List.fromList(
    utf8.encode('${const JsonEncoder.withIndent('  ').convert(merged)}\n'),
  );
}
