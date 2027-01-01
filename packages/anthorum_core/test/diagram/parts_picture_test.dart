import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

/// docs/parts.md is written by tool/parts_picture.py (WT.6). Its pictures must
/// stay inside what our own Mermaid reader draws, or the page shows text.
void main() {
  test('the picture of the parts is drawn by our own Mermaid reader', () {
    final page = File('../../docs/parts.md').readAsStringSync();
    final fences = mermaidFences(page);
    expect(fences, hasLength(2));
    for (final fence in fences) {
      final lines = fence.body.split('\n');
      final links = lines
          .where((line) => line.contains(' --> ') || line.contains(' --- '))
          .length;
      final diagram = parseFlowchart(fence.body);
      expect(diagram.edges, hasLength(links));
      expect(diagram.nodes.length, lines.length - links - 1);
      expect(
        diagram.nodes.where((node) => node.label.isEmpty),
        isEmpty,
        reason: 'every part has a name',
      );
    }
  });
}
