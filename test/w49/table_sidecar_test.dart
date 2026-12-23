import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/table_entry.dart';

import 'fake_table_source.dart';

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> _openDisplay(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('database-more')));
  await tester.pumpAndSettle();
  await _tap(tester, 'Display…');
}

void main() {
  testWidgets('the sidecar is written only when a version 1 setting changed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = FakeTableSource();
    await tester.pumpWidget(
      MaterialApp(home: TableHost(source: source, desktop: false)),
    );
    await tester.pumpAndSettle();
    expect(source.saveSettingsCalls, isEmpty);

    // Switching the layout is a view change but not a sidecar change.
    await _tap(tester, 'Table');
    await _openDisplay(tester);
    await _tap(tester, 'Cards');
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(source.saveSettingsCalls, isEmpty);

    // Opening and closing Display unchanged writes nothing either.
    await _openDisplay(tester);
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(source.saveSettingsCalls, isEmpty);

    // A sort is part of version 1: one write, and never a `views` list.
    await _openDisplay(tester);
    await tester.ensureVisible(find.text('Sort: none'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Sort: none');
    await _tap(tester, 'Last name');
    await tester.tap(find.byTooltip('Sort descending'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(source.saveSettingsCalls, hasLength(1));
    final written = source.saveSettingsCalls.single;
    expect(written.sortColumn, 'Last name');
    expect(written.sortAscending, isFalse);
    expect(jsonEncode(written.toJson()), isNot(contains('views')));
  });
}
