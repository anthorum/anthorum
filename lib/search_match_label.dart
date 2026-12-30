import 'package:anthorum_core/search_index.dart';
import 'package:anthorum_core/values.dart' show foldSearch;

/// The subtitle of a search row: the kind, plus why the row matched when
/// the title alone does not show it.
String searchMatchLabel(String kindLabel, PkmsSearchResult result) {
  final suffix = switch (result.matchedIn) {
    null || SearchMatch.title => null,
    SearchMatch.alias =>
      result.matchedAlias == null ? 'alias' : 'alias “${result.matchedAlias}”',
    SearchMatch.id => 'id',
    SearchMatch.tag => 'tag',
    SearchMatch.someWords => 'some of the words',
    SearchMatch.meaning => 'similar meaning',
    SearchMatch.text =>
      'text, ${result.textHits} ${result.textHits == 1 ? 'hit' : 'hits'}',
  };

  return suffix == null ? kindLabel : '$kindLabel · $suffix';
}

/// The first readable line of [source] that holds [query] (whole, else its
/// first matching word), as plain text for a search row; null if none.
/// "text, 1 hit" told nobody where (persona night N-013).
String? matchingLine(String source, String query, {int max = 90}) {
  final whole = foldSearch(query.trim());
  if (whole.isEmpty) return null;
  final words = [
    whole,
    ...whole.split(RegExp(r'\s+')).where((w) => w.length > 2),
  ];
  final lines = _plainLines(source).toList();
  for (final word in words) {
    for (final line in lines) {
      final at = foldSearch(line).indexOf(word);
      if (at < 0) continue;
      if (line.length <= max) return line;
      // keep the hit in view: start a little before it
      final start = (at - 20).clamp(0, line.length - max);
      final cut = line.substring(start, start + max).trim();
      return '${start > 0 ? '…' : ''}$cut${start + max < line.length ? '…' : ''}';
    }
  }
  return null;
}

/// The words of a [passage] of a page, on one line and without the code around
/// them; null when it holds only code. A passage is a cut of the file: the
/// first one of a page starts with its imports and its header, a later one can
/// start in the middle of a call.
String? passageText(String passage) {
  final text = _plainLines(
    _withoutCutCall(passage),
  ).join(' ').replaceAll(_spaces, ' ').trim();
  return text.isEmpty ? null : text;
}

/// [passage] without the end of a call it starts in, such as the last settings
/// of a task. The words of the task stay.
String _withoutCutCall(String passage) {
  final cut = _cutCall.firstMatch(passage);
  if (cut == null) return passage;
  final words =
      _quotedText.firstMatch(cut[0]!) ?? _cutWords.firstMatch(cut[0]!);
  return '${words?[1]?.replaceAll(r'\"', '"') ?? ''} '
      '${passage.substring(cut.end)}';
}

// The end of a call on the first line: the rest of its name or of a value, more
// settings, the closing bracket.
final _cutCall = RegExp(
  r'^(?:[\w.-]*\([^()"\n]*(?:"(?:[^"\\\n]|\\.)*"[^()"\n]*)*\)(?=\[)'
  r'|[ ]*"?[^"()\[\]\n]*"\)'
  r'|[^()\[\]\n]*?[\w-]*:[ ]*(?:"(?:[^"\\\n]|\\.)*"|[\w.-]+),?[ ]*\))\[?',
);

// The task's words when the cut left only the end of `text:`, or fell in them.
final _cutWords = RegExp(
  r'^(?:(?:(?:(?:e?x)?t)?:)?[ ]*")?((?:[^":\\]|\\.)*)",[ ]*[\w-]+:',
);

Iterable<String> _plainLines(String source) sync* {
  for (final raw in source.split('\n')) {
    final line = _plainLine(raw);
    if (line != null && _word.hasMatch(line)) yield line;
  }
}

final _spaces = RegExp(r'\s+');
final _word = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _shownText = RegExp(r'^#text\("((?:[^"\\]|\\.)*)"\)');
final _quotedText = RegExp(r'''text:\s*"((?:[^"\\]|\\.)*)"''');
final _leadMarks = RegExp(r'^\s*(?:=+|[-+]|/)\s+');
final _call = RegExp(r'#[\w.-]+(?:\([^)]*\))?\[');
// A call that shows no text of its own, also one the line breaks off in.
final _bareCall = RegExp(r'#[A-Za-z_][\w.-]*\([^)]*(?:\)|$)');

// One line of a page's header, such as `title: "Ana",`.
final _headerField = RegExp(r'^"?[\w-]+"?:\s*["(].*[,)]$');

// A line of a table: its cells hold the words, the rest is code.
final _tableLine = RegExp(r'^(?:#?table(?:\.\w+)?\(|\[)');
final _tableCell = RegExp(r'\[((?:\\.|[^\[\]]|\[(?:\\.|[^\[\]])*\])*)\]');
final _tableSetting = RegExp(
  r'^(?:columns|rows|align|fill|stroke|inset|(?:column-|row-)?gutter):.*,$',
);

String? _plainLine(String raw) {
  final line = raw.trim();
  if (line.isEmpty || line.startsWith('//')) return null;
  if (_tableSetting.hasMatch(line)) return null;
  if (_tableLine.hasMatch(line)) {
    return [
      for (final cell in _tableCell.allMatches(line))
        if (_plainLine(cell[1]!) case final text? when text.isNotEmpty) text,
    ].join(' · ');
  }
  final quoted = _shownText.firstMatch(line) ?? _quotedText.firstMatch(line);
  if (quoted != null) return quoted.group(1)!.replaceAll(r'\"', '"');
  if (_headerField.hasMatch(line)) return null;
  // settings and calls with no visible text (#import, #set, #tylog.meta(...))
  if (line.startsWith('#') && !line.contains('[')) return null;
  return line
      .replaceFirst(_leadMarks, '')
      .replaceAll(_call, '')
      .replaceAll(_bareCall, '')
      .replaceAll(RegExp(r'[\]*_]'), '')
      .trim();
}
