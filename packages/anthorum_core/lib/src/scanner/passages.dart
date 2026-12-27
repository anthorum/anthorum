part of '../scanner.dart';

/// A quoted passage from a page, with nearby text for re-anchoring.
class Passage {
  const Passage({
    required this.id,
    required this.page,
    required this.quote,
    this.prefix = '',
    this.suffix = '',
    this.comment,
  });

  final String id;
  final int page;
  final String quote;
  final String prefix;
  final String suffix;
  final String? comment;

  /// Whether [other] marks the same place: the same words with the same text
  /// around them. A mark without that text stands for any place of its page.
  bool marksSame(Passage other) {
    bool bare(Passage p) => p.prefix.trim().isEmpty && p.suffix.trim().isEmpty;
    return page == other.page &&
        quote == other.quote &&
        (bare(this) ||
            bare(other) ||
            prefix.trim() == other.prefix.trim() &&
                suffix.trim() == other.suffix.trim());
  }
}

/// Serializes a passage as one physical line of Typst source.
String passageSource(Passage p) =>
    '#$helperName.passage(id: ${_passageString(p.id)}, page: ${p.page}, '
    'quote: ${_passageString(p.quote)}, prefix: ${_passageString(p.prefix)}, '
    'suffix: ${_passageString(p.suffix)}, '
    'comment: ${p.comment == null ? 'none' : _passageString(p.comment!)})';

/// Parses well-formed `tylog.passage` calls and ignores malformed calls.
List<Passage> parsePassages(String source) => [
  for (final (_, passage) in _locatePassages(source)) passage,
];

/// The passages of [source] with where each call starts.
List<(int, Passage)> _locatePassages(String source) {
  final result = <(int, Passage)>[];
  for (final call in locateTypstCalls(source, names: const {'tylog.passage'})) {
    final id = _passageStringField(call.source, 'id');
    final quote = _passageStringField(call.source, 'quote');
    final pageField = _locateTopLevelField(call.source, 'page');
    if (id == null || quote == null || pageField == null) continue;
    final page = int.tryParse(
      call.source.substring(pageField.valueStart, pageField.valueEnd).trim(),
    );
    if (page == null) continue;
    result.add((
      call.start,
      Passage(
        id: id,
        page: page,
        quote: quote,
        prefix: _passageStringField(call.source, 'prefix') ?? '',
        suffix: _passageStringField(call.source, 'suffix') ?? '',
        comment: _passageCommentField(call.source),
      ),
    ));
  }
  return result;
}

/// A section heading or a marked passage that a link can point at.
class PagePart {
  const PagePart.heading(String this.heading, this.level) : passage = null;
  const PagePart.passage(Passage this.passage) : heading = null, level = 0;

  final String? heading;
  final int level;
  final Passage? passage;
}

final _headingLine = RegExp(
  r'(=+)[ \t]+(.*?)[ \t]*(?:<[^<>\n]*>)?[ \t\r]*$',
  multiLine: true,
);

/// Headings (outside raw text and comments, label suffix dropped) and passages of
/// [source], in page order.
List<PagePart> pageParts(String source) {
  final found = <(int, PagePart)>[];
  _visitLive(source, (at, inCode) {
    if (inCode ||
        source.codeUnitAt(at) != 61 ||
        (at > 0 && source.codeUnitAt(at - 1) != 10)) {
      return null;
    }
    final match = _headingLine.matchAsPrefix(source, at);
    if (match != null && match[2]!.isNotEmpty) {
      found.add((at, PagePart.heading(match[2]!, match[1]!.length)));
    }
    return null;
  });
  for (final (at, passage) in _locatePassages(source)) {
    found.add((at, PagePart.passage(passage)));
  }
  found.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, part) in found) part];
}

/// Adds a passage at the end of the marked passages section.
String appendPassage(String source, Passage p) {
  if (parsePassages(source).any(p.marksSame)) return source;

  final lines = source.split('\n');
  var heading = -1;
  for (var i = 0; i < lines.length; i++) {
    if (lines[i] == '= Marked passages') {
      heading = i;
      break;
    }
  }
  if (heading == -1) {
    final withFinalNewline = source.endsWith('\n') ? source : '$source\n';
    return '$withFinalNewline\n= Marked passages\n\n${passageSource(p)}\n';
  }

  var sectionEnd = lines.length;
  for (var i = heading + 1; i < lines.length; i++) {
    if (lines[i].startsWith('= ')) {
      sectionEnd = i;
      break;
    }
  }
  var lastContentLine = heading;
  for (var i = heading + 1; i < sectionEnd; i++) {
    if (lines[i].trim().isNotEmpty) lastContentLine = i;
  }
  lines.insert(lastContentLine + 1, passageSource(p));
  return lines.join('\n');
}

/// Replaces or adds the comment field on the passage with [id].
String setPassageComment(String source, String id, String? comment) {
  final replacementValue = comment == null ? 'none' : _passageString(comment);
  for (final call in locateTypstCalls(source, names: const {'tylog.passage'})) {
    if (_passageStringField(call.source, 'id') != id) continue;
    final field = _locateTopLevelField(call.source, 'comment');
    final updatedCall = field == null
        ? _insertPassageComment(call.source, replacementValue)
        : call.source.replaceRange(
            field.valueStart,
            field.valueEnd,
            replacementValue,
          );
    return source.replaceRange(call.start, call.end, updatedCall);
  }
  return source;
}

/// Creates a readable passage id with a three-character random suffix.
String newPassageId(String stem, int page, math.Random random) {
  const alphabet = 'abcdefghijklmnopqrstuvwxyz0123456789';
  final suffix = StringBuffer();
  for (var i = 0; i < 3; i++) {
    suffix.write(alphabet[random.nextInt(36)]);
  }
  return '$stem-p$page-$suffix';
}

/// Builds a passage from a selection with up to 32 characters of context.
Passage passageFromSelection({
  required String pageText,
  required int start,
  required int end,
  required int page,
  required String id,
}) => Passage(
  id: id,
  page: page,
  quote: pageText.substring(start, end),
  prefix: pageText.substring(math.max(0, start - 32), start),
  suffix: pageText.substring(end, math.min(pageText.length, end + 32)),
);

String? _passageStringField(String callSource, String name) {
  final field = _locateTopLevelField(callSource, name);
  if (field == null) return null;
  return _decodePassageString(
    callSource.substring(field.valueStart, field.valueEnd).trim(),
  );
}

String? _passageCommentField(String callSource) {
  final field = _locateTopLevelField(callSource, 'comment');
  if (field == null) return null;
  final raw = callSource.substring(field.valueStart, field.valueEnd).trim();
  if (raw == 'none') return null;
  return _decodePassageString(raw);
}

String _passageString(String value) =>
    typstString(value).replaceAll('\n', r'\n').replaceAll('\t', r'\t');

String? _decodePassageString(String raw) {
  if (raw.length < 2 || raw[0] != '"' || raw[raw.length - 1] != '"') {
    return null;
  }
  final result = StringBuffer();
  for (var i = 1; i < raw.length - 1; i++) {
    final char = raw[i];
    if (char != r'\' || i + 1 >= raw.length - 1) {
      result.write(char);
      continue;
    }
    final escaped = raw[++i];
    switch (escaped) {
      case 'n':
        result.write('\n');
      case 't':
        result.write('\t');
      default:
        result.write(escaped);
    }
  }
  return result.toString();
}

String _insertPassageComment(String callSource, String value) {
  final close = callSource.lastIndexOf(')');
  if (close < 0) return callSource;
  var insertAt = close;
  while (insertAt > 0 && _isSpace(callSource.codeUnitAt(insertAt - 1))) {
    insertAt--;
  }
  final separator = insertAt > 0 && callSource[insertAt - 1] == ','
      ? ' '
      : ', ';
  return callSource.replaceRange(
    insertAt,
    close,
    '${separator}comment: $value',
  );
}
