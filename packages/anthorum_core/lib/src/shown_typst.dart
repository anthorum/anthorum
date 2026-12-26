/// Reads a Typst source for what it really uses: comments, raw text and unused
/// strings only name things. Strings exist in code alone, so `//` inside one or
/// inside a web address starts no comment.
library;

import 'storage.dart' show isSafeVaultPath;

/// A level of nesting: markup (`[`), code in parentheses (`(`) or in braces
/// (`{`), the rest of a `#let` line (`line`) or maths (`$`).
class _Frame {
  _Frame(this.kind, {this.call, this.bound, this.chains = false});
  final String kind;

  /// The function whose arguments these are.
  final String? call;

  /// The name a `#let` gives to what stands here.
  final String? bound;

  /// Opened by a `#` expression in markup, so `.x(…)` or `[…]` may follow.
  final bool chains;
  bool pathSeen = false;
}

const _lineKeywords = {
  'let',
  'set',
  'show',
  'import',
  'include',
  'if',
  'for',
  'while',
  'return',
  'context',
};

/// Calls that print their string instead of opening it.
const _textCalls = {'raw', 'text'};

final _word = RegExp(r'[\p{L}_][\p{L}\p{N}_-]*', unicode: true);

/// [source] with comments, raw text and unused strings blanked, and the paths
/// written in `image("…")` calls, as written.
({String text, List<String> images}) shownTypst(String source) {
  final out = source.codeUnits.toList();
  final images = <String>[];
  final stack = <_Frame>[_Frame('[')];
  var i = 0;

  void blank(int to) {
    for (var j = i; j < to; j++) {
      if (out[j] != 10) out[j] = 32;
    }
    i = to;
  }

  int skipSpace(int at) {
    while (at < source.length && ' \t\r\n'.contains(source[at])) {
      at++;
    }
    return at;
  }

  /// The end of the string that opens at [start].
  int stringEnd(int start) {
    var j = start + 1;
    while (j < source.length && source[j] != '"') {
      j += source[j] == r'\' ? 2 : 1;
    }
    return j < source.length ? j + 1 : source.length;
  }

  bool usedAgain(String name) =>
      RegExp(
        '(?<![\\w-])${RegExp.escape(name)}(?![\\w-])',
      ).allMatches(source).length >
      1;

  void string() {
    final top = stack.last;
    final end = stringEnd(i);
    if (top.call == 'image' && !top.pathSeen) {
      // The path is the first argument without a name.
      var j = i - 1;
      while (j >= 0 && (out[j] == 32 || out[j] == 10)) {
        j--;
      }
      if (j >= 0 && (out[j] == 40 || out[j] == 44) && end - i >= 2) {
        top.pathSeen = true;
        images.add(
          source
              .substring(i + 1, end - 1)
              .replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!),
        );
      }
    }
    final used = top.bound != null
        ? usedAgain(top.bound!)
        : top.kind != '[' && !_textCalls.contains(top.call);
    if (used) {
      i = end;
    } else {
      blank(end);
    }
  }

  /// A name at [i] and what it opens; [fromHash] when `#` started it in markup.
  void name(bool fromHash) {
    final match = _word.matchAsPrefix(source, i)!;
    var last = match[0]!;
    var full = last;
    i = match.end;
    while (i < source.length && source[i] == '.') {
      final member = _word.matchAsPrefix(source, i + 1);
      if (member == null) break;
      last = member[0]!;
      full = '$full.$last';
      i = member.end;
    }
    final top = stack.last;
    if (_lineKeywords.contains(full) && (fromHash || top.kind == 'line')) {
      String? bound;
      if (full == 'let') bound = _word.matchAsPrefix(source, skipSpace(i))?[0];
      if (fromHash) stack.add(_Frame('line', bound: bound));
      return;
    }
    if (i < source.length && (source[i] == '(' || source[i] == '[')) {
      final kind = source[i++];
      stack.add(
        _Frame(
          kind,
          call: kind == '(' ? last : null,
          bound: top.bound,
          chains: fromHash,
        ),
      );
    }
  }

  void close() {
    final frame = stack.removeLast();
    i++;
    if (!frame.chains || i >= source.length) return;
    if (source[i] == '[') {
      i++;
      stack.add(_Frame('[', chains: true));
    } else if (source[i] == '.' && _word.matchAsPrefix(source, i + 1) != null) {
      i++;
      name(true);
    }
  }

  while (i < source.length) {
    final top = stack.last;
    final c = source[i];
    final code = top.kind == '(' || top.kind == '{' || top.kind == 'line';
    final address =
        !code &&
        i > 0 &&
        source.substring(i < 6 ? 0 : i - 6, i).contains(RegExp(r'https?:$'));
    if (source.startsWith('//', i) && !address) {
      final end = source.indexOf('\n', i);
      blank(end < 0 ? source.length : end);
    } else if (source.startsWith('/*', i)) {
      var depth = 1;
      var j = i + 2;
      while (j < source.length && depth > 0) {
        if (source.startsWith('/*', j)) {
          depth++;
          j += 2;
        } else if (source.startsWith('*/', j)) {
          depth--;
          j += 2;
        } else {
          j++;
        }
      }
      blank(j);
    } else if (c == '`') {
      var ticks = 1;
      while (i + ticks < source.length && source[i + ticks] == '`') {
        ticks++;
      }
      final end = ticks == 2 ? -1 : source.indexOf('`' * ticks, i + ticks);
      // Without its end it is left as it stands.
      if (end < 0) {
        i += ticks;
      } else {
        blank(end + ticks);
      }
    } else if (c == r'\') {
      i += 2;
    } else if (top.kind == r'$') {
      if (c == r'$') {
        stack.removeLast();
        i++;
      } else if (c == '"') {
        i = stringEnd(i);
      } else if (c == '#') {
        i++;
        if (_word.matchAsPrefix(source, i) != null) name(true);
      } else {
        i++;
      }
    } else if (c == r'$') {
      stack.add(_Frame(r'$'));
      i++;
    } else if (!code) {
      if (c == '#') {
        i++;
        if (i >= source.length) break;
        if (source[i] == '"') {
          final end = stringEnd(i);
          blank(end);
        } else if (source[i] == '(' || source[i] == '{') {
          stack.add(_Frame(source[i], chains: true));
          i++;
        } else if (_word.matchAsPrefix(source, i) != null) {
          name(true);
        }
      } else if (c == '[') {
        stack.add(_Frame('[', bound: top.bound));
        i++;
      } else if (c == ']' && stack.length > 1) {
        close();
      } else {
        i++;
      }
    } else if (c == '"') {
      string();
    } else if (c == '(' || c == '{' || c == '[') {
      stack.add(_Frame(c, bound: top.bound));
      i++;
    } else if (top.kind == 'line' && (c == '\n' || c == ';' || c == ']')) {
      stack.removeLast();
      // A `]` closes the content the line stands in.
      if (c != ']') i++;
    } else if ((c == ')' && top.kind == '(') || (c == '}' && top.kind == '{')) {
      close();
    } else if (_word.matchAsPrefix(source, i) != null) {
      name(false);
    } else {
      i++;
    }
  }
  return (text: String.fromCharCodes(out), images: images);
}

/// The vault file an `image` call in the note at [notePath] opens: a leading
/// `/` is the vault root, anything else starts at the note's folder. Null when
/// it is not under `assets/`.
String? imageAssetPath(String written, String notePath) {
  final parts = written.startsWith('/')
      ? <String>[]
      : (notePath.split('/')..removeLast());
  for (final part in written.split('/')) {
    if (part == '..') {
      if (parts.isEmpty) return null;
      parts.removeLast();
    } else if (part.isNotEmpty && part != '.') {
      parts.add(part);
    }
  }
  final path = parts.join('/');
  return path.startsWith('assets/') && isSafeVaultPath(path) ? path : null;
}
