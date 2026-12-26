import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The page after [snippet] was put at the end of [base].
String insertBlock(String base, bool inline, String? snippet) {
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
