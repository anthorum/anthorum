import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

/// The `.typ` fixtures are what the importer writes; anthorum_import_core's
/// `a_mermaid_block_keeps_its_lines` holds them to it.
void main() {
  for (final app in ['obsidian', 'logseq']) {
    test('a flowchart imported from $app reads as a diagram', () {
      final note = File(
        '../../spec/fixtures/mermaid/$app.typ',
      ).readAsStringSync();

      final board = mermaidTextBoard(mermaidFences(note).single.body);
      final text = {for (final card in board.cards) card.id: card.text};

      expect(
        text.values,
        unorderedEquals([
          'Check the shelf',
          'Enough flour?',
          'Order #flour [[bulk]]',
          r'Bake for $5',
        ]),
      );
      expect(
        [for (final e in board.edges) (text[e.from], text[e.to], e.label)],
        unorderedEquals([
          ('Check the shelf', 'Enough flour?', ''),
          ('Enough flour?', 'Order #flour [[bulk]]', 'no'),
          ('Enough flour?', r'Bake for $5', 'yes'),
          ('Order #flour [[bulk]]', r'Bake for $5', ''),
        ]),
      );

      // What the preview and the PDF get: a drawing, no reason for none.
      final drawn = withMermaidDrawings(note);
      expect(drawn, contains('#tylog-board('));
      expect(drawn, isNot(contains('Not drawn')));
    });
  }
}
