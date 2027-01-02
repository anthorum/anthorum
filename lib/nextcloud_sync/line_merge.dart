import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart'
    show groupAppliedPath, groupConflictsPath, groupSeenPath, groupStatePath;
import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/scanner.dart' show renameHelperCalls;
import 'package:crypto/crypto.dart';

import '../vault_id.dart';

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
  if (_mergeRenamed(localText, remoteText, path: path, base: base)
      case final merged?) {
    return merged;
  }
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
  final pairs = _pairLines(a, b);
  if (pairs == null) return null;
  // The lines of each side that go when they pair with none of the other: it
  // removed them from the base, or has them at another place. A base in other
  // line endings, or not text, is no base.
  var goesA = List.filled(a.length, false);
  var goesB = List.filled(b.length, false);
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
      final keptA = _keptFrom(o, a);
      final keptB = _keptFrom(o, b);
      if (keptA != null && keptB != null) {
        // A line that both kept can still pair with none, when a line that
        // both added stands before it here and after it there. It stays once,
        // where this side has it.
        final inB = keptB.toSet();
        goesA = [for (final line in keptA) line >= 0 && !inB.contains(line)];
        goesB = [for (final line in keptB) line >= 0];
      }
    }
  }

  final merged = <String>[];
  var i = 0;
  var j = 0;
  final localOnly = <String>[];
  final remoteOnly = <String>[];
  bool flush() {
    // A base line that the other side removed or rewrote goes. Lines the
    // sides added stay.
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
    final pair = i < a.length ? pairs[i] : -1;
    if (pair == j) {
      if (!flush()) return null;
      merged.add(a[i]);
      i++;
      j++;
    } else if (i < a.length && pair < 0) {
      localOnly.add(goesA[i] ? _dropped : a[i]);
      i++;
    } else {
      remoteOnly.add(goesB[j] ? _dropped : b[j]);
      j++;
    }
  }
  if (!flush()) return null;
  // The base had a line twice, and each side removed another one of the two:
  // both still have the line, so its end is theirs to decide.
  final there = merged.toSet();
  final inRemote = b.toSet();
  if (a.any((line) => !there.contains(line) && inRemote.contains(line))) {
    return null;
  }
  final text = merged.join(newline) + (trailing ? newline : '');
  return utf8.encode(text);
}

/// Merges a note whose Typst helper one side renamed (`anthorum
/// rename-helper`) while the other side was edited: under one name the rename
/// is no change, so only the edit is left. Null when both sides use the same
/// name, or when they disagree beyond it.
Uint8List? _mergeRenamed(
  String local,
  String remote, {
  required String path,
  List<int>? base,
}) {
  String? name(String text) => helperImport.firstMatch(text)?.group(1);
  final names = {name(local), name(remote)};
  if (names.length < 2 || names.contains(null)) return null;
  String renamed(String text) => renameHelperCalls(text).text;
  final a = renamed(local);
  final b = renamed(remote);
  if (a == b) return utf8.encode(b);
  List<int>? from;
  if (base != null) {
    try {
      final text = renamed(utf8.decode(base));
      if (text == a) return utf8.encode(b);
      if (text == b) return utf8.encode(a);
      from = utf8.encode(text);
    } on FormatException {
      // Not text: merge without it.
    }
  }
  return mergeAddedLines(
    local: utf8.encode(a),
    remote: utf8.encode(b),
    path: path,
    base: from,
  );
}

/// The text both sides last agreed on, found again when one side only had its
/// helper renamed since: that side under the other name, if it has the agreed
/// [hash]. For a device that kept no copy of what it downloaded.
List<int>? baseBeforeRename(List<List<int>> sides, String hash) {
  for (final side in sides) {
    try {
      final text = utf8.decode(side);
      for (final name in helperNames) {
        final other = renameHelperCalls(text, to: name).text;
        if (other == text) continue;
        final bytes = utf8.encode(other);
        if (sha256.convert(bytes).toString() == hash) return bytes;
      }
    } on FormatException {
      continue; // Not text.
    }
  }
  return null;
}

/// Stands in for a base line that goes; dropped on flush.
/// Identity, not text, marks it, so a real line with this text is kept.
final String _dropped = String.fromCharCodes([0]);

/// For each line of [side], the line of [base] that it is, or -1 (on the
/// longest common subsequence of the two). Null when the two differ too much
/// to say.
List<int>? _keptFrom(List<String> base, List<String> side) {
  final pairs = _pairLines(base, side);
  if (pairs == null) return null;
  final kept = List.filled(side.length, -1);
  for (final (line, j) in pairs.indexed) {
    if (j >= 0) kept[j] = line;
  }
  return kept;
}

/// Line pairs compared at most in a table. A longer page is compared by its
/// differences instead ([pairFewChanges]).
const _maxCells = 4000000;

/// Added plus removed lines a long page may have; past this the files are not
/// notes two people typed into, and a conflict is the honest answer.
const _maxChanges = 1500;

/// For each line of [a], the index of the line of [b] it is paired with on a
/// longest common subsequence, or -1. Null when two long texts differ in more
/// than [_maxChanges] lines.
Int32List? _pairLines(List<String> a, List<String> b) {
  if (a.length * b.length > _maxCells) return pairFewChanges(a, b);
  final pairs = Int32List(a.length)..fillRange(0, a.length, -1);
  final lcs = _lcsTable(a, b);
  final width = b.length + 1;
  var i = 0;
  var j = 0;
  while (i < a.length && j < b.length) {
    if (a[i] == b[j]) {
      pairs[i++] = j++;
    } else if (lcs[(i + 1) * width + j] >= lcs[i * width + j + 1]) {
      i++;
    } else {
      j++;
    }
  }
  return pairs;
}

/// For each line of [a], the index of the line of [b] it is paired with, or -1,
/// for long texts with few differences (Myers' greedy diff): the work grows
/// with the number of changes, not with the square of the length. Null when
/// they differ in more than [_maxChanges] lines.
Int32List? pairFewChanges<T>(List<T> a, List<T> b) {
  final n = a.length;
  final m = b.length;
  final limit = n + m < _maxChanges ? n + m : _maxChanges;
  // reach[k + offset]: the furthest line of [a] on diagonal k = i - j.
  final offset = limit + 1;
  final reach = Int32List(2 * limit + 3);
  final steps = <Int32List>[];
  for (var d = 0; d <= limit; d++) {
    // Diagonals -d-1..d+1 as they were before this step, to walk back.
    steps.add(
      Int32List.sublistView(reach, offset - d - 1, offset + d + 2).sublist(0),
    );
    for (var k = -d; k <= d; k += 2) {
      final down =
          k == -d || (k != d && reach[offset + k - 1] < reach[offset + k + 1]);
      var i = down ? reach[offset + k + 1] : reach[offset + k - 1] + 1;
      var j = i - k;
      while (i < n && j < m && a[i] == b[j]) {
        i++;
        j++;
      }
      reach[offset + k] = i;
      if (i < n || j < m) continue;
      return _walkBack(steps, n, m);
    }
  }
  return null;
}

/// The pairs on the path that [pairFewChanges] found, from its last step.
Int32List _walkBack(List<Int32List> steps, int n, int m) {
  final pairs = Int32List(n)..fillRange(0, n, -1);
  var i = n;
  var j = m;
  for (var d = steps.length - 1; d >= 0; d--) {
    final before = steps[d];
    int reached(int k) => before[k + d + 1];
    final k = i - j;
    final down = k == -d || (k != d && reached(k - 1) < reached(k + 1));
    final fromK = down ? k + 1 : k - 1;
    final fromI = d == 0 ? 0 : reached(fromK);
    final fromJ = d == 0 ? 0 : fromI - fromK;
    while (i > fromI && j > fromJ) {
      pairs[--i] = --j;
    }
    i = fromI;
    j = fromJ;
  }
  return pairs;
}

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
  // An entry that both sides have is one entry; one that a side wrote twice
  // stays twice.
  final here = [for (final entry in left) entry.lines.join('\n')];
  final all =
      [
        for (final (index, entry) in left.indexed) (entry, 0, index),
        for (final (index, entry) in right.indexed)
          if (!here.remove(entry.lines.join('\n'))) (entry, 1, index),
      ]..sort((x, y) {
        final byTime = x.$1.minutes.compareTo(y.$1.minutes);
        if (byTime != 0) return byTime;
        final bySide = x.$2.compareTo(y.$2);
        return bySide != 0 ? bySide : x.$3.compareTo(y.$3);
      });
  return [for (final (entry, _, _) in all) ...entry.lines];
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

/// Merges two copies of a vault settings file (`_system/settings/*.json`) or
/// of derived app state ([_mergeableJsonFolders]) key by key, so two devices that each changed a different setting, or two
/// vaults paired for the first time, sync without a "both copies changed"
/// stop.
///
/// With [base] (the copy both sides last agreed on) the side that changed a
/// value wins and a key one side removed stays removed. Lists keep every item
/// either side added and drop the ones either side removed. A value both
/// sides changed differently keeps this device's choice, except an
/// extension switched on in either copy of `extensions.json`, which stays on.
/// Returns null for other files and for copies that aren't JSON objects or
/// lists.
Uint8List? mergeSettingsJson({
  required List<int> local,
  required List<int> remote,
  required String path,
  List<int>? base,
}) {
  if (!isMergedJsonPath(path)) return null;
  Object? read(List<int>? bytes) {
    if (bytes == null) return null;
    try {
      final json = jsonDecode(utf8.decode(bytes));
      return json is Map<String, dynamic> || json is List ? json : null;
    } on FormatException {
      return null;
    }
  }

  final mine = read(local);
  final theirs = read(remote);
  if (mine == null || theirs == null) return null;
  if ((mine is Map) != (theirs is Map)) return null;
  final extensions = path == '_system/settings/extensions.json';
  final merged = _mergeJson(
    read(base),
    mine,
    theirs,
    hasBase: base != null && read(base) != null,
    keyPath: const [],
    bothChanged: (keyPath, a, b) =>
        extensions &&
            keyPath.length == 2 &&
            keyPath.first == 'enabled' &&
            a is bool &&
            b is bool
        ? a || b
        // Two devices named the vault at once: both keep the same one.
        : path == vaultIdPath && a is String && b is String
        ? (a.compareTo(b) < 0 ? a : b)
        // When a member's last file was made: the later one.
        : path == groupSeenPath && a is String && b is String
        ? (a.compareTo(b) < 0 ? b : a)
        : a,
  );
  return Uint8List.fromList(
    utf8.encode('${const JsonEncoder.withIndent('  ').convert(merged)}\n'),
  );
}

/// JSON the app or its workers write (folders, or single files): settings and
/// lists the app keeps, plus derived state that is rebuilt anyway (topic
/// clusters, worker heartbeats, enrichment), which conflicted on the first
/// sync of a moved vault (2026-12-18: snapshot.json, proposals.json, history,
/// workers/Mac.json).
const _mergeableJsonFolders = [
  '_system/settings/',
  '_system/clusters/',
  '_system/workers/',
  '_system/enrich/',
  '_system/databases/',
  '_system/graph/',
  '_system/health/',
  '_system/favorites.json',
  '_system/news-desk.json',
  '_system/saved-searches.json',
  '_system/tag-synonyms.json',
  // What one person's devices know of a shared box: each opens other files of
  // changes, and a kept copy missing in the list would go to everyone.
  groupStatePath,
  groupAppliedPath,
  groupConflictsPath,
  groupSeenPath,
];

/// Whether [mergeSettingsJson] joins two copies of [path].
bool isMergedJsonPath(String path) =>
    path.endsWith('.json') && _mergeableJsonFolders.any(path.startsWith);

/// Folders where each file is one device's or worker's latest report, so the
/// newer report replaces the older one whole. Mixing two reports would make
/// counts nobody measured.
const _latestReportFolders = [
  '_system/reading/',
  '_system/screenshots/',
  // The healer's claims too: the latest choice holds, not a mix of two.
  '_system/heal/',
];

/// Whether sync settles two copies of [path] itself: a file the app writes, not
/// a person. [mergeSettingsJson], [mergeJsonLines] and [newerReport] do it.
bool isAppStatePath(String path) =>
    isMergedJsonPath(path) ||
    path.endsWith('.json') && _latestReportFolders.any(path.startsWith) ||
    path.startsWith('_system/') && path.endsWith('.jsonl');

/// The newer of two copies of a status report ([_latestReportFolders]), by the
/// latest time written inside it; null for other files and when either copy
/// has no time. File times are no help: a download sets them to now.
Uint8List? newerReport({
  required List<int> local,
  required List<int> remote,
  required String path,
}) {
  if (!path.endsWith('.json') || !_latestReportFolders.any(path.startsWith)) {
    return null;
  }
  final mine = _latestTime(local);
  final theirs = _latestTime(remote);
  if (mine == null || theirs == null) return null;
  return Uint8List.fromList(mine.isAfter(theirs) ? local : remote);
}

DateTime? _latestTime(List<int> bytes) {
  DateTime? latest;
  void visit(Object? value) {
    if (value is Map) {
      value.values.forEach(visit);
    } else if (value is List) {
      value.forEach(visit);
    } else if (value is String && _isoTime.hasMatch(value)) {
      final time = DateTime.tryParse(value);
      if (time != null && (latest == null || time.isAfter(latest!))) {
        latest = time;
      }
    }
  }

  try {
    visit(jsonDecode(utf8.decode(bytes)));
  } on FormatException {
    return null;
  }
  return latest;
}

final _isoTime = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}');

/// Merges two copies of an append-only app log (`_system/**.jsonl`, such as
/// the decision logs): every row of both, once, in time order when every row
/// has an `at` time. Null for other files and for copies that aren't JSON
/// rows.
Uint8List? mergeJsonLines({
  required List<int> local,
  required List<int> remote,
  required String path,
}) {
  if (!path.startsWith('_system/') || !path.endsWith('.jsonl')) return null;
  final rows = <(String, DateTime?)>[];
  final seen = <String>{};
  try {
    for (final copy in [remote, local]) {
      for (final line in const LineSplitter().convert(utf8.decode(copy))) {
        if (line.trim().isEmpty || !seen.add(line)) continue;
        final row = jsonDecode(line);
        final at = row is Map ? row['at'] : null;
        rows.add((line, at is String ? DateTime.tryParse(at) : null));
      }
    }
  } on FormatException {
    return null;
  }
  if (rows.every((row) => row.$2 != null)) {
    // List.sort is not stable; the index keeps rows of one moment in order.
    final order = rows.indexed.toList()
      ..sort((a, b) {
        final byTime = a.$2.$2!.compareTo(b.$2.$2!);
        return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
      });
    rows.setAll(0, [for (final (_, row) in order) row]);
  }
  return Uint8List.fromList(
    utf8.encode([for (final (line, _) in rows) '$line\n'].join()),
  );
}

bool _sameJson(Object? a, Object? b) =>
    jsonEncode(_sorted(a)) == jsonEncode(_sorted(b));

Object? _sorted(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return {for (final key in keys) key: _sorted(value[key])};
  }
  if (value is List) return value.map(_sorted).toList();
  return value;
}

/// The items of [list] by their id; null when one has none or two have the same.
Map<String, dynamic>? _byId(List<Object?> list) {
  final byId = <String, dynamic>{};
  for (final item in list) {
    if (item is! Map || item['id'] is! String) return null;
    if (byId.containsKey(item['id'])) return null;
    byId[item['id'] as String] = item;
  }
  return byId;
}

Object? _mergeJson(
  Object? base,
  Object? a,
  Object? b, {
  required bool hasBase,
  required List<String> keyPath,
  required Object? Function(List<String> keyPath, Object? a, Object? b)
  bothChanged,
}) {
  if (_sameJson(a, b)) return a;
  if (hasBase && _sameJson(a, base)) return b;
  if (hasBase && _sameJson(b, base)) return a;
  if (a is Map && b is Map) {
    final before = hasBase && base is Map ? base : null;
    final result = <String, dynamic>{};
    for (final key in {...a.keys, ...b.keys}.cast<String>()) {
      final inA = a.containsKey(key);
      final inB = b.containsKey(key);
      final inBase = before?.containsKey(key) ?? false;
      if (inA && inB) {
        result[key] = _mergeJson(
          before?[key],
          a[key],
          b[key],
          hasBase: inBase,
          keyPath: [...keyPath, key],
          bothChanged: bothChanged,
        );
      } else {
        final value = inA ? a[key] : b[key];
        // Removed on the other side: stays removed unless this side changed
        // it since, then the change is kept.
        if (inBase && _sameJson(value, before![key])) continue;
        result[key] = value;
      }
    }
    return result;
  }
  if (a is List && b is List) {
    // Things with an id (calendars): one that a side renamed is the same one.
    if ((_byId(a), _byId(b)) case (final mine?, final theirs?)) {
      final before = hasBase && base is List ? _byId(base) : null;
      final merged = _mergeJson(
        before,
        mine,
        theirs,
        hasBase: before != null,
        keyPath: keyPath,
        bothChanged: bothChanged,
      );
      return [...(merged! as Map).values];
    }
    final removed = <String>{};
    if (hasBase && base is List) {
      final inA = a.map((e) => jsonEncode(_sorted(e))).toSet();
      final inB = b.map((e) => jsonEncode(_sorted(e))).toSet();
      for (final item in base) {
        final key = jsonEncode(_sorted(item));
        if (!inA.contains(key) || !inB.contains(key)) removed.add(key);
      }
    }
    final seen = <String>{};
    final result = <Object?>[];
    for (final item in [...a, ...b]) {
      final key = jsonEncode(_sorted(item));
      if (removed.contains(key) || !seen.add(key)) continue;
      result.add(item);
    }
    return result;
  }
  return bothChanged(keyPath, a, b);
}
