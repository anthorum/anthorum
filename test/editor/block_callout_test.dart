import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/rich_editor/block_palette.dart';

import '../support/insert_block.dart';
import '../support/typst_compile.dart';

const _cases = [
  (
    'note',
    r'''#block(fill: luma(96%), inset: 8pt, radius: 4pt, stroke: (left: 2pt + blue))[*Note* Text]''',
    false,
  ),
  (
    'tip',
    r'''#block(fill: luma(96%), inset: 8pt, radius: 4pt, stroke: (left: 2pt + green))[*Tip* Text]''',
    false,
  ),
  (
    'warning',
    r'''#block(fill: luma(96%), inset: 8pt, radius: 4pt, stroke: (left: 2pt + orange))[*Warning* Text]''',
    false,
  ),
];

void main() {
  for (final (id, snippet, inline) in _cases) {
    test('$id snippet is registered and round-trips the editor', () {
      expect(kBlockSnippets[id], snippet);
      final source = insertBlock(
        inline ? 'Text' : 'Above',
        inline,
        kBlockSnippets[id],
      );
      expect(source, startsWith(inline ? 'Text$snippet' : 'Above\n\n$snippet'));
      expect(AnthorumDocument.parse(source).toSource(), source);
    });

    testWidgets('$id snippet compiles', (tester) async {
      final source = insertBlock(inline ? 'Text' : 'Above', inline, snippet);
      await expectTypstCompiles(tester, '$source\n');
    });
  }
}
