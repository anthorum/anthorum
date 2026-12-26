import 'package:flutter/services.dart' show TextSelection;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show SizedBox;
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/rich_editor/block_palette.dart';

import '../support/typst_compile.dart';
import '../support/block_flow_harness.dart';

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
    const MagicRequest(action: MagicAction.equation, value: 'x^2 + y^2 = z^2'),
  );
  expect(errors, isEmpty);
  return c.document.toSource();
}

void main() {
  test('the Math tile reuses MagicAction.equation (W67.C-56)', () {
    final tile = kBlockTiles.firstWhere((t) => t.id == 'math');
    expect(tile.action, MagicAction.equation);
    expect(blockTileReady(tile), isTrue);
    expect(kBlockSnippets.containsKey('math'), isFalse);
  });

  test('the equation block round-trips the editor', () {
    final source = _insert();
    expect(source, startsWith('Above\n\n\$ x^2 + y^2 = z^2 \$'));
    expect(AnthorumDocument.parse(source).toSource(), source);
  });

  testWidgets('the equation block compiles', (tester) async {
    await expectTypstCompiles(tester, '${_insert()}\n');
  });

  testWidgets('Add to page > Blocks > Math asks for the equation', (
    tester,
  ) async {
    await mountBlockFlow(tester);
    await tapBlockTile(tester, 'math');
    expect(find.text('Equation'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });
}
