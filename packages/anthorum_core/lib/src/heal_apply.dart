import 'dart:convert';
import 'dart:math' show max, min;

import 'package:crypto/crypto.dart';

import 'heal_record.dart';

/// `projects/thesis/` is never touched: both functions throw [ArgumentError] on such a path.
bool isHealProtectedPath(String path) => path.startsWith('projects/thesis/');

/// sha1 hex of the UTF-8 bytes of [text].
String healSha(String text) => sha1.convert(utf8.encode(text)).toString();

void _guard(List<HealEdit> edits) {
  for (final edit in edits) {
    if (isHealProtectedPath(edit.path) || edit.path != edits.first.path) {
      throw ArgumentError('Protected or mixed edit paths');
    }
  }
}

/// [current] with every edit of [r] applied, or null when it cannot be done safely.
String? applyEdits(String current, HealRecord r) =>
    applyEditsWithLines(current, r)?.text;

/// [applyEdits], and for each edit (by place) what [revertEdits] needs to find
/// it again on a page that changed: the [healSha] of the whole lines it stands
/// in now, where in them it starts, and [_lineWords] around it. Kept as
/// `evidence['lines']`.
({String text, List<Object> lines})? applyEditsWithLines(
  String current,
  HealRecord r,
) {
  final edits = r.edits;
  _guard(edits);
  if (edits.isEmpty) return null;
  if (edits.any((e) => e.before.isEmpty && e.start == 0)) {
    return edits.length == 1 && current.isEmpty
        ? (text: edits.first.after, lines: const [])
        : null;
  }
  final sorted = [...edits]..sort((a, b) => a.start.compareTo(b.start));
  final List<int> places;
  if (edits.every(
    (e) =>
        e.start >= 0 &&
        e.start <= current.length &&
        current.startsWith(e.before, e.start),
  )) {
    places = [for (final edit in sorted) edit.start];
  } else {
    final first = edits.first;
    if (first.before.isEmpty ||
        edits.any((e) => e.before != first.before || e.after != first.after)) {
      return null;
    }
    places = [for (final m in first.before.allMatches(current)) m.start];
    if (places.length != edits.length) return null;
  }
  for (var i = sorted.length - 1; i >= 0; i--) {
    current = current.replaceRange(
      places[i],
      places[i] + sorted[i].before.length,
      sorted[i].after,
    );
  }
  final lines = <Object>[];
  var delta = 0;
  for (final (i, edit) in sorted.indexed) {
    final start = places[i] + delta;
    delta += edit.after.length - edit.before.length;
    final end = start + edit.after.length;
    final line = _lineStart(current, start);
    if (edit.after.isEmpty && line == start) {
      lines.add([_markAbove(current, start), _markBelow(current, start)]);
      continue;
    }
    lines.add([
      healSha(current.substring(line, _lineEnd(current, end))),
      start - line,
      _lineWords(current, start, end),
    ]);
  }
  return (text: current, lines: lines);
}

int _lineStart(String text, int at) =>
    at == 0 ? 0 : text.lastIndexOf('\n', at - 1) + 1;

int _lineEnd(String text, int at) {
  final end = text.indexOf('\n', at);
  return end < 0 ? text.length : end;
}

/// A mark for all words of the line before [start] and after [end]; empty when
/// there are none. A link counts as its label, so that another repair on the
/// line, which gives a link a new target or makes it plain text, changes
/// nothing here.
String _lineWords(String text, int start, int end) {
  final sides = [
    for (final part in [
      text.substring(_lineStart(text, start), start),
      text.substring(end, _lineEnd(text, end)),
    ])
      _word
          .allMatches(part.replaceAll(_linkTarget, ' '))
          .map((m) => m[0]!)
          .join(' '),
  ];
  return sides.every((side) => side.isEmpty) ? '' : healSha(sides.join('\n'));
}

final _word = RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true);
final _wordEnd = RegExp(r'[\p{L}\p{M}\p{N}]$', unicode: true);

/// `#name.call("target")` before its label, and `[[target|`.
final _linkTarget = RegExp(
  r'#[\w-]+(?:\.[\w-]+)*\((?:"(?:[^"\\\n]|\\.)*"|[^()"\n])*\)|\[\[[^\[\]|\n]*\|',
);

/// Whether [start] to [end] cuts no word in two: "Ann" is not in "Anna".
bool _isWhole(String text, int start, int end) => [start, end].every(
  (at) =>
      !_wordEnd.hasMatch(text.substring(max(0, at - 2), at)) ||
      _word.matchAsPrefix(text, at) == null,
);

/// Where [edit] stands in [current] when something else on its line changed:
/// the one place with the same words ([words]) around it. Null when it can't
/// be told for sure.
int? _placeInChangedLine(String current, HealEdit edit, String words) {
  if (words.isEmpty) return null;
  final places = [
    for (final m in edit.after.allMatches(current))
      if (_isWhole(current, m.start, m.end) &&
          _lineWords(current, m.start, m.end) == words)
        m.start,
  ];
  return places.length == 1 ? places.single : null;
}

/// A line as another repair leaves it: its words, a link counting as its label.
String _lineMark(String text, int at) {
  final line = text.substring(at, _lineEnd(text, at));
  final words = _word
      .allMatches(line.replaceAll(_linkTarget, ' '))
      .map((m) => m[0]!)
      .join(' ');
  return healSha(words.isEmpty ? line : words);
}

/// The marks of the lines around the line start [at]; empty at an end of the
/// page.
String _markAbove(String text, int at) =>
    at == 0 ? '' : _lineMark(text, _lineStart(text, at - 1));

String _markBelow(String text, int at) =>
    at == text.length ? '' : _lineMark(text, at);

/// Where to put back lines that stood between the lines marked [above] and
/// [below]. [expected] is where they stood on the page as it was found, which
/// orders them among other removed lines that are back already.
int? _placeOfRemoved(
  String current,
  List<int> starts,
  String above,
  String below,
  int expected,
) {
  final over = [for (final at in starts) _markAbove(current, at)];
  final under = [for (final at in starts) _markBelow(current, at)];
  final between = [
    for (final (i, at) in starts.indexed)
      if (over[i] == above && under[i] == below) at,
  ];
  if (between.length == 1) return between.single;
  if (between.isNotEmpty) {
    return between.contains(expected) ? expected : null;
  }
  int? only(List<String> marks, String mark) {
    if (mark.isEmpty) return null;
    final found = [
      for (final (i, at) in starts.indexed)
        if (marks[i] == mark) at,
    ];
    return found.length == 1 ? found.single : null;
  }

  // One of the two is gone or is not next to the other any more.
  final low = only(over, above);
  final high = only(under, below);
  if (low == null && high == null) return null;
  if (low != null && high != null && low > high) return null;
  if (low != null && expected < low) return low;
  if (high != null && expected > high) return high;
  return starts.contains(expected) ? expected : low ?? high;
}

/// Where the texts of [sorted] stand in [current], found by the [lines] that
/// were written down with them, or null when they can't be told for sure.
/// [expected] are their places on a page that did not change otherwise.
List<int>? _repairedPlaces(
  String current,
  List<HealEdit> sorted,
  List<Object?> lines,
  List<int> expected,
) {
  if (lines.length != sorted.length) return null;
  final starts = [0, for (final m in '\n'.allMatches(current)) m.end];
  final places = <int>[];
  for (final (i, edit) in sorted.indexed) {
    if (edit.after.isEmpty) {
      if (lines[i] case [final String above, final String below]) {
        final place = _placeOfRemoved(
          current,
          starts,
          above,
          below,
          expected[i],
        );
        if (place == null) return null;
        places.add(place);
        continue;
      }
      return null;
    }
    if (lines[i] case [final String sha, final int column, ...final rest]) {
      final found = [
        for (final start in starts)
          if (current.startsWith(
                edit.after,
                min(start + column, current.length),
              ) &&
              healSha(
                    current.substring(
                      start,
                      _lineEnd(current, start + column + edit.after.length),
                    ),
                  ) ==
                  sha)
            start + column,
      ];
      // The same line twice: both must be repaired ones.
      final same = [
        for (final (j, other) in lines.indexed)
          if (other case [final String s, final int c, ...]
              when s == sha &&
                  c == column &&
                  sorted[j].after == edit.after &&
                  sorted[j].before == edit.before)
            j,
      ];
      if (found.length == same.length) {
        places.add(found[same.indexOf(i)]);
        continue;
      }
      final place = switch (rest) {
        [final String words, ...] => _placeInChangedLine(current, edit, words),
        _ => null,
      };
      if (place == null) return null;
      places.add(place);
    } else {
      return null;
    }
  }
  // One text can be a part of the other.
  for (var i = 0; i < places.length; i++) {
    for (var j = 0; j < places.length; j++) {
      if (i != j &&
          places[i] <= places[j] &&
          places[j] < places[i] + sorted[i].after.length) {
        return null;
      }
    }
  }
  return places;
}

/// [current] with [r] undone, or null ("cannot undo automatically").
String? revertEdits(String current, HealRecord r) {
  final edits = r.edits;
  _guard(edits);
  if (edits.isEmpty || edits.any((e) => e.before.isEmpty && e.start == 0)) {
    return null;
  }
  final sorted = [...edits]..sort((a, b) => a.start.compareTo(b.start));
  var delta = 0;
  final positions = <int>[];
  for (final edit in sorted) {
    positions.add(edit.start + delta);
    delta += edit.after.length - edit.before.length;
  }
  if (healSha(current) == r.shaAfter[edits.first.path] &&
      List.generate(sorted.length, (i) => i).every(
        (i) =>
            positions[i] >= 0 &&
            positions[i] <= current.length &&
            current.startsWith(sorted[i].after, positions[i]),
      )) {
    for (var i = sorted.length - 1; i >= 0; i--) {
      current = current.replaceRange(
        positions[i],
        positions[i] + sorted[i].after.length,
        sorted[i].before,
      );
    }
    return current;
  }
  if (r.evidence['lines'] case final List<Object?> lines) {
    final places = _repairedPlaces(current, sorted, lines, positions);
    if (places == null) return null;
    // Lines removed next to each other go back to one place, the last first.
    final order = [for (var i = 0; i < places.length; i++) i]
      ..sort(
        (a, b) => places[a] == places[b] ? b - a : places[b] - places[a],
      );
    for (final i in order) {
      current = current.replaceRange(
        places[i],
        places[i] + sorted[i].after.length,
        sorted[i].before,
      );
    }
    return current;
  }
  // A repair from before the lines were written down.
  final first = edits.first;
  if (edits.any((e) => e.before != first.before || e.after != first.after)) {
    // The page changed elsewhere: undo each edit where its text is still
    // there exactly once, all or none.
    for (final edit in edits) {
      if (edit.after.isEmpty) return null;
      // Formatting is repaired by the line: the same words inside another
      // line are not what was repaired.
      final places = formatDetectorTier.containsKey(r.detector)
          ? RegExp(
              '^${RegExp.escape(edit.after)}\$',
              multiLine: true,
            ).allMatches(current).toList()
          : edit.after.allMatches(current).toList();
      if (places.length != 1 ||
          !_isWhole(current, places.single.start, places.single.end)) {
        return null;
      }
      current = current.replaceRange(
        places.single.start,
        places.single.end,
        edit.before,
      );
    }
    return current;
  }
  if (first.after.isEmpty) return null;
  final places = first.after.allMatches(current);
  return places.length == edits.length &&
          places.every((m) => _isWhole(current, m.start, m.end))
      ? current.replaceAll(first.after, first.before)
      : null;
}

/// What a card shows: [before] and [after] are the first edit with up to [context]
/// characters of the file on each side (newlines shown as a space, `…` where cut).
({String before, String after}) healPreview(
  String source,
  HealRecord r, {
  int context = 40,
}) {
  if (r.edits.isEmpty) return (before: '', after: '');
  final edit = r.edits.first;
  if (edit.before.isEmpty && edit.start == 0) {
    final limit = context * 2;
    final after = edit.after.length > limit
        ? '${edit.after.substring(0, limit)}…'
        : edit.after;
    return (before: '', after: after.replaceAll('\n', ' '));
  }
  final start = edit.start.clamp(0, source.length);
  final end = (start + edit.before.length).clamp(start, source.length);
  final left = (start - context).clamp(0, source.length);
  final right = (end + context).clamp(0, source.length);
  final prefix = '${left > 0 ? '…' : ''}${source.substring(left, start)}';
  final suffix =
      '${source.substring(end, right)}${right < source.length ? '…' : ''}';
  // A table can be long: a card shows its start.
  String cut(String text) =>
      text.length > 240 ? '${text.substring(0, 240)}…' : '$text$suffix';
  return (
    before: '$prefix${cut(edit.before)}'.replaceAll('\n', ' '),
    after: '$prefix${cut(edit.after)}'.replaceAll('\n', ' '),
  );
}

/// One place that a repair changes: its whole lines now and after it, and the
/// lines [above] and [below] when the repair takes the lines away.
class HealExample {
  const HealExample(
    this.before,
    this.after, {
    this.above = '',
    this.below = '',
  });
  final String before, after, above, below;
}

/// The first [limit] places that [r] changes in [source], as whole lines. A
/// place that is not there any more shows its edit alone.
List<HealExample> healExamples(String source, HealRecord r, {int limit = 2}) {
  final edits = [...r.edits]..sort((a, b) => a.start.compareTo(b.start));
  final examples = <HealExample>[];
  for (var i = 0; i < edits.length && examples.length < limit; i++) {
    final edit = edits[i];
    if (edit.before.isEmpty ||
        edit.start < 0 ||
        edit.start > source.length ||
        !source.startsWith(edit.before, edit.start)) {
      examples.add(HealExample(edit.before, edit.after));
      continue;
    }
    // A removed line is given with its line break.
    var last = edit.start + edit.before.length;
    if (edit.before.endsWith('\n')) last--;
    final start = _lineStart(source, edit.start);
    var end = _lineEnd(source, last);
    final here = [edit];
    while (i + 1 < edits.length && edits[i + 1].start < end) {
      final next = edits[++i];
      here.add(next);
      end = max(end, _lineEnd(source, next.start + next.before.length));
    }
    var after = source.substring(start, min(end + 1, source.length));
    for (final e in here.reversed) {
      final at = e.start - start;
      if (!after.startsWith(e.before, at)) continue;
      after = after.replaceRange(at, at + e.before.length, e.after);
    }
    final gone = after.trim().isEmpty;
    examples.add(
      HealExample(
        source.substring(start, end),
        after.trimRight(),
        above: gone && start > 0
            ? source.substring(_lineStart(source, start - 1), start - 1)
            : '',
        below: gone && end < source.length
            ? source.substring(end + 1, _lineEnd(source, end + 1))
            : '',
      ),
    );
  }
  return examples;
}
