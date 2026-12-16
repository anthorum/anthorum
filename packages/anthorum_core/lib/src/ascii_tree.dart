/// One line of an ASCII folder tree.
class AsciiTreeRow {
  const AsciiTreeRow({
    required this.depth,
    required this.name,
    required this.isDir,
    this.comment,
  });
  final int depth;
  final String name;
  final bool isDir;
  final String? comment;
}

/// Rows of an ASCII folder tree; null unless at least two lines use tree glyphs.
List<AsciiTreeRow>? parseAsciiTree(String text) {
  final lines = text.split('\n');
  if (lines.any((line) => line.length > 300)) return null;

  final rows = <AsciiTreeRow>[];
  var glyphLines = 0;
  for (var lineIndex = 0; lineIndex < lines.length; lineIndex++) {
    final line = lines[lineIndex].endsWith('\r')
        ? lines[lineIndex].substring(0, lines[lineIndex].length - 1)
        : lines[lineIndex];
    var cursor = 0;
    var cells = 0;
    while (cursor + 4 <= line.length) {
      final cell = line.substring(cursor, cursor + 4);
      if (cell == '│   ' || cell == '|   ' || cell == '    ') {
        cells++;
        cursor += 4;
      } else {
        break;
      }
    }

    String? connector;
    for (final candidate in const ['├── ', '└── ', '|-- ', '+-- ', '`-- ']) {
      if (line.startsWith(candidate, cursor)) {
        connector = candidate;
        break;
      }
    }

    if (connector != null) {
      glyphLines++;
      final contentStart = cursor + connector.length;
      var contentEnd = line.length;
      String? comment;
      for (var i = contentStart; i + 2 < line.length; i++) {
        if (line.codeUnitAt(i) == 0x20 &&
            line.codeUnitAt(i + 1) == 0x20 &&
            line.codeUnitAt(i + 2) == 0x23) {
          contentEnd = i;
          comment = line.substring(i + 3).trim();
          break;
        }
      }
      var name = line.substring(contentStart, contentEnd).trim();
      final isDir = name.endsWith('/');
      if (isDir) name = name.substring(0, name.length - 1);
      rows.add(AsciiTreeRow(
        depth: cells + 1,
        name: name,
        isDir: isDir,
        comment: comment,
      ));
    } else if (lineIndex == 0 && line.isNotEmpty) {
      var name = line.trim();
      final isDir = name.endsWith('/');
      if (isDir) name = name.substring(0, name.length - 1);
      rows.add(AsciiTreeRow(depth: 0, name: name, isDir: isDir));
    }
  }
  return glyphLines < 2 ? null : rows;
}
