/// Small value helpers shared by several `lib/src` files.
///
/// Each of these used to exist as a byte-identical private copy in every file
/// that needed it. `typstString` is now re-exported from `values.dart` for the
/// app too, because copies kept reappearing there — one of them subtly wrong.
/// `stringList` stays internal.
library;

/// Coerces a decoded-JSON value into a list of strings, treating a missing or
/// non-list value as empty.
List<String> stringList(Object? value) =>
    (value as List? ?? const []).map((item) => item.toString()).toList();

/// Renders [value] as a Typst string literal.
String typstString(String value) =>
    '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

/// Escapes Typst's markup-mode special characters so [value] renders as literal
/// text.
///
/// The inverse of `unescapeMarkup`, which lives beside the importer that needs
/// it. Anything interpolating user text into markup — a heading, a chip label,
/// a list item — has to go through this, or a title containing `#` or `[`
/// silently produces a note that will not compile.
String escapeMarkup(String value) => value.replaceAllMapped(
  RegExp(r'[\\#\[\]\$*_@`<]'),
  (match) => '\\${match.group(0)}',
);

/// [value] as Typst text that a line may start with: nothing in it turns into
/// markup, also not a comment, a list or a heading. For text from outside.
String escapeProse(String value, {bool lineStarts = true}) {
  final text = escapeMarkup(
    value,
  ).replaceAll('~', r'\~').replaceAllMapped(RegExp('/(?=/)'), (_) => r'\/');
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
