import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';

import 'report.dart';
import 'widgets/whiteboard_export.dart' show boardPrintPicture;
import 'widgets/whiteboard_pictures.dart' show isPicture;

/// [readPicture] gives the file of a picture card; a card whose picture cannot
/// be read prints its name.
Future<Uint8List> boardPdfBytes(
  Board board, {
  required Map<String, Uint8List> files,
  required String Function(String ref) titleOf,
  String Function(String ref)? bodyOf,
  Future<Uint8List?> Function(String path)? readPicture,
  Future<Uint8List> Function({
    required String source,
    required Map<String, Uint8List> files,
    String paper,
  })?
  compile,
  String? fit,
}) async {
  final drawn = <String, Uint8List>{};
  final pictures = <String, String>{};
  for (final card in board.cards) {
    if (readPicture == null || !isPicture(card)) continue;
    try {
      final bytes = await readPicture(card.ref!);
      if (bytes == null) continue;
      final png = await boardPrintPicture(card, bytes);
      if (png == null) continue;
      final path = 'print/picture-${drawn.length}.png';
      drawn[path] = png;
      pictures[card.id] = path;
    } catch (_) {
      // A missing or unreadable picture prints its name.
    }
  }
  return (compile ?? compileSourcePdf)(
    source: boardTypstSource(
      boardDiagramData(board, titleOf: titleOf, bodyOf: bodyOf),
      fit: fit,
      pictures: pictures,
    ),
    files: drawn.isEmpty ? files : {...files, ...drawn},
  );
}
