import 'package:flutter/services.dart' show TextSelection;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show SizedBox;
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/rich_editor/block_palette.dart';
import 'package:anthorum/rich_editor/divider_spec.dart';

import '../support/typst_compile.dart';
import '../support/block_flow_harness.dart';

const _line = '#line(length: 100%)';

String _insert() {
  final errors = <Object>[];
  final c = AnthorumEditingController(
    source: 'Above',
    onSourceChanged: (_) {},
    onError: errors.add,
    onProtectedTap: (_) {},
  );
  addTearDown(c.dispose);
  c.selection = const TextSelection.collapsed(offset: 5);
  c.applyMagic(
    MagicRequest(action: MagicAction.block, value: kBlockSnippets['divider']),
  );
  expect(errors, isEmpty);
  return c.document.toSource();
}

void main() {
  test('divider snippet is the plain 1pt rule (W67.C-38)', () {
    expect(
      kBlockSnippets['divider'],
      dividerSource((thickness: 1.0, dash: 'solid')),
    );
    expect(kBlockSnippets['divider'], _line);
  });

  test('inserted divider round-trips the editor', () {
    final source = _insert();
    expect(source, contains('Above\n\n$_line'));
    expect(AnthorumDocument.parse(source).toSource(), source);
  });

  testWidgets('inserted divider compiles', (tester) async {
    await expectTypstCompiles(tester, '${_insert()}\n');
  });

  testWidgets('Add to page > Blocks > Divider inserts it', (tester) async {
    final home = await mountBlockFlow(tester);
    await tapBlockTile(tester, 'divider');
    expect(home.sourceController.text, contains(_line));
    await tester.pumpWidget(const SizedBox());
  });
}
