import 'dart:convert';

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
String? applyEdits(String current, HealRecord r) {
  final edits = r.edits;
  _guard(edits);
  if (edits.isEmpty) return null;
  if (edits.any((e) => e.before.isEmpty && e.start == 0)) {
    return edits.length == 1 && current.isEmpty ? edits.first.after : null;
  }
  if (edits.every(
    (e) =>
        e.start >= 0 &&
        e.start <= current.length &&
        current.startsWith(e.before, e.start),
  )) {
    final sorted = [...edits]..sort((a, b) => b.start.compareTo(a.start));
    for (final edit in sorted) {
      current = current.replaceRange(
        edit.start,
        edit.start + edit.before.length,
        edit.after,
      );
    }
    return current;
  }
  final first = edits.first;
  if (first.before.isEmpty ||
      edits.any((e) => e.before != first.before || e.after != first.after)) {
    return null;
  }
  return first.before.allMatches(current).length == edits.length
      ? current.replaceAll(first.before, first.after)
      : null;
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
