import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/rich_editor/block_palette.dart';

import '../support/insert_block.dart';
import '../support/typst_compile.dart';

const _cases = [
  (
    'figure',
    r'''#figure(rect(width: 60%, height: 3cm, fill: luma(92%)), caption: [Caption])''',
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
