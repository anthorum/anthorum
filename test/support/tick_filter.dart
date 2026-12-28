// The drop-downs of ticks above a list, as a person uses them.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The drop-down of [field].
Finder tickChip(String field) => find.byKey(Key('tick-chip-$field'));

/// Opens the drop-down of [field], or closes it when it is open.
Future<void> pressTickChip(WidgetTester tester, String field) async {
  await tester.ensureVisible(tickChip(field));
  await tester.pump();
  await tester.tap(tickChip(field));
  await tester.pumpAndSettle();
}

Future<void> _inMenu(WidgetTester tester, String field, String key) async {
  await pressTickChip(tester, field);
  // CheckboxMenuButton gives its key to the button inside it too.
  final item = find.byKey(ValueKey(key)).first;
  await tester.ensureVisible(item);
  await tester.tap(item);
  await tester.pumpAndSettle();
  // "Clear" closes the menu by itself; a tick leaves it open.
  if (find.byType(CheckboxMenuButton).evaluate().isNotEmpty) {
    await pressTickChip(tester, field);
  }
}

/// Ticks [value] of [field], or unticks it when it is ticked.
Future<void> toggleTick(WidgetTester tester, String field, String value) =>
    _inMenu(tester, field, 'tick-$value');

/// Presses "Clear" in the drop-down of [field].
Future<void> clearTicks(WidgetTester tester, String field) =>
    _inMenu(tester, field, 'tick-clear');

/// The values the drop-down of [field] offers, in order, each with its count
/// and whether it is ticked.
Future<List<({String value, int count, bool ticked})>> tickItems(
  WidgetTester tester,
  String field,
) async {
  await pressTickChip(tester, field);
  final items = [
    for (final item in tester.widgetList<CheckboxMenuButton>(
      find.byType(CheckboxMenuButton),
    ))
      (
        value: (item.child! as Text).data!,
        count: int.parse((item.trailingIcon! as Text).data!),
        ticked: item.value!,
      ),
  ];
  await pressTickChip(tester, field);
  return items;
}

/// The number of items each value of [field] has.
Future<Map<String, int>> tickCounts(WidgetTester tester, String field) async =>
    {for (final item in await tickItems(tester, field)) item.value: item.count};

/// What the drop-down of [field] says while it is closed: its name, and
/// "Name · 2" with two ticks.
String tickLabel(WidgetTester tester, String field) => [
  for (final text in tester.widgetList<Text>(
    find.descendant(of: tickChip(field), matching: find.byType(Text)),
  ))
    text.data!,
].join(' · ');
