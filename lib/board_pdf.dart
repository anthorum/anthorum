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
  void Function(int cards)? onUnread,
}) async {
  final drawn = <String, Uint8List>{};
  final pictures = <String, String>{};
  var unread = 0;
  for (final card in board.cards) {
    if (readPicture == null || !isPicture(card)) continue;
    try {
      final bytes = await readPicture(card.ref!);
      final png = bytes == null ? null : await boardPrintPicture(card, bytes);
      if (png == null) {
        unread++;
        continue;
      }
      final path = 'print/picture-${drawn.length}.png';
      drawn[path] = png;
      pictures[card.id] = path;
    } catch (_) {
      // A missing or unreadable picture prints its name.
      unread++;
    }
  }
  if (unread > 0) onUnread?.call(unread);
  return (compile ?? compileSourcePdf)(
    source: boardTypstSource(
      boardDiagramData(board, titleOf: titleOf, bodyOf: bodyOf),
      fit: fit,
      pictures: pictures,
    ),
    files: drawn.isEmpty ? files : {...files, ...drawn},
  );
}
