import 'package:flutter/services.dart' show TextEditingValue, TextSelection;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/controlled_editor.dart';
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

  testWidgets('a pasted list keeps ~, // and web addresses', (tester) async {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: '',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    const pasted = '- about ~5 km\n- this // that\n- see https://example.org/a';
    controller.value = const TextEditingValue(
      text: pasted,
      selection: TextSelection.collapsed(offset: pasted.length),
    );
    expect(
      saved.last,
      startsWith(
        '- about \\~5 km\n- this \\// that\n- see https://example.org/a',
      ),
    );
    expect(controller.text, contains('this // that'));
    await expectTypstCompiles(tester, saved.last);
  });

  test('a title with // or ~ does not break the link it stands in', () {
    String linked(String title) => applyMagicEdit(
      '',
      const TextSelection.collapsed(offset: 0),
      MagicRequest(action: MagicAction.mention, id: 'a', value: title),
    ).text;
    expect(linked('this // that ~ 5'), contains(r'[this \// that \~ 5]'));
    for (final address in [
      'https://example.org',
      'https://example.org/~ada/my_file',
      'https://example.org/a//b?to=https://example.org/c',
    ]) {
      expect(linked('see $address'), contains('[see $address]'));
    }
    // The address ends before the bracket that would end the link.
    expect(
      linked('https://example.org/a] // b'),
      contains(r'[https://example.org/a\] \// b]'),
    );
  });
}
