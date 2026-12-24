import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/values.dart';

/// The daily-note reading-log line for [safeTitle] (already Typst-escaped).
/// [rating] null = finished, a number string '1'..'5' = stars, anything else
/// = trashed (deleted) — then [url], when non-empty, is appended as
/// #link("...") so a deleted article can still be found again.
String readingLogLine(
  String safeTitle, {
  String? rating,
  String? url,
  String verb = 'Read',
}) {
  if (verb != 'Read') return '- $verb: $safeTitle';
  final base = '- Read: $safeTitle';
  if (rating == null) return base;

  final n = int.tryParse(rating);
  if (n != null) {
    final clamped = n.clamp(0, 5);
    return '$base — ${'★' * clamped}${'☆' * (5 - clamped)}';
  }

  // Trashed.
  var line = '$base — 🗑';
  final rawUrl = url?.trim() ?? '';
  if (rawUrl.isNotEmpty) {
    final escaped = rawUrl.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
    line += ' #link("$escaped")';
  }
  return line;
}

String addedLogLine(String safeTitle) =>
    readingLogLine(safeTitle, verb: 'Added');

const kAddedBulkLimit = 10;

/// Returns titles for newly seen article notes and the updated device-local set.
({List<String> titles, Set<String> seen, bool changed, int bulk})
firstSeenArticles(Iterable<NoteRef> notes, Set<String>? seen) {
  final articles =
      notes
          .where(
            (note) =>
                note.kind == 'article' &&
                note.path.startsWith('articles/') &&
                note.id.isNotEmpty &&
                // An article without a title yet is not recorded, so it is
                // logged once its title arrives.
                note.title.trim().isNotEmpty,
          )
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  final fresh = [
    if (seen != null)
      for (final article in articles)
        if (!seen.contains(article.id)) article.title.trim(),
  ];
  final bulk = fresh.length > kAddedBulkLimit ? fresh.length : 0;
  final all = {...?seen, for (final article in articles) article.id};
  return (
    titles: bulk > 0 ? const [] : fresh,
    seen: all,
    changed: seen == null || all.length > seen.length,
    bulk: bulk,
  );
}

/// Applies today's reading-log [line] for [safeTitle] to the day note [source].
/// Pure, so callers can run it on the note's current text inside a serialized
/// mutation instead of on an earlier read.
String applyReadingLog(
  String source,
  String safeTitle,
  String line, {
  required bool rated,
}) {
  final heading = RegExp(
    r'^== Reading[ \t]*$',
    multiLine: true,
  ).firstMatch(source);
  if (heading == null) {
    return '${source.trimRight()}\n\n== Reading\n$line\n';
  }

  final headingEnd = heading.end;
  var cursor = headingEnd < source.length ? headingEnd + 1 : headingEnd;
  while (cursor < source.length) {
    final end = source.indexOf('\n', cursor);
    final lineEnd = end == -1 ? source.length : end;
    if (source.substring(cursor, lineEnd).trim().isNotEmpty) break;
    cursor = end == -1 ? source.length : end + 1;
  }

  final listStart = cursor;
  var alreadyLogged = false;
  final verb = RegExp(r'^- ([^:]+): ').firstMatch(line)?.group(1) ?? 'Read';
  final ownLine = RegExp(
    '^- ${RegExp.escape(verb)}: ${RegExp.escape(safeTitle)}'
    r'(?: — (?:[★☆]{5}|🗑(?: #link\(".*"\))?))?$',
  );
  while (cursor < source.length) {
    final end = source.indexOf('\n', cursor);
    final lineEnd = end == -1 ? source.length : end;
    final existing = source.substring(cursor, lineEnd);
    // A line indented after a list item belongs to that item.
    if (!existing.startsWith('- ') &&
        !(cursor > listStart &&
            (existing.startsWith(' ') || existing.startsWith('\t')))) {
      break;
    }
    if (existing.startsWith('- ') && ownLine.hasMatch(existing)) {
      if (rated) return source.replaceRange(cursor, lineEnd, line);
      alreadyLogged = true;
    }
    cursor = end == -1 ? source.length : end + 1;
  }
  if (alreadyLogged) return source;

  final insertAt = cursor == listStart && headingEnd < source.length
      ? headingEnd + 1
      : cursor == listStart
      ? headingEnd
      : cursor;
  final before = source.substring(0, insertAt);
  final newline = before.endsWith('\n') ? '' : '\n';
  return '$before$newline$line\n${source.substring(insertAt)}';
}

/// Today's line for a task added with "+" on [title]'s kanban (W66.N24).
String boardTaskLogLine(String entityId, String title, String task) =>
    '- Added task #$helperName.ref-note(${typstString(entityId)})[${escapeMarkup(title)}]: ${escapeMarkup(task)}';
