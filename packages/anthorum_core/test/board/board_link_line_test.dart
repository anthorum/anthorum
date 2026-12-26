import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('board link line has the board: destination and a text label', () {
    expect(
      boardLinkLine('mermaid-1', 'Diagram from Notes'),
      '#link("board:mermaid-1")[Board: Diagram from Notes]',
    );
  });

  test('a note with the board link line compiles', () {
    if (Process.runSync('which', ['typst']).exitCode != 0) {
      markTestSkipped('typst not on PATH');
      return;
    }
    final dir = Directory.systemTemp.createTempSync('board-link-line');
    try {
      final file = File('${dir.path}/n.typ')
        ..writeAsStringSync(
          '= N\n\n${boardLinkLine('mermaid-1', 'Diagram from N')}\n',
        );
      final compiled = Process.runSync('typst', [
        'compile',
        file.path,
        '${file.path}.pdf',
      ]);
      expect(compiled.exitCode, 0, reason: '${compiled.stderr}');
    } finally {
      dir.deleteSync(recursive: true);
    }
  });
}
