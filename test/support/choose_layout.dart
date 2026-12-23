import 'package:anthorum_core/table.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Cards, Table and Board are chosen in the Display sheet, behind the layout
/// icon in the app bar.
Future<void> openDisplayByIcon(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('database-display')));
  await tester.pumpAndSettle();
}

Future<void> _close(WidgetTester tester) async {
  Navigator.of(tester.element(find.byType(BottomSheet))).pop();
  await tester.pumpAndSettle();
}

Finder _switch() => find.byType(SegmentedButton<ViewLayout>);

Future<void> chooseLayout(WidgetTester tester, String label) async {
  await openDisplayByIcon(tester);
  await tester.tap(find.descendant(of: _switch(), matching: find.text(label)));
  await tester.pumpAndSettle();
  await _close(tester);
}

/// The layout the Display sheet shows as chosen.
Future<ViewLayout> chosenLayout(WidgetTester tester) async {
  await openDisplayByIcon(tester);
  final layout = tester
      .widget<SegmentedButton<ViewLayout>>(_switch())
      .selected
      .single;
  await _close(tester);
  return layout;
}
