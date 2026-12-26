import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';

import '../support/typst_compile.dart';

const _lab = 'PC : PC LAB 01 :\nPC : PC LAB 02 : BOLT\nPC : PC LAB 03 :';

void main() {
  testWidgets('selected delimited lines convert to a table (W68.7-5)', (
    tester,
  ) async {
    var saved = '';
    final controller = AnthorumEditingController(
      source: 'Before\n\n$_lab\n\nAfter',
      onSourceChanged: (value) => saved = value,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    final start = controller.text.indexOf('PC : PC LAB 01');
    final end = controller.text.indexOf('After');
    controller.selection = TextSelection(baseOffset: start, extentOffset: end);
    final lines = controller.selectedPlainLines;
    expect(lines, isNotNull);
    expect(detectTableSeparator(lines!), ':');
    expect(
      controller.convertSelectionToTable(
        source: delimitedTableSource(lines, ':', header: false),
      ),
      isTrue,
    );
    expect(saved, contains('#table('));
    expect(saved, contains('[BOLT]'));
    expect(saved, startsWith('Before'));
    expect(saved.trimRight(), endsWith('After'));
    await expectTypstCompiles(tester, saved);

    controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: 'Before'.length,
    );
    expect(controller.selectedPlainLines, isNull);
  });

  testWidgets('a table from part of a paragraph lands in place (Mac check)', (
    tester,
  ) async {
    // Lines typed with Return stay one paragraph; the table used to go after
    // the whole paragraph, behind the unselected line.
    var saved = '';
    final controller = AnthorumEditingController(
      source: 'Before\n\nname;qty\ndrill;2\nsaw;1',
      onSourceChanged: (value) => saved = value,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    final start = controller.text.indexOf('name;qty');
    final end = controller.text.indexOf('drill;2') + 'drill;2'.length;
    controller.selection = TextSelection(baseOffset: start, extentOffset: end);
    final lines = controller.selectedPlainLines!;
    expect(
      controller.convertSelectionToTable(
        source: delimitedTableSource(lines, ';', header: true),
      ),
      isTrue,
    );
    expect(saved.indexOf('#table('), lessThan(saved.indexOf('saw;1')));
    expect(saved.indexOf('Before'), lessThan(saved.indexOf('#table(')));
    expect(saved, isNot(contains('name;qty')));
    await expectTypstCompiles(tester, saved);
  });
}
