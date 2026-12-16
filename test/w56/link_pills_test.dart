import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/table_grid.dart';
import 'package:anthorum/widgets/ds/ds.dart';
import 'package:anthorum_core/table.dart';

const _linkColumn = TableColumn(
  'org',
  ColumnType.entity,
  label: 'Organization',
  multiple: true,
);

void main() {
  Future<void> pumpGrid(WidgetTester tester, String value) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final data = TableData(
      title: 'Organizations',
      columns: const [_linkColumn],
      rows: [
        [value],
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Scaffold(
          body: TableGrid(data: data, order: const [0]),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pumpField(
    WidgetTester tester,
    TableColumn column,
    String value,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Scaffold(
          body: PropertyField(column: column, value: value, readOnly: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void expectLinkedLabels() {
    expect(find.text('Smith, John'), findsOneWidget);
    expect(find.text('Acme'), findsOneWidget);
    expect(find.byType(PropertyPill), findsNWidgets(2));
    expect(find.textContaining('id-a'), findsNothing);
    expect(find.textContaining('id-b'), findsNothing);
    expect(find.textContaining('[['), findsNothing);
  }

  group('entity link pills', () {
    testWidgets('grid shows labels for multiple links without ids', (
      tester,
    ) async {
      await pumpGrid(tester, '[[id-a|Smith, John]], [[id-b|Acme]]');
      expectLinkedLabels();
    });

    testWidgets('field shows labels for multiple links without ids', (
      tester,
    ) async {
      await pumpField(
        tester,
        _linkColumn,
        '[[id-a|Smith, John]], [[id-b|Acme]]',
      );
      expectLinkedLabels();
    });

    testWidgets('grid shows an unlabeled target', (tester) async {
      await pumpGrid(tester, '[[Ana]]');
      expect(find.text('Ana'), findsOneWidget);
      expect(find.byType(PropertyPill), findsOneWidget);
    });

    testWidgets('field shows an unlabeled target', (tester) async {
      await pumpField(tester, _linkColumn, '[[Ana]]');
      expect(find.text('Ana'), findsOneWidget);
      expect(find.byType(PropertyPill), findsOneWidget);
    });

    testWidgets('grid keeps plain comma text together', (tester) async {
      await pumpGrid(tester, 'Smith, John');
      expect(find.text('Smith, John'), findsOneWidget);
      expect(find.byType(PropertyPill), findsOneWidget);
    });

    testWidgets('field keeps plain comma text together', (tester) async {
      await pumpField(tester, _linkColumn, 'Smith, John');
      expect(find.text('Smith, John'), findsOneWidget);
      expect(find.byType(PropertyPill), findsOneWidget);
    });

    testWidgets('grid shows no pill for an empty value', (tester) async {
      await pumpGrid(tester, '');
      expect(find.byType(PropertyPill), findsNothing);
    });

    testWidgets('field shows no pill for an empty value', (tester) async {
      await pumpField(tester, _linkColumn, '');
      expect(find.byType(PropertyPill), findsNothing);
    });
  });

  group('multi-select pills remain comma separated', () {
    const column = TableColumn('tags', ColumnType.multiSelect, multiple: true);

    testWidgets('grid shows two multi-select pills', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final data = TableData(
        title: 'Tags',
        columns: const [column],
        rows: const [
          ['a, b'],
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(Brightness.light),
          home: Scaffold(
            body: TableGrid(data: data, order: const [0]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('a'), findsOneWidget);
      expect(find.text('b'), findsOneWidget);
      expect(find.byType(PropertyPill), findsNWidgets(2));
    });

    testWidgets('field shows two multi-select pills', (tester) async {
      await pumpField(tester, column, 'a, b');
      expect(find.text('a'), findsOneWidget);
      expect(find.text('b'), findsOneWidget);
      expect(find.byType(PropertyPill), findsNWidgets(2));
    });
  });
}
