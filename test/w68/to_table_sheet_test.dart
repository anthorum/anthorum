import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/to_table_sheet.dart';

import '../w48/typst_compile.dart';

const lab = 'PC : PC LAB 01 :\nPC : PC LAB 02 : BOLT\nPC : PC LAB 03 :';

Future<void> openSheet(
  WidgetTester tester,
  String text,
  void Function(String?) onResult,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                onResult(await showToTableSheet(context, text)),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

Finder get headerSwitch =>
    find.widgetWithText(SwitchListTile, 'First line is header');

void main() {
  testWidgets('previews detected separator and inserts a table', (
    tester,
  ) async {
    String? result;
    await openSheet(tester, lab, (value) => result = value);

    for (final separator in [':', '|', 'tab', ';', ',']) {
      final chip = find.byKey(ValueKey('to-table-sep-$separator'));
      expect(chip, findsOneWidget);
      expect(tester.widget<ChoiceChip>(chip).selected, separator == ':');
    }
    expect(tester.widget<SwitchListTile>(headerSwitch).value, isFalse);
    expect(find.text('BOLT'), findsWidgets);

    await tester.tap(find.text('Insert'));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result, contains('columns: 3'));
    expect(result, contains('[BOLT]'));
    await expectTypstCompiles(tester, result!);
  });

  testWidgets('inserts a header when the switch is on', (tester) async {
    String? result;
    await openSheet(tester, lab, (value) => result = value);

    await tester.tap(headerSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(headerSwitch).value, isTrue);
    await tester.tap(find.text('Insert'));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result, contains('[*PC*]'));
    await expectTypstCompiles(tester, result!);
  });

  testWidgets('markdown separator row enables header by default', (
    tester,
  ) async {
    await openSheet(
      tester,
      '| Name | Room |\n| --- | --- |\n| Ada | 1 |',
      (_) {},
    );

    expect(tester.widget<SwitchListTile>(headerSwitch).value, isTrue);
  });

  testWidgets('a separator with fewer than two columns disables Insert', (
    tester,
  ) async {
    await openSheet(tester, lab, (_) {});

    await tester.tap(find.byKey(const ValueKey('to-table-sep-,')));
    await tester.pumpAndSettle();
    final insert = find.ancestor(
      of: find.text('Insert'),
      matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
    );
    expect(insert, findsOneWidget);
    expect(tester.widget<ButtonStyleButton>(insert).onPressed, isNull);
  });
}
