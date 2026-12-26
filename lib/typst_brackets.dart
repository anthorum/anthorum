/// Where a `(...)`, a `[...]`, a `$...$` and a call end in the text of a page.
/// The one scanner of the editor for them: quotes, backslashes, formulas and
/// calls inside count the same everywhere.
library;

const _dollar = 36;
const _backslash = 92;
const _newline = 10;

/// Exclusive end of an inline `#name.sub(...)[...]…` call starting at
/// [start], or null when it is not cleanly delimited. At least one `(...)`
/// or `[...]` group is required, so statements like `#show: …` or
/// `#import "…"` stay unsupported.
int? inlineCallEnd(String source, int start) {
  final name = RegExp(
    r'#[A-Za-z][A-Za-z0-9_-]*(?:\.[A-Za-z][A-Za-z0-9_-]*)*',
  ).matchAsPrefix(source, start);
  if (name == null) return null;
  var i = name.end;
  var groups = 0;
  if (i < source.length && source.codeUnitAt(i) == 40) {
    final close = parenEnd(source, i);
    if (close == null) return null;
    i = close;
    groups++;
  }
  while (i < source.length && source.codeUnitAt(i) == 91) {
    final close = squareEnd(source, i);
    if (close == null) return null;
    i = close;
    groups++;
  }
  return groups == 0 ? null : i;
}

/// Where the bracket groups of the call [source] begin: after its name and
/// its `(...)`, so an argument such as `attribution: [Source]` is not one.
/// Null when nothing but arguments follow the name.
int? callBodyStart(String source) {
  final name = RegExp(r'#[A-Za-z][A-Za-z0-9_.-]*').matchAsPrefix(source);
  if (name == null) return null;
  final start = source.startsWith('(', name.end)
      ? parenEnd(source, name.end)
      : name.end;
  return start != null && source.startsWith('[', start) ? start : null;
}

/// Where the `[...]` at [open] ends, or null.
int? squareEnd(String source, int open) {
  var depth = 0;
  for (var i = open; i < source.length; i++) {
    final code = source.codeUnitAt(i);
    if (code == 92) {
      i++;
      continue;
    }
    if (code == 36) {
      final end = mathEnd(source, i);
      if (end != null) i = end - 1;
      continue;
    }
    if (code == 91) depth++;
    if (code == 93 && --depth == 0) return i + 1;
  }
  return null;
}

/// Where the `(...)` at [open] ends, or null. Inside `[...]` a quote or a
/// round bracket is a character of the text, unless it belongs to a call.
int? parenEnd(String source, int open) {
  // The closing brackets waited for, innermost last.
  final waiting = <int>[];
  for (var i = open; i < source.length; i++) {
    final code = source.codeUnitAt(i);
    if (code == 92) {
      i++;
      continue;
    }
    if (code == 36) {
      final end = mathEnd(source, i);
      if (end != null) i = end - 1;
      continue;
    }
    final inText = waiting.isNotEmpty && waiting.last == 93;
    if (code == 34 && !inText) {
      i++;
      while (i < source.length && source.codeUnitAt(i) != 34) {
        i += source.codeUnitAt(i) == 92 ? 2 : 1;
      }
    } else if (code == 91) {
      waiting.add(93);
    } else if (code == 40 && (!inText || _isCallAt(source, i))) {
      waiting.add(41);
    } else if (waiting.isNotEmpty && code == waiting.last) {
      waiting.removeLast();
      if (waiting.isEmpty) return i + 1;
    }
  }
  return null;
}

/// Whether the `(` at [open] in text belongs to a call such as `#link(`.
bool _isCallAt(String source, int open) {
  var start = open;
  while (start > 0 && _callName.hasMatch(source[start - 1])) {
    start--;
  }
  return start > 0 && source.codeUnitAt(start - 1) == 35;
}

final _callName = RegExp(r'[A-Za-z0-9_.-]');

/// The exclusive end of the formula that opens at [open] (a `$`), or null when
/// it never closes before [limit]. A `$` in a "quoted text" or after a
/// backslash does not close it. A blank line ends the search, unless
/// [blankLines]: prose with one stray `$` must not swallow the next paragraph.
int? mathEnd(String source, int open, {int? limit, bool blankLines = false}) {
  final end = limit ?? source.length;
  // `$$` is Markdown's habit, no formula in Typst.
  if (open + 1 < end && source.codeUnitAt(open + 1) == _dollar) return null;
  var quoted = false;
  for (var i = open + 1; i < end; i++) {
    switch (source.codeUnitAt(i)) {
      case _backslash:
        i++;
      case 34: // "
        quoted = !quoted;
      case _dollar when !quoted:
        return i + 1;
      case _newline when !blankLines:
        var next = i + 1;
        while (next < end &&
            const {32, 9, 13}.contains(source.codeUnitAt(next))) {
          next++;
        }
        if (next < end && source.codeUnitAt(next) == _newline) return null;
    }
  }
  return null;
}
