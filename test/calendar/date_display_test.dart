import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_board.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/table_grid.dart';
import 'package:anthorum_ui/ds/ds.dart';
import 'package:anthorum_core/table.dart';

import '../support/load_only_source.dart';

const _date = TableColumn('contact', ColumnType.date, label: 'Last contact');
const _columns = [TableColumn('title', ColumnType.text), _date];

Widget _app(Widget body) => MaterialApp(
  theme: anthorumTheme(Brightness.light),
  home: Scaffold(body: body),
);

Future<void> _pumpPropertyField(
  WidgetTester tester, {
  required String value,
  ValueChanged<String>? onChanged,
  bool readOnly = false,
  bool interactive = true,
}) async {
  await tester.pumpWidget(
    _app(
      PropertyField(
        column: _date,
        value: value,
        onChanged: onChanged,
        readOnly: readOnly,
        interactive: interactive,
      ),
    ),
  );
}

TableData _data(String value) => TableData(
  title: 'People',
  columns: _columns,
  rows: [
    ['Mara Voss', value],
  ],
  fixedColumns: true,
);

void main() {
  testWidgets('date picker preserves other updated lines', (tester) async {
    final changes = <String>[];
    Widget field(String value) => _app(
      PropertyField(
        column: _date,
        value: value,
        lines: value.split(', '),
        detail: true,
        onChanged: changes.add,
      ),
    );
    await tester.pumpWidget(field('2026-03-12, 2026-03-13'));
    await tester.tap(find.text('12 Mar 2026'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(field('2026-03-12, 2026-03-14'));
    await tester.tap(find.text('20').last);
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(changes.single, contains('2026-03-14'));
    expect(changes.single, isNot(contains('2026-03-13')));
  });

  testWidgets('date picker leaves another date that took the place', (
    tester,
  ) async {
    final changes = <String>[];
    Widget field(String value) => _app(
      PropertyField(
        column: _date,
        value: value,
        lines: value.split(', '),
        detail: true,
        onChanged: changes.add,
      ),
    );
    await tester.pumpWidget(field('2026-03-12, 2026-03-13'));
    await tester.tap(find.text('12 Mar 2026'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(field('2026-03-01, 2026-03-12, 2026-03-13'));
    await tester.tap(find.text('20').last);
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(changes, isEmpty);
  });

  testWidgets('the date picker opens on a date of the year 0', (tester) async {
    await tester.pumpWidget(
      _app(
        PropertyField(
          column: _date,
          value: '0000-03-12',
          detail: true,
          onChanged: (_) {},
        ),
      ),
    );
    await tester.tap(find.text('0000-03-12'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(DayPickerSheet), findsOneWidget);
  });

  testWidgets('date picker ignores a removed line', (tester) async {
    final changes = <String>[];
    Widget field(String value) => _app(
      PropertyField(
        column: _date,
        value: value,
        lines: value.split(', '),
        detail: true,
        onChanged: changes.add,
      ),
    );
    await tester.pumpWidget(field('2026-03-12, 2026-03-13'));
    await tester.tap(find.text('13 Mar 2026'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(field('2026-03-12'));
    await tester.tap(find.text('20').last);
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(changes, isEmpty);
  });
  testWidgets('date fields display a short human date and keep other text', (
    tester,
  ) async {
    for (final (value, display) in <(String, String)>[
      ('2026-02-02', '2 Feb 2026'),
      ('12 March 2026', '12 Mar 2026'),
      ('05/12/2026', '5 Dec 2026'),
      ('sometime', 'sometime'),
    ]) {
      await _pumpPropertyField(
        tester,
        value: value,
        readOnly: true,
        interactive: false,
      );
      expect(find.text(display), findsOneWidget);
      if (value == '2026-02-02') expect(find.text(value), findsNothing);
    }
    await _pumpPropertyField(tester, value: '');
    expect(find.text('+ add'), findsOneWidget);
  });

  testWidgets('record cards and board cards format date fields', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const RecordCard(
          title: 'Mara Voss',
          fields: [(column: _date, value: '2026-02-02')],
        ),
      ),
    );
    expect(find.text('2 Feb 2026'), findsOneWidget);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatabaseBoard(
            data: _data('2026-02-02'),
            groups: const [
              RowGroup('All', [0], key: 'all'),
            ],
            fields: const [_date],
            onOpen: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('2 Feb 2026'), findsOneWidget);
  });

  testWidgets('table grid formats dates without changing stored text', (
    tester,
  ) async {
    final data = _data('2026-02-02');
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Scaffold(
          body: TableGrid(data: data, order: const [0]),
        ),
      ),
    );
    expect(find.text('2 Feb 2026'), findsOneWidget);
    expect(data.rows[0][1], '2026-02-02');
  });

  testWidgets('database side panel and peek sheet format dates', (
    tester,
  ) async {
    for (final (size, value, display) in <(Size, String, String)>[
      (const Size(1200, 800), '2026-02-02', '2 Feb 2026'),
      (const Size(800, 2000), '05/12/2026', '5 Dec 2026'),
    ]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      final controller = DatabaseController(DataSource(_data(value)));
      await controller.load();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DatabaseScreen(
              controller: controller,
              title: 'People',
              icon: Icons.people,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mara Voss').last);
      await tester.pumpAndSettle();
      final surface = size.width > 1000
          ? find.byKey(const Key('record-side-panel'))
          : find.byType(BottomSheet);
      expect(
        find.descendant(of: surface, matching: find.text(display)),
        findsOneWidget,
      );
    }
  });

  testWidgets('editing a date displays the picked date and commits its value', (
    tester,
  ) async {
    final changes = <String>[];
    await _pumpPropertyField(
      tester,
      value: '2026-03-12',
      onChanged: changes.add,
    );
    await tester.tap(find.text('12 Mar 2026'));
    await tester.pumpAndSettle();
    expect(find.byType(DayPickerSheet), findsOneWidget);
    await tester.tap(find.text('20').last);
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(find.text('20 Mar 2026'), findsOneWidget);
    expect(parseTableDate(changes.single), DateTime(2026, 3, 20));
  });
}
