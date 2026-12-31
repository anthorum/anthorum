part of '../rich_editor.dart';

// The editor rebuilds its span per keystroke and asks several times per build,
// so each document keeps its last outline. The key carries all that the lines
// are made of: the text, and the place, style and task indent of every block.
final _outlines = Expando<({String key, List<OutlineLine> lines})>();

List<OutlineLine> outlineOf(AnthorumDocument document) {
  final visible = document.visibleText;
  final ranges = document.blockRanges;
  final keyText = StringBuffer(visible);
  for (var i = 0; i < ranges.length; i++) {
    final block = document.blocks[i];
    final indent = block.style == AnthorumBlockStyle.taskLine
        ? _leadingWhitespace(block.originalSource)
        : 0;
    keyText.write(
      '\u0000${ranges[i].start},${ranges[i].end},${block.style.index},$indent',
    );
  }
  final key = keyText.toString();
  if (_outlines[document] case final kept? when kept.key == key) {
    return kept.lines;
  }
  final lines = <OutlineLine>[];
  var start = 0;
  var block = 0; // lines and blocks are both in text order: one linear pass
  while (true) {
    final newline = visible.indexOf('\n', start);
    final end = newline < 0 ? visible.length : newline;
    while (block < ranges.length &&
        !(start < ranges[block].end && end > ranges[block].start) &&
        ranges[block].end <= start) {
      block++;
    }
    final blockIndex =
        block < ranges.length &&
            start < ranges[block].end &&
            end > ranges[block].start
        ? block
        : null;
    final style = blockIndex == null ? null : document.blocks[blockIndex].style;
    final text = visible.substring(start, end);
    final depth = style == AnthorumBlockStyle.bulletList
        ? _leadingWhitespace(text) ~/ 2
        : style == AnthorumBlockStyle.taskLine
        ? _leadingWhitespace(document.blocks[blockIndex!].originalSource) ~/ 2
        : 0;
    lines.add(
      OutlineLine(
        start: start,
        end: end,
        depth: depth,
        text: text,
        isFoldable: false,
        blockIndex: blockIndex,
      ),
    );
    if (newline < 0) break;
    start = newline + 1;
  }
  for (var i = 0; i + 1 < lines.length; i++) {
    if (lines[i + 1].depth > lines[i].depth) {
      final line = lines[i];
      lines[i] = OutlineLine(
        start: line.start,
        end: line.end,
        depth: line.depth,
        text: line.text,
        isFoldable: true,
        blockIndex: line.blockIndex,
      );
    }
  }
  _outlines[document] = (key: key, lines: lines);
  return lines;
}

List<TextRange> hiddenRanges(
  AnthorumDocument document,
  Set<int> foldedParentLineStarts, {
  List<OutlineLine>? lines,
}) {
  final subtrees = subtreeRanges(lines ?? outlineOf(document));
  final ranges = [for (final start in foldedParentLineStarts) ?subtrees[start]];
  ranges.sort((a, b) => a.start.compareTo(b.start));
  final merged = <TextRange>[];
  for (final range in ranges) {
    if (merged.isEmpty || range.start > merged.last.end) {
      merged.add(range);
    } else if (range.end > merged.last.end) {
      final previous = merged.removeLast();
      merged.add(TextRange(start: previous.start, end: range.end));
    }
  }
  return merged;
}

int _leadingWhitespace(String text) {
  var count = 0;
  while (count < text.length && (text[count] == ' ' || text[count] == '\t')) {
    count++;
  }
  return count;
}
