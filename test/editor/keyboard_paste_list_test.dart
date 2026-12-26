import 'package:flutter/services.dart' show TextEditingValue, TextSelection;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';

import '../support/typst_compile.dart';

void main() {
  testWidgets('keyboard paste of two list items round-trips', (tester) async {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: '',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    const pasted = '- a\n- b';
    controller.value = const TextEditingValue(
      text: pasted,
      selection: TextSelection.collapsed(offset: pasted.length),
    );

    expect(saved, isNotEmpty);
    // Like the menu paste, insertBlock leaves an empty paragraph after the list.
    expect(saved.last, startsWith(pasted));
    expect(saved.last, isNot(contains(r'\-')));
    await expectTypstCompiles(tester, saved.last);
  });
}
