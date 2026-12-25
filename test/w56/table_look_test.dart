import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/table_grid.dart';
import 'package:anthorum/widgets/ds/ds.dart';
import 'package:anthorum_core/table.dart';

void main() {
  const data = TableData(
    title: 'People',
    columns: [
      TableColumn('Name', ColumnType.text),
      TableColumn('Role', ColumnType.select, options: ['Engineer']),
      TableColumn('Created', ColumnType.date, readOnly: true, managed: true),
      TableColumn('Notes', ColumnType.text, readOnly: true),
    ],
    rows: [
      ['Ana', 'Engineer', '2026-02-02', 'n'],
      ['Bo', 'Engineer', '2026-03-03', 'm'],
    ],
  );

  Future<void> showGrid(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Scaffold(
          body: TableGrid(data: data, order: const [0, 1]),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder header(String name) => find.byKey(Key('grid-header-$name'));
  final cell = find.byKey(const Key('grid-cell-0-1'));

  BoxDecoration decoration(WidgetTester tester, Finder target) {
    final ancestor = find.ancestor(
      of: target,
      matching: find.byType(DecoratedBox),
    );
    expect(ancestor, findsWidgets);
    final value = tester.widget<DecoratedBox>(ancestor.first).decoration;
    expect(value, isA<BoxDecoration>());
    return value as BoxDecoration;
  }

  testWidgets('header has a filled background', (tester) async {
    await showGrid(tester);
    final role = header('Role');
    final scheme = Theme.of(tester.element(role)).colorScheme;
    expect(decoration(tester, role).color, scheme.surfaceContainerHigh);
  });

  testWidgets('header title uses a small regular grey label', (tester) async {
    await showGrid(tester);
    final title = find.descendant(
      of: header('Role'),
      matching: find.text('Role'),
    );
    final theme = Theme.of(tester.element(title));
    final style = tester.widget<Text>(title).style!;
    expect(style.fontSize, theme.textTheme.labelMedium!.fontSize);
    expect(style.color, theme.colorScheme.onSurfaceVariant);
    expect(style.fontWeight, isNot(FontWeight.bold));
  });

  for (final target in ['header', 'cell']) {
    testWidgets('$target has right and bottom borders', (tester) async {
      await showGrid(tester);
      final finder = target == 'header' ? header('Role') : cell;
      final scheme = Theme.of(tester.element(finder)).colorScheme;
      final border = decoration(tester, finder).border;
      expect(border, isA<Border>());
      final sides = border as Border;
      expect(sides.right.style, BorderStyle.solid);
      expect(sides.right.color, scheme.outlineVariant);
      expect(sides.bottom.style, BorderStyle.solid);
      expect(sides.bottom.color, scheme.outlineVariant);
    });
  }

  testWidgets('only machine-owned columns show a lock', (tester) async {
    await showGrid(tester);
    Finder icon(String name, IconData icon) =>
        find.descendant(of: header(name), matching: find.byIcon(icon));

    expect(icon('Created', Icons.lock), findsOneWidget);
    expect(icon('Created', Icons.event), findsNothing);
    expect(icon('Notes', Icons.short_text), findsOneWidget);
    expect(icon('Notes', Icons.lock), findsNothing);
    expect(icon('Role', Icons.arrow_drop_down_circle), findsOneWidget);
  });

  testWidgets('data cell has no fill', (tester) async {
    await showGrid(tester);
    expect(decoration(tester, cell).color, isNull);
  });
}
