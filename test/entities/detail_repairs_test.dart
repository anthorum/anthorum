// Repairs of the Details rows of a page: several values, dates, plain text.
import 'package:anthorum_ui/ds/day_picker.dart';
import 'package:anthorum/table/typed_property.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_ui/ds/property_field.dart';
import 'package:anthorum_ui/table/cell_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _address = TableColumn('address', ColumnType.multiSelect, multiple: true);
const _born = TableColumn('born', ColumnType.date);

Future<void> _pump(WidgetTester tester, PropertyField field) =>
    tester.pumpWidget(MaterialApp(home: Scaffold(body: field)));

DateTime _pickerDate(WidgetTester tester) =>
    tester.widget<DayPickerSheet>(find.byType(DayPickerSheet)).initialDate;

void main() {
  test('adding and taking away keeps values with a comma whole', () {
    const path = 'notes/a.typ';
    const source = '= A\n\naddress:: Rua X, 12\naddress:: Rua Y, 3\n';
    List<String> after(String picked) {
      final before = cellText(
        scanNote(path, source).properties['address'],
        _address,
      );
      final changed = applyListChange(
        source,
        path,
        _address,
        before,
        selectedValue(_address, before, picked),
      );
      final value = scanNote(path, changed).properties['address'];
      return value is List ? value.cast<String>() : ['$value'];
    }

    expect(after('Rua Z, 5'), ['Rua X, 12', 'Rua Y, 3', 'Rua Z, 5']);
    expect(after('Rua X, 12'), ['Rua Y, 3']);
  });

  for (final typed in ['01.02.1990', '1/2/1990']) {
    testWidgets('the picker opens on the date shown for $typed', (
      tester,
    ) async {
      await _pump(
        tester,
        PropertyField(
          column: _born,
          value: typed,
          detail: true,
          onChanged: (_) {},
        ),
      );
      await tester.tap(find.text('1 Feb 1990'));
      await tester.pumpAndSettle();
      expect(_pickerDate(tester), DateTime(1990, 2));
    });
  }

  testWidgets('picking one of two dates leaves the other', (tester) async {
    String? written;
    await _pump(
      tester,
      PropertyField(
        column: _born,
        value: '1990-02-01, 1991-03-04',
        lines: const ['1990-02-01', '1991-03-04'],
        detail: true,
        onChanged: (value) => written = value,
      ),
    );
    await tester.tap(find.text('4 Mar 1991'));
    await tester.pumpAndSettle();
    expect(_pickerDate(tester), DateTime(1991, 3, 4));
    await tester.tap(find.text('5'));
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(written, '1990-02-01, 1991-03-05');
    expect(find.text('1 Feb 1990'), findsOneWidget);
    expect(find.text('5 Mar 1991'), findsOneWidget);
  });

  testWidgets('a date picked for a value that changed meanwhile is not lost in '
      'silence', (tester) async {
    String? written;
    PropertyField field(List<String> dates) => PropertyField(
      column: _born,
      value: dates.join(', '),
      lines: dates,
      detail: true,
      onChanged: (value) => written = value,
    );
    await _pump(tester, field(['1990-02-01', '1991-03-04']));
    await tester.tap(find.text('4 Mar 1991'));
    await tester.pumpAndSettle();
    // A sync changes the line.
    await _pump(tester, field(['1990-02-01', '1992-06-07']));
    await tester.tap(find.text('5'));
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(written, isNull);
    expect(find.textContaining('your date was not saved'), findsOneWidget);
  });

  // A computer takes the focus away with the window; a phone keeps it.
  testWidgets(
    'a field emptied to paste from another app stays open meanwhile',
    (tester) async {
      final written = <String>[];
      await _pump(
        tester,
        PropertyField(
          column: const TableColumn('city', ColumnType.text),
          value: 'Porto',
          detail: true,
          onChanged: written.add,
        ),
      );
      await tester.tap(find.text('Porto'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('property-edit')), '');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(written, isEmpty);
      await tester.enterText(find.byKey(const Key('property-edit')), 'Faro');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(written, ['Faro']);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.macOS,
    }),
  );

  testWidgets('a table cell with two dates is edited as text', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => editCellInPlace(
                context,
                cell: const Rect.fromLTWH(0, 0, 300, 48),
                column: _born,
                value: '1990-02-01, 1991-03-04',
              ),
              child: const Text('edit'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('edit'));
    await tester.pumpAndSettle();
    expect(find.byType(DayPickerSheet), findsNothing);
    expect(find.text('1990-02-01, 1991-03-04'), findsOneWidget);
  });

  testWidgets('a version that looks like a date shows as typed', (
    tester,
  ) async {
    await _pump(
      tester,
      const PropertyField(
        column: TableColumn('version', ColumnType.text),
        value: '1.2.2024',
        detail: true,
      ),
    );
    expect(find.text('1.2.2024'), findsOneWidget);
  });
}
