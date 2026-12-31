// Feature: editor
/// The lines of a page's outline, and what folding needs of them.
library;

import 'package:flutter/services.dart' show TextRange;

/// One logical line in the document's visible text.
class OutlineLine {
  const OutlineLine({
    required this.start,
    required this.end,
    required this.depth,
    required this.text,
    required this.isFoldable,
    required this.blockIndex,
  });

  /// Offset of the line start in [AnthorumDocument.visibleText].
  final int start;

  /// Offset just after the line text, excluding its newline.
  final int end;
  final int depth;
  final String text;
  final bool isFoldable;
  final int? blockIndex;
}

/// Fold keys of every foldable line, in one pass (start offset -> key).
Map<int, String> foldKeysOf(String scope, List<OutlineLine> lines) {
  final seen = <String, int>{};
  return {
    for (final line in lines)
      if (line.isFoldable)
        line.start:
            'outline:$scope|${line.text}|${seen[line.text] = (seen[line.text] ?? -1) + 1}',
  };
}

/// Each foldable line's subtree as a range: from the end of the parent line
/// (its newline hidden too) to the end of its last descendant. One pass.
Map<int, TextRange> subtreeRanges(List<OutlineLine> lines) {
  final ranges = <int, TextRange>{};
  final open = <OutlineLine>[];
  void close(OutlineLine parent, OutlineLine last) {
    if (parent.end < last.end) {
      ranges[parent.start] = TextRange(start: parent.end, end: last.end);
    }
  }

  OutlineLine? previous;
  for (final line in lines) {
    while (open.isNotEmpty && line.depth <= open.last.depth) {
      close(open.removeLast(), previous!);
    }
    if (line.isFoldable) open.add(line);
    previous = line;
  }
  while (open.isNotEmpty) {
    close(open.removeLast(), previous!);
  }
  return ranges;
}

String foldKeyFor(String scope, OutlineLine line, List<OutlineLine> lines) =>
    foldKeysOf(scope, lines)[line.start]!;
