import 'dart:convert';

String typstStringLiteral(String text) =>
    '"${text.replaceAll('\\', '\\\\').replaceAll('"', '\\"').replaceAll('\n', '\\n').replaceAll('\r', '\\r').replaceAll('\t', '\\t')}"';

/// Typst source that draws [data] with the bundled anthorum-diagram package.
///
/// [fit] is the package's `fit` option: `a4` or `a3` puts the whole board on
/// one sheet of that paper, `poster` makes one page the board's own size.
/// null keeps the readable multi-page print. [pictures] is the file of each
/// picture card by the card's id, drawn over it at the card's size.
String boardTypstSource(
  Map<String, Object?> data, {
  String? fit,
  Map<String, String> pictures = const {},
}) {
  // Read here: the package cannot read the files of the document.
  final read = [
    for (final MapEntry(:key, :value) in pictures.entries)
      '${typstStringLiteral(key)}: '
          'read(${typstStringLiteral('/$value')}, encoding: none)',
  ].join(', ');
  return '#import "@preview/anthorum-diagram:0.1.0": board\n'
      '#board(json(bytes(${typstStringLiteral(jsonEncode(data))}))'
      '${fit == null ? '' : ', fit: ${typstStringLiteral(fit)}'}'
      '${read.isEmpty ? '' : ', pictures: ($read)'})\n';
}
