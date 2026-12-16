import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';

import 'report.dart';

Future<Uint8List> boardPdfBytes(
  Board board, {
  required Map<String, Uint8List> files,
  required String Function(String ref) titleOf,
  String Function(String ref)? bodyOf,
  Future<Uint8List> Function({
    required String source,
    required Map<String, Uint8List> files,
    String paper,
  })?
  compile,
  String? fit,
}) => (compile ?? compileSourcePdf)(
  source: boardTypstSource(
    boardDiagramData(board, titleOf: titleOf, bodyOf: bodyOf),
    fit: fit,
  ),
  files: files,
);
