import 'dart:convert';

String typstStringLiteral(String text) =>
    '"${text.replaceAll('\\', '\\\\').replaceAll('"', '\\"').replaceAll('\n', '\\n').replaceAll('\r', '\\r').replaceAll('\t', '\\t')}"';

/// Typst source that draws [data] with the bundled anthorum-diagram package.
///
/// [fit] is the package's `fit` option: `a4` or `a3` puts the whole board on
/// one sheet of that paper, `poster` makes one page the board's own size.
/// null keeps the readable multi-page print.
String boardTypstSource(Map<String, Object?> data, {String? fit}) =>
    '#import "@preview/anthorum-diagram:0.1.0": board\n'
    '#board(json(bytes(${typstStringLiteral(jsonEncode(data))}))'
    '${fit == null ? '' : ', fit: ${typstStringLiteral(fit)}'})\n';
