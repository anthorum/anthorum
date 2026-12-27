/// Small text and value helpers with one home: Typst escaping both ways, ids
/// made from names, English month and weekday names.
///
/// Each of these used to exist as a private copy in every file that needed it,
/// some of them subtly wrong. The app gets them through
/// `package:anthorum_core/values.dart`; `stringList` stays internal.
library;

import 'package:unorm_dart/unorm_dart.dart' as unorm;

const monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', //
  'August', 'September', 'October', 'November', 'December',
];

/// Monday first, as [DateTime.weekday] counts.
const weekdayNames = [
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', //
  'Sunday',
];

/// Lowercase without accents, so "eti" finds "Ética".
String foldAccents(String s) =>
    unorm.nfd(s).replaceAll(_marks, '').toLowerCase();

/// [foldAccents] for the words of a search: "acao" finds "Ação", also when the
/// accent is a mark of its own behind the letter, "еще" finds "ещё" and "иога"
/// finds "Йога". The same letters as [foldAccents], quicker for plain words.
String foldSearch(String s) {
  final lower = s.toLowerCase();
  if (_isPlain(lower)) return lower;
  return unorm.nfd(lower).replaceAll(_marks, '');
}

/// Basic Latin and а-я but й are their own folded form; most words stop here.
bool _isPlain(String s) {
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c > 0x7f && (c < 0x430 || c > 0x44f || c == 0x439)) return false;
  }
  return true;
}

final _marks = RegExp(r'[\u0300-\u036f]');
final _notAscii = RegExp(r'[^a-z0-9]+');
final _notLetters = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);
final _outerDashes = RegExp(r'^-+|-+$');

/// [text] as an id or a folder name: small letters and digits, everything else
/// one `-`, none at the ends. At most [max] characters; [fallback] when
/// nothing is left.
///
/// Ids made with it are in people's vaults, so a caller keeps its options:
/// [fold] writes `João` as `joao` (else `jo-o`), [anyScript] keeps the letters
/// of every script (else only a to z).
String slugify(
  String text, {
  String fallback = '',
  int? max,
  bool fold = false,
  bool anyScript = false,
}) {
  // `ø` is a letter of its own, not an `o` with a mark.
  final lower = fold
      ? foldAccents(text).replaceAll('ø', 'o')
      : text.toLowerCase();
  var slug = lower
      .replaceAll(anyScript ? _notLetters : _notAscii, '-')
      .replaceAll(_outerDashes, '');
  if (max != null && slug.length > max) {
    slug = slug.substring(0, max).replaceAll(_outerDashes, '');
  }
  return slug.isEmpty ? fallback : slug;
}

/// Coerces a decoded-JSON value into a list of strings, treating a missing or
/// non-list value as empty.
List<String> stringList(Object? value) =>
    value is List ? [for (final item in value) '$item'] : [];

/// Renders [value] as a Typst string literal.
String typstString(String value) =>
    '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

/// [typstString] on one line: line breaks and tabs are written as `\n`, `\r`
/// and `\t`.
String typstLineString(String value) => typstString(
  value,
).replaceAll('\n', r'\n').replaceAll('\r', r'\r').replaceAll('\t', r'\t');

/// What the inside of a Typst string literal says, the inverse of
/// [typstString] and [typstLineString]. The backslash before a character that
/// needs none is dropped: the index reads ids that way.
String unescapeTypstString(String value) => !value.contains(r'\')
    ? value
    : value.replaceAllMapped(
        _stringEscape,
        (m) => switch (m[2]) {
          'n' => '\n',
          't' => '\t',
          'r' => '\r',
          null => switch (int.parse(m[1]!, radix: 16)) {
            final code when code <= 0x10FFFF => String.fromCharCode(code),
            _ => m[0]!,
          },
          final character => character,
        },
      );

final _stringEscape = RegExp(r'\\(?:u\{([0-9a-fA-F]{1,6})\}|(.))');

/// Escapes Typst's markup-mode special characters so [value] renders as literal
/// text.
///
/// The inverse of [unescapeMarkup]. Anything interpolating user text into
/// markup — a heading, a chip label, a list item — has to go through this, or a
/// title containing `#` or `[` silently produces a note that will not compile.
/// Two slashes would start a comment. A web address stays as it is: a
/// backslash in it would end the link. [tilde] also escapes `~`, a space that
/// does not break.
///
/// With [links] false an address becomes plain text: for a caller that escapes
/// more signs in the result, which would open the address again. [marked] when
/// the text stands between two marks such as `*`: Typst takes the last one into
/// an address before it, so that one becomes plain text, and with a slash the
/// marks would make a comment.
String escapeMarkup(
  String value, {
  bool tilde = false,
  bool links = true,
  bool marked = false,
}) {
  final out = StringBuffer();
  for (var i = 0; i < value.length;) {
    // Typst refuses an address with an open bracket.
    if (links ? urlEnd(value, i, closed: true) : null case final end?
        when !marked || end < value.length) {
      out.write(value.substring(i, end));
      i = end;
      continue;
    }
    final character = value[i];
    if (_markupSpecial.contains(character) ||
        (tilde && character == '~') ||
        value.startsWith('//', i) ||
        (marked && character == '/' && (i == 0 || i == value.length - 1))) {
      out.write(r'\');
    }
    out.write(character);
    i++;
  }
  return out.toString();
}

const _markupSpecial = r'\#[]$*_@`<';

/// The characters Typst takes into a bare address. A `#` that starts a call
/// is a mark right after the address.
final _urlPattern = RegExp(
  r"https?://(?:[0-9A-Za-z!%&*+,\-./:;=?@_~'()]|#(?![A-Za-z][\w.-]*[\[(]))+",
);

/// Where the bare web address that starts at [i] ends, or null; with [closed]
/// also null when a `(` in it stays open.
int? urlEnd(String source, int i, {bool closed = false}) {
  if (source.codeUnitAt(i) != 104) return null;
  final match = _urlPattern.matchAsPrefix(source, i);
  if (match == null) return null;
  var open = 0;
  for (var at = i; at < match.end; at++) {
    final code = source.codeUnitAt(at);
    if (code == 40) open++;
    // The bracket around the address is not part of it.
    if (code == 41 && --open < 0) return at;
  }
  if (closed && open > 0) return null;
  return match.end;
}

/// Undoes `anthorum_import_core`'s markup escaping.
///
/// The importer escapes Typst's special characters when it writes body text, so
/// a recovered `tags::` line arrives as `\#Python \#разработка`. Left in place
/// the backslashes become part of the tag and it matches nothing.
String unescapeMarkup(String value) => value.replaceAllMapped(
  RegExp(r'\\([\\#$*_`<>@\[\]~=\-+/.])'),
  (m) => m[1]!,
);

/// [value] as Typst text that a line may start with: nothing in it turns into
/// markup, also not a comment, a list or a heading. For text from outside.
String escapeProse(String value, {bool lineStarts = true}) {
  // No link out of text from outside.
  final text = escapeMarkup(value, tilde: true, links: false);
  return lineStarts ? escapeProseLines(text) : text;
}

/// Escaped [text] with the characters that would start a list or a heading
/// escaped too.
String escapeProseLines(String text) => text
    .replaceAllMapped(
      RegExp(r'^(=+|[-+/])(?=\s|$)', multiLine: true),
      (m) => '\\${m[1]}',
    )
    .replaceAllMapped(
      RegExp(r'^(\d+)\.(?=\s|$)', multiLine: true),
      (m) => '${m[1]}\\.',
    );

/// The number of backticks that close the raw block open after [line], or 0
/// when none is open; [open] is the same number before the line. A block of
/// four backticks can show a line of three, and "```x```" opens nothing.
int rawFenceAfter(String line, int open) {
  if (open == 0 && line.trimLeft().startsWith('//')) return 0;
  var i = 0;
  while (true) {
    if (open > 0) {
      final close = line.indexOf('`' * open, i);
      if (close < 0) return open;
      i = close + open;
      open = 0;
    }
    final start = line.indexOf('`', i);
    if (start < 0) return 0;
    if (start > 0 && line[start - 1] == r'\') {
      i = start + 1;
      continue;
    }
    var end = start + 1;
    while (end < line.length && line[end] == '`') {
      end++;
    }
    i = end;
    if (end - start == 1) {
      final close = line.indexOf('`', end);
      if (close < 0) return 0;
      i = close + 1;
    } else if (end - start > 2) {
      open = end - start;
    }
  }
}
