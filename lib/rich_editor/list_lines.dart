import 'math_syntax.dart';

/// The lines of a list, from the page (`- `, `+ `, `7. `) to what the editor
/// shows (`• `, `7. `) and back.

/// A Typst list marker at the start of a line: indent, then `-`/`+`/`N.`,
/// then whitespace *or* end-of-line. Requiring the separator is what keeps
/// `-foo` (not a list item) and `1.5` out, while still matching a marker with
/// no content after it: the empty trailing bullet every Logseq page carries.
final _listMarker = RegExp(r'^([ \t]*)(?:([-+])|(\d+)\.)(?:[ \t]+|$)');

/// The list [source] as the editor shows it, and the number its numbered
/// lines start at.
///
/// Indent is content: it is what makes a Typst list nest. It stays in front of
/// the glyph, so [writeListLines] can put the `- `/`+ ` back where it was.
///
/// A line with no marker is a *continuation* of the item above it (a Logseq
/// block is often several lines long) and stays without a glyph: a glyph means
/// a marker, so exactly the lines that had one get it back.
(String, int) showListLines(String source) {
  var start = 1;
  int? number;
  final shown = mapLinesOutsideMath(source, (line) {
    final marker = _listMarker.firstMatch(line);
    if (marker == null) return line;
    final indent = marker.group(1)!;
    final content = line.substring(marker.end);
    if (marker.group(2) == '-') return '$indent• $content';
    // Only the first number counts: the rest is written back as `+`.
    final own = number ?? (start = int.tryParse(marker.group(3) ?? '') ?? 1);
    number = own + 1;
    return '$indent$own. $content';
  });
  return (shown, start);
}

/// The inverse of [showListLines]: a number becomes `+`, the first one [start]
/// when that is not 1.
String writeListLines(String shown, int start) {
  var pending = start != 1;
  return mapLinesOutsideMath(shown, (line) {
    final glyph = RegExp(r'^([ \t]*)(?:(•)|(\d+)\.)[ \t]*').firstMatch(line);
    if (glyph == null) return line;
    final String marker;
    if (glyph.group(2) != null) {
      marker = '-';
    } else {
      marker = pending ? '$start.' : '+';
      pending = false;
    }
    return '${glyph.group(1)}$marker ${line.substring(glyph.end)}';
  });
}

/// The start of a list made of [shown], a part of a list that started at
/// [start]: only the part with that first number keeps it.
int listStartIn(String shown, int start) {
  final first = RegExp(
    r'^[ \t]*(\d+)\.(?:[ \t]|$)',
    multiLine: true,
  ).firstMatch(shown);
  return first != null && int.tryParse(first.group(1)!) == start ? start : 1;
}

/// Indented markers count too: block classification skips leading whitespace,
/// so `  - x` re-parses as a list just as `- x` does.
final _leadingBlockMarker = RegExp(r'^([ \t]*)(?:=+ |[-+] |\d+\. )');

/// A paragraph line that begins with a Typst block marker (`= ` heading,
/// `- `/`+ ` list, `N. ` enum) is a *paragraph* here, not that construct, but
/// written as it is it would re-parse as the other kind, so `toSource`
/// validation fails and the edit silently reverts (the "can't press Enter /
/// paste a list" bug). Escaping the first character keeps the visible text
/// identical while making the line parse, and Typst-render, as literal prose.
String escapeListMarkers(String content) =>
    mapLinesOutsideMath(content, (line) {
      final marker = _leadingBlockMarker.firstMatch(line);
      // The escape goes *after* the indent: a leading `\ ` is a non-breaking
      // space in Typst, not an escaped marker.
      return marker == null
          ? line
          : '${marker[1]}\\${line.substring(marker[1]!.length)}';
    });
