import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:two_dimensional_scrollables/two_dimensional_scrollables.dart';
import 'package:anthorum_ui/table/table_grid.dart';
import 'package:anthorum_ui/ds/ds.dart';
import 'package:anthorum_core/table.dart';

import '../../packages/anthorum_core/test/support/timing.dart';
import '../support/fake_table_source.dart';

void main() {
  void setScreenSize(WidgetTester tester) {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> showGrid(WidgetTester tester) async {
    setScreenSize(tester);
    final data = await FakeTableSource().load();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TableGrid(
            data: data,
            order: List.generate(data.rows.length, (index) => index),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> showData(
    WidgetTester tester,
    TableData data, {
    int rowLines = 1,
    void Function(int, int)? onCellTap,
    double scale = 1,
  }) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: TableGrid(
              data: data,
              order: List.generate(data.rows.length, (index) => index),
              rowLines: rowLines,
              onCellTap: onCellTap,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder cell(int row, int column) => find.byKey(Key('grid-cell-$row-$column'));

  Finder inside(Finder parent, Finder child) =>
      find.descendant(of: parent, matching: child);

  testWidgets('headers show type icons before small grey column titles', (
    tester,
  ) async {
    const columns = [
      TableColumn('name', ColumnType.text, label: 'Name'),
      TableColumn(
        'role',
        ColumnType.select,
        readOnly: true,
        managed: true,
        label: 'Role',
      ),
      TableColumn('Title', ColumnType.text, readOnly: true),
      TableColumn('Tags', ColumnType.multiSelect, readOnly: true),
    ];
    await showData(
      tester,
      const TableData(title: 'People', columns: columns, rows: []),
    );
    for (final column in columns) {
      final header = find.byKey(Key('grid-header-${column.name}'));
      final icon = inside(
        header,
        find.byIcon(fieldTypeIcon(column.type, locked: column.managed)),
      );
      final title = inside(header, find.text(column.title));
      expect(icon, findsOneWidget);
      expect(title, findsOneWidget);
      expect(tester.getTopLeft(icon).dx, lessThan(tester.getTopLeft(title).dx));
      expect(
        tester.widget<Text>(title).style?.fontWeight,
        isNot(FontWeight.bold),
      );
    }
  });

  testWidgets('a pill cell that is too long ends with an ellipsis', (
    tester,
  ) async {
    const data = TableData(
      title: 'People',
      columns: [TableColumn('tags', ColumnType.multiSelect)],
      rows: [
        [
          'an-extremely-long-tag-name-that-cannot-fit-in-any-column, another-very-long-tag-name-that-also-cannot-fit',
        ],
      ],
    );
    await showData(tester, data);
    expect(tester.takeException(), isNull);
    final cellRect = tester.getRect(cell(0, 0));
    for (final pill in tester.widgetList(
      inside(cell(0, 0), find.byType(PropertyPill)),
    )) {
      final rect = tester.getRect(find.byWidget(pill));
      expect(rect.right, lessThanOrEqualTo(cellRect.right));
    }
    expect(
      tester
          .widgetList<Text>(inside(cell(0, 0), find.byType(Text)))
          .every((text) => text.overflow == TextOverflow.ellipsis),
      isTrue,
    );
  });

  testWidgets('cells display pills, email colour and checkbox icons', (
    tester,
  ) async {
    const data = TableData(
      title: 'People',
      columns: [
        TableColumn('role', ColumnType.select),
        TableColumn('tags', ColumnType.multiSelect),
        TableColumn('people', ColumnType.entity),
        TableColumn('email', ColumnType.email),
        TableColumn('done', ColumnType.checkbox),
      ],
      rows: [
        // Link cells hold link text; plain text is one link (W56.T3).
        ['Engineer', 'a, b', '[[a|Ana]], [[b|Bo]]', 'a@example.com', 'true'],
        ['', '', '', '', 'yes'],
        ['', '', '', '', 'false'],
        ['', '', '', '', 'other'],
      ],
    );
    (int, int)? tapped;
    await showData(
      tester,
      data,
      onCellTap: (row, column) => tapped = (row, column),
    );
    for (final entry in {
      0: ['Engineer'],
      1: ['a', 'b'],
      2: ['Ana', 'Bo'],
    }.entries) {
      final pills = inside(cell(0, entry.key), find.byType(PropertyPill));
      expect(pills, findsNWidgets(entry.value.length));
      expect(
        tester.widgetList<PropertyPill>(pills).map((pill) => pill.label),
        entry.value,
      );
    }
    final email = inside(cell(0, 3), find.text('a@example.com'));
    expect(
      tester.widget<Text>(email).style?.color,
      Theme.of(tester.element(email)).colorScheme.primary,
    );
    for (var row = 0; row < 4; row++) {
      expect(
        inside(
          cell(row, 4),
          find.byIcon(
            row < 2 ? Icons.check_box : Icons.check_box_outline_blank,
          ),
        ),
        findsOneWidget,
      );
    }
    await tester.tap(cell(0, 4));
    expect(tapped, (0, 4));
  });

  testWidgets('locked rows show muted text and a lock in the first cell', (
    tester,
  ) async {
    const data = TableData(
      title: 'People',
      columns: [
        TableColumn('name', ColumnType.text),
        TableColumn('role', ColumnType.text),
      ],
      rows: [
        ['Open', 'Writer'],
        ['Locked', 'Reader'],
      ],
      lockedRows: {1: 'pack'},
    );
    await showData(tester, data);
    expect(inside(cell(1, 0), find.byIcon(Icons.lock)), findsOneWidget);
    expect(inside(cell(0, 0), find.byIcon(Icons.lock)), findsNothing);
    for (var column = 0; column < 2; column++) {
      final text = inside(cell(1, column), find.text(data.rows[1][column]));
      expect(
        tester.widget<Text>(text).style?.color,
        Theme.of(tester.element(text)).colorScheme.onSurfaceVariant,
      );
    }
  });

  testWidgets('row lines set height and truncate long text at each limit', (
    tester,
  ) async {
    final longValue = List.filled(200, 'x').join();
    final data = TableData(
      title: 'Text',
      columns: const [TableColumn('x', ColumnType.text)],
      rows: [
        ...List.generate(50, (_) => ['ab']),
        [longValue],
      ],
    );
    for (final lines in [1, 2, 3]) {
      await showData(tester, data, rowLines: lines, scale: 1.25);
      final first = cell(0, 0);
      final context = tester.element(first);
      final style = Theme.of(context).textTheme.bodyMedium!;
      final lineHeight =
          MediaQuery.textScalerOf(context).scale(style.fontSize!) *
          style.height!;
      expect(
        tester.getSize(first).height,
        closeTo(kMinTapTarget + (lines - 1) * lineHeight, 0.01),
      );
      expect(
        tester.getSize(find.byKey(const Key('grid-header-x'))).width,
        inInclusiveRange(96, 100),
      );
      await tester.drag(find.byType(TableView), const Offset(0, -5000));
      await tester.pumpAndSettle();
      final text = tester.widget<Text>(
        inside(cell(50, 0), find.text(longValue)),
      );
      expect(text.maxLines, lines);
      expect(text.overflow, TextOverflow.ellipsis);
      await tester.drag(find.byType(TableView), const Offset(0, 5000));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('widths sample only the first 50 rows', (tester) async {
    TableData data(bool includeLong) => TableData(
      title: 'Sample',
      columns: const [TableColumn('x', ColumnType.text)],
      rows: [
        ...List.generate(50, (_) => ['ab']),
        if (includeLong) [List.filled(400, 'x').join()],
      ],
    );
    await showData(tester, data(false));
    final header = find.byKey(const Key('grid-header-x'));
    final sampledWidth = tester.getSize(header).width;
    await showData(tester, data(true));
    expect(tester.getSize(header).width, sampledWidth);
    expect(sampledWidth, inInclusiveRange(96, 280));
  });

  testWidgets('large grid builds lazily and rebuilds quickly', (tester) async {
    setScreenSize(tester);
    final types = [
      ColumnType.text,
      ColumnType.select,
      ColumnType.number,
      ColumnType.checkbox,
    ];
    final data = TableData(
      title: 'Large',
      columns: List.generate(
        10,
        (i) => TableColumn('c$i', types[i % types.length]),
      ),
      rows: List.generate(
        5000,
        (row) => List.generate(
          10,
          (column) => ['text', 'option', '42', 'true'][column % 4],
        ),
      ),
    );
    final order = List.generate(data.rows.length, (index) => index);
    late StateSetter rebuild;
    final watch = Stopwatch()..start();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return TableGrid(data: data, order: order);
            },
          ),
        ),
      ),
    );
    watch.stop();
    expect(watch.elapsed, lessThan(timeLimit(const Duration(seconds: 3))));
    expect(find.byType(TableView), findsOneWidget);
    expect(
      find
          .byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                (widget.key! as ValueKey<String>).value.startsWith(
                  'grid-cell-',
                ),
          )
          .evaluate()
          .length,
      lessThan(100),
    );
    watch.reset();
    watch.start();
    for (var i = 0; i < 5; i++) {
      rebuild(() {});
      await tester.pump();
    }
    watch.stop();
    expect(watch.elapsed, lessThan(timeLimit(const Duration(milliseconds: 1500))));
  });

  testWidgets('shows headers and cell values', (tester) async {
    await showGrid(tester);

    expect(find.byKey(const Key('grid-header-Last name')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('grid-cell-0-0')),
        matching: find.text('Tiago'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('header long press reports its column', (tester) async {
    setScreenSize(tester);
    final data = await FakeTableSource().load();
    int? pressed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TableGrid(
            data: data,
            order: List.generate(data.rows.length, (index) => index),
            onHeaderLongPress: (column) => pressed = column,
          ),
        ),
      ),
    );
    await tester.longPress(find.byKey(const Key('grid-header-First name')));
    expect(pressed, 0);
  });

  testWidgets('keeps the header visible while scrolling down', (tester) async {
    await showGrid(tester);

    expect(find.byKey(const Key('grid-cell-0-1')), findsOneWidget);
    await tester.drag(find.byType(TableView), const Offset(0, -3000));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('grid-header-First name')).hitTestable(),
      findsOneWidget,
    );
    expect(find.byKey(const Key('grid-cell-0-1')), findsNothing);
  });

  testWidgets('keeps the first column visible while scrolling right', (
    tester,
  ) async {
    await showGrid(tester);

    expect(find.byKey(const Key('grid-header-Last name')), findsOneWidget);
    await tester.drag(find.byType(TableView), const Offset(-1500, 0));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('grid-header-First name')).hitTestable(),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('grid-header-Last name')).hitTestable(),
      findsNothing,
    );
  });
}
