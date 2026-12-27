import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/sheet_messages.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A message of a button in a sheet was drawn below the sheet, unseen.
void main() {
  Future<BuildContext> open(WidgetTester tester, VoidCallback onRow) async {
    final messages = SheetMessages();
    late BuildContext inSheet;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => messages.wrap(child!),
        navigatorObservers: [messages],
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAppSheet<void>(
                context,
                isScrollControlled: true,
                builder: (context) {
                  inSheet = context;
                  return SizedBox(
                    height: 500,
                    child: TextButton(
                      onPressed: onRow,
                      child: const Text('Row'),
                    ),
                  );
                },
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return inSheet;
  }

  testWidgets('a message shows above the sheet and is no wall', (tester) async {
    var rows = 0;
    final sheet = await open(tester, () => rows++);
    showSnack(sheet, 'Asked');
    await tester.pumpAndSettle();
    expect(find.text('Asked').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Row'));
    expect(rows, 1);
    // The sheet closes: one message is left, in the page.
    Navigator.pop(sheet);
    await tester.pumpAndSettle();
    expect(find.text('Asked').hitTestable(), findsOneWidget);
    expect(find.text('Asked'), findsOneWidget);
  });

  testWidgets('Details of an error opens over the sheet', (tester) async {
    final sheet = await open(tester, () {});
    showError(ScaffoldMessenger.of(sheet), 'do it', StateError('odd'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Details').hitTestable());
    await tester.pumpAndSettle();
    expect(find.textContaining('odd'), findsOneWidget);
  });

  testWidgets('Details works after the sheet closed', (tester) async {
    final sheet = await open(tester, () {});
    showError(ScaffoldMessenger.of(sheet), 'do it', StateError('odd'));
    await tester.pumpAndSettle();
    Navigator.pop(sheet);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Details').hitTestable());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('odd'), findsOneWidget);
  });
}
