import 'enrich.dart' show autoEntitiesMarker, appendAboveAutoBlock;
import 'values.dart' show escapeMarkup, rawFenceAfter;

final _headingLine = RegExp(r'^(=+)\s+(.*?)\s*$');

/// Replaces the body of the section headed [heading] (Typst `= `, `== `, ...,
/// matched by its text, case ignored) with [body], up to the next heading of
/// the same or a higher level, the generated entities block, or the end.
///
/// A missing section is added at the end, above the generated block, as a
/// level-[newLevel] heading. Headings before the note's header, inside raw
/// blocks or in the generated block are never matched.
String replaceNoteSection(
  String source,
  String heading,
  String body, {
  int headerEnd = 0,
  int newLevel = 2,
}) {
  final lines = source.split('\n');
  final wanted = heading.trim().toLowerCase();
  var offset = 0;
  var fence = 0;
  int? start, level;
  var end = lines.length;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final lineStart = offset;
    offset += line.length + 1;
    if (line.trim() == autoEntitiesMarker) {
      if (start != null) end = i;
      break;
    }
    final inRaw = fence > 0;
    fence = rawFenceAfter(line, fence);
    if (inRaw || lineStart < headerEnd) continue;
    final match = _headingLine.firstMatch(line);
    if (match == null) continue;
    if (start != null && match[1]!.length <= level!) {
      end = i;
      break;
    }
    if (start == null && match[2]!.toLowerCase() == wanted) {
      start = i;
      level = match[1]!.length;
    }
  }
  final text = body.replaceFirst(RegExp(r'\s+$'), '');
  if (start == null) {
    return appendAboveAutoBlock(
      source,
      '\n${'=' * newLevel} ${escapeMarkup(heading.trim())}\n\n$text',
    );
  }
  final before = lines.sublist(0, start + 1);
  final after = lines.sublist(end);
  return [
    ...before,
    '',
    if (text.isNotEmpty) ...[text, ''],
    ...after,
  ].join('\n');
}

/// The heading level of the section [heading] in [source], or null.
int? noteSectionLevel(String source, String heading) {
  final wanted = heading.trim().toLowerCase();
  var fence = 0;
  for (final line in source.split('\n')) {
    if (line.trim() == autoEntitiesMarker) return null;
    final inRaw = fence > 0;
    fence = rawFenceAfter(line, fence);
    if (inRaw) continue;
    final match = _headingLine.firstMatch(line);
    if (match != null && match[2]!.toLowerCase() == wanted) {
      return match[1]!.length;
    }
  }
  return null;
}
