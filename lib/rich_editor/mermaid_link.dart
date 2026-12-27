/// A Mermaid diagram of a page as a whiteboard: its name, and the link to it.
library;

import 'package:anthorum_core/anthorum_core.dart';
import '../write_turns.dart';

/// The title of the whiteboard made of diagram [number] of the page at
/// [notePath].
String mermaidBoardTitle(String? notePath, int number) {
  final stem = (notePath ?? '')
      .split('/')
      .last
      .replaceAll(RegExp(r'\.typ$'), '')
      .replaceAll(RegExp(r'[^A-Za-z0-9 -]'), ' ')
      .trim();
  return [
    stem.isEmpty ? 'Mermaid diagram' : 'Diagram from $stem',
    if (number > 0) '${number + 1}',
  ].join(' ');
}

/// An id no whiteboard in [storage] has.
Future<String> freeMermaidId(VaultStorage storage) async {
  var id = 'mermaid-1';
  for (var n = 2; await storage.exists(boardPath(id)); n++) {
    id = 'mermaid-$n';
  }
  return id;
}

/// Writes the board [make] gives for a free id, and returns that id. Two
/// diagrams converted at once each get their own.
Future<String> writeMermaidBoard(
  VaultStorage storage,
  Board Function(String id) make,
) async {
  while (true) {
    final id = await freeMermaidId(storage);
    final board = make(id);
    if (await createInTurn(
      storage,
      boardPath(id),
      () => writeBoard(storage, board),
    )) {
      return id;
    }
  }
}

/// [now] with [link] under the diagram [body], or null when that is gone.
/// Typing goes on while the whiteboard is written, so [now] is the page as it
/// is after that, and [number], the diagram's place before, may be another's.
String? linkUnderDiagram(String now, int number, String body, String link) {
  final bodies = [for (final fence in mermaidFences(now)) fence.body];
  final at = number < bodies.length && bodies[number] == body
      ? number
      : bodies.indexOf(body);
  return at < 0 ? null : linkBoardUnderFence(now, at, link);
}
