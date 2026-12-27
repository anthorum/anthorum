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
/// in now, where in them it starts, and the words around it. Kept as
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
    lines.add([
      healSha(current.substring(line, _lineEnd(current, end))),
      start - line,
      _wordsAround(current, start, end).join(' '),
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

/// The words of the line around [start] to [end], up to 60 characters away. The
/// helper's own words stand in every link and tell nothing.
Set<String> _wordsAround(String text, int start, int end) {
  final from = max(_lineStart(text, start), start - 60);
  final to = min(_lineEnd(text, end), end + 60);
  return {
    for (final part in [text.substring(from, start), text.substring(end, to)])
      for (final word in _word.allMatches(part)) word[0]!.toLowerCase(),
  }.difference(const {'tylog', 'anthorum', 'ref', 'note'});
}

final _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);

/// Where the one text of [edit] stands in [current], when at least half of the
/// words that stood around it ([around]) still do: another repair, or the
/// person, changed its line. Null when it can't be told.
int? _placeInChangedLine(String current, HealEdit edit, String around) {
  final at = current.indexOf(edit.after);
  if (at < 0 || current.indexOf(edit.after, at + 1) >= 0) return null;
  final words = around.split(' ').where((w) => w.isNotEmpty).toSet();
  if (words.isEmpty) return null;
  final now = _wordsAround(current, at, at + edit.after.length);
  return now.intersection(words).length * 2 >= words.length ? at : null;
}

/// Where the texts of [sorted] stand in [current], found by the [lines] that
/// were written down with them, or null when they can't be told for sure.
List<int>? _repairedPlaces(
  String current,
  List<HealEdit> sorted,
  List<Object?> lines,
) {
  if (lines.length != sorted.length) return null;
  final starts = [0, for (final m in '\n'.allMatches(current)) m.end];
  final places = <int>[];
  for (final (i, edit) in sorted.indexed) {
    if (edit.after.isEmpty) return null;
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
        [final String around, ...] => _placeInChangedLine(
          current,
          edit,
          around,
        ),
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
    final places = _repairedPlaces(current, sorted, lines);
    if (places == null) return null;
    final order = [for (var i = 0; i < places.length; i++) i]
      ..sort((a, b) => places[b].compareTo(places[a]));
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
      if (places.length != 1) return null;
      current = current.replaceRange(
        places.single.start,
        places.single.end,
        edit.before,
      );
    }
    return current;
  }
  if (first.after.isEmpty) return null;
  return first.after.allMatches(current).length == edits.length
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
