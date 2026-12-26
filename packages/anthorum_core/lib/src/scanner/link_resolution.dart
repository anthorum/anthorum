part of '../scanner.dart';

class RefNoteCall {
  const RefNoteCall({
    required this.start,
    required this.end,
    required this.target,
    required this.args,
    required this.labelStart,
    required this.labelEnd,
  });
  final int start; // `#` of the call
  final int end; // after the closing `]` (or `)` when there is no label)
  final String
  target; // first argument, `\\` and `\"` decoded; other escapes kept as written
  final String
  args; // source between that string and the call's closing `)`: '' or e.g. `, heading: "H"`
  final int? labelStart,
      labelEnd; // inside the brackets; null when the call has no `[..]`
}

/// [source] with raw spans, comments and header bookkeeping strings blanked
/// to spaces (same length), so offsets of `[[..]]` found in it are offsets in
/// [source] and code samples are not links.
String linkMarkupText(String source) => _markupText(source);

/// End of the raw text whose first backtick is at [start].
int typstRawEnd(String source, int start) => _skipRaw(source, start);

/// End of the comment that starts at [start], or null when none does.
int? typstCommentEnd(String source, int start) {
  if (source.startsWith('/*', start)) return _skipBlockComment(source, start);
  if (!source.startsWith('//', start) || _isUrlSlash(source, start)) {
    return null;
  }
  final end = source.indexOf('\n', start);
  return end < 0 ? source.length : end;
}

/// `#tylog.ref-note("...")` calls in markup (not in raw spans or comments), in source order.
List<RefNoteCall> refNoteCalls(String source) {
  final calls = <RefNoteCall>[];
  for (final call in locateTypstCalls(
    source,
    names: const {'tylog.ref-note'},
  )) {
    final parsed = _refNoteCall(source, call.start, source.length);
    if (parsed != null) calls.add(parsed);
  }
  return calls;
}

/// The same shape of call found INSIDE raw spans (`` `..` ``, fenced blocks) and comments (`//`, `/* */`).
/// Offsets are into [source]. A raw span is not nested: the call must be written out in it.
List<RefNoteCall> rawRefNoteCalls(String source) {
  final calls = <RefNoteCall>[];
  var i = 0;
  while (i < source.length) {
    if (source.codeUnitAt(i) == 92) {
      i += 2;
      continue;
    }
    final start = i;
    if (source.startsWith('//', i) && !_isUrlSlash(source, i)) {
      i = source.indexOf('\n', i);
      if (i < 0) i = source.length;
    } else if (source.startsWith('/*', i)) {
      i = _skipBlockComment(source, i);
    } else if (source.codeUnitAt(i) == 96) {
      i = _skipRaw(source, i);
    } else {
      i++;
      continue;
    }
    for (final match in _refNotePattern.allMatches(
      source.substring(start, i),
    )) {
      final call = _refNoteCall(source, start + match.start, i);
      if (call != null) calls.add(call);
    }
  }
  return calls;
}

final _refNotePattern = RegExp(
  r'#(?:tylog|anthorum)\.ref-note\(\s*"((?:\\.|[^"\\])*)"',
);

RefNoteCall? _refNoteCall(String source, int start, int limit) {
  final text = source.substring(start, limit);
  final match = _refNotePattern.matchAsPrefix(text);
  if (match == null) return null;
  final open = source.indexOf('(', start);
  final parenEnd = _balancedEnd(text, open - start);
  if (parenEnd == null) return null;
  final argsEnd = start + parenEnd;
  var label = argsEnd;
  while (label < limit && _space(source.codeUnitAt(label))) {
    label++;
  }
  int? labelStart;
  int? labelEnd;
  var end = argsEnd;
  if (label < limit && source.codeUnitAt(label) == 91) {
    var depth = 1;
    var i = label + 1;
    while (i < limit && depth > 0) {
      final code = source.codeUnitAt(i++);
      if (code == 92) {
        i++;
      } else if (code == 91) {
        depth++;
      } else if (code == 93) {
        depth--;
      }
    }
    if (depth == 0) {
      labelStart = label + 1;
      labelEnd = i - 1;
      end = i;
    }
  }
  return RefNoteCall(
    start: start,
    end: end,
    target: match[1]!.replaceAllMapped(RegExp(r'\\([\\"])'), (m) => m[1]!),
    args: source.substring(start + match.end, argsEnd - 1),
    labelStart: labelStart,
    labelEnd: labelEnd,
  );
}
