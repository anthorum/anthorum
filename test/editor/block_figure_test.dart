import 'package:flutter/services.dart' show TextSelection;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/rich_editor/block_palette.dart';

import '../support/typst_compile.dart';

const _cases = [
  (
    'figure',
    r'''#figure(rect(width: 60%, height: 3cm, fill: luma(92%)), caption: [Caption])''',
    false,
  ),
];

String _insert(String base, bool inline, String? snippet) {
  final errors = <Object>[];
  final c = AnthorumEditingController(
    source: base,
    onSourceChanged: (_) {},
    onError: errors.add,
    onProtectedTap: (_) {},
  );
  addTearDown(c.dispose);
  c.selection = TextSelection.collapsed(offset: base.length);
  c.applyMagic(
    MagicRequest(
      action: MagicAction.block,
      kind: inline ? 'inline' : null,
      value: snippet,
    ),
  );
  expect(errors, isEmpty);
  return c.document.toSource();
}

void main() {
  for (final (id, snippet, inline) in _cases) {
    test('$id snippet is registered and round-trips the editor', () {
      expect(kBlockSnippets[id], snippet);
      final source = _insert(
        inline ? 'Text' : 'Above',
        inline,
        kBlockSnippets[id],
      );
      expect(source, startsWith(inline ? 'Text$snippet' : 'Above\n\n$snippet'));
      expect(AnthorumDocument.parse(source).toSource(), source);
    });

    testWidgets('$id snippet compiles', (tester) async {
      final source = _insert(inline ? 'Text' : 'Above', inline, snippet);
      await expectTypstCompiles(tester, '$source\n');
    });
  }
}
