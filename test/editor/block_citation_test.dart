import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show SizedBox;
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor/block_palette.dart';

import '../support/settle.dart';
import '../support/block_flow_harness.dart';

void main() {
  test('the Citation tile reuses MagicAction.citation (W67.C-54)', () {
    final tile = kBlockTiles.firstWhere((t) => t.id == 'citation');
    expect(tile.action, MagicAction.citation);
    expect(blockTileReady(tile), isTrue);
    expect(kBlockSnippets.containsKey('citation'), isFalse);
  });

  testWidgets('Add to page > Blocks > Citation opens the bibliography picker', (
    tester,
  ) async {
    await mountBlockFlow(tester);
    await tapBlockTile(tester, 'citation');
    await settleUntil(
      tester,
      () => find.text('Working memory in children').evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 50),
    );
    await tester.pumpAndSettle();
    expect(find.text('Working memory in children'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
