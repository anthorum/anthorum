import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/controlled_editor.dart' show MagicAction, MagicRequest;
import 'package:anthorum/rich_editor.dart';

import 'typst_compile.dart';

void main() {
  testWidgets('tag inserted at a list item start stays inside the list', (
    tester,
  ) async {
    final saved = <String>[];
    final errors = <Object>[];
    final controller = AnthorumEditingController(
      source: '- milk\n- bread',
      onSourceChanged: saved.add,
      onError: errors.add,
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Match the + → Tag action: it applies a tag MagicRequest to the current
    // selection. The caret is before the second item's visible bullet glyph.
    controller.selection = TextSelection.collapsed(
      offset: controller.text.indexOf('\n') + 1,
    );
    controller.applyMagic(
      const MagicRequest(action: MagicAction.tag, value: 'shop'),
    );

    expect(errors, isEmpty);
    expect(saved, isNotEmpty);
    final source = saved.last;
    expect(source, startsWith('- milk\n- #tylog.tag('));
    expect(source, contains('#tylog.tag("shop")'));
    await expectTypstCompiles(tester, source);
  });
}
