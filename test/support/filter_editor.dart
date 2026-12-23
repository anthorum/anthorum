import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Steps through the filter editor of the Display sheet.
final filterField = find.byKey(const Key('filter-field'));
final filterCondition = find.byKey(const Key('filter-condition'));
final filterValue = find.byKey(const Key('filter-value'));
final filterDone = find.byKey(const Key('filter-done'));

Finder menuItem(String label) => find.widgetWithText(MenuItemButton, label);

/// The choices of the open menu, top to bottom.
List<String> menuLabels(WidgetTester tester) => [
  for (final text in tester.widgetList<Text>(
    find.descendant(
      of: find.byType(MenuItemButton),
      matching: find.byType(Text),
    ),
  ))
    text.data!,
];

Future<void> tapShown(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> chooseInMenu(
  WidgetTester tester,
  Finder menu,
  String label,
) async {
  await tapShown(tester, menu);
  await tapShown(tester, menuItem(label));
}

/// Adds a filter up to its value; the editor stays open.
Future<void> startFilter(
  WidgetTester tester,
  String field,
  String condition,
) async {
  await tapShown(tester, find.text('Add filter').last);
  await chooseInMenu(tester, filterField, field);
  await chooseInMenu(tester, filterCondition, condition);
}

Future<void> tapFilterChip(WidgetTester tester, String label) =>
    tapShown(tester, find.widgetWithText(FilterChip, label));
