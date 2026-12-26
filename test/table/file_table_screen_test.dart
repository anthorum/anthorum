import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_core/table.dart';

import '../support/fake_table_source.dart';

class _NoticeSource extends FakeTableSource {
  _NoticeSource(this.notice);
  final String? notice;

  @override
  Future<TableData> load() async => TableData(
    title: 'x',
    columns: [const TableColumn('A', ColumnType.text)],
    rows: [
      <String>['1'],
    ],
    readOnly: true,
    notice: notice,
  );
}

void main() {
  late FakeTableSource source;
  late DatabaseController controller;

  Future<void> show(
    WidgetTester tester, {
    FakeTableSource? use,
    DatabaseView? view,
  }) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    source = use ?? FakeTableSource();
    controller = DatabaseController(source);
    addTearDown(controller.dispose);
    await tester.runAsync(controller.load);
    if (view != null) controller.setView(view);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatabaseScreen(
            controller: controller,
            title: 'students_fake',
            icon: Icons.table_chart,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final cards = find.byWidgetPredicate(
    (w) =>
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('record-card-'),
  );

  Finder sheetText(String text) =>
      find.descendant(of: find.byType(BottomSheet), matching: find.text(text));

  void closeSheet(WidgetTester tester) =>
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();

  Future<void> openColumn(WidgetTester tester, String name) async {
    await tester.tap(find.byKey(const Key('database-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Columns…'));
    await tester.pumpAndSettle();
    await tester.tap(sheetText(name));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the title with its count and builds cards lazily', (
    tester,
  ) async {
    await show(tester);
    // Title and count are two texts since W55.T97 (the count is never cut).
    expect(
      tester.widget<Text>(find.byKey(const Key('database-title'))).data,
      'students_fake',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('database-count'))).data,
      ' · 300',
    );
    final first = find.byKey(const Key('record-card-0'));
    expect(
      find.descendant(of: first, matching: find.text('Tiago')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: first,
        matching: find.textContaining('Oliveira Conceição'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('record-card-299')), findsNothing);
  });

  testWidgets('search matches words across rows and shows an empty state', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(find.byKey(const Key('database-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'lopes fernandes');
    await tester.pumpAndSettle();
    // Row 262 'Ana Lopes Fernandes' matches both words too.
    expect(cards, findsNWidgets(3));
    for (final row in [3, 12, 262]) {
      expect(find.byKey(Key('record-card-$row')), findsOneWidget);
    }
    expect(find.byKey(const Key('record-card-0')), findsNothing);
    await tester.enterText(find.byType(TextField), 'zzzz');
    await tester.pumpAndSettle();
    expect(find.text('No records'), findsOneWidget);
  });

  testWidgets('a status filter keeps only the matching rows', (tester) async {
    await show(
      tester,
      view: const DatabaseView(
        id: 'active',
        name: 'Active',
        filter: FilterCondition('Status', FilterOp.equals, 'Active'),
      ),
    );
    expect(controller.rows, hasLength(126));
    expect(controller.data!.rows, hasLength(300));
  });

  testWidgets('sorts average grade descending and ties keep file order', (
    tester,
  ) async {
    await show(
      tester,
      view: const DatabaseView(
        id: 'grade',
        name: 'Grade',
        sort: [SortKey('Average grade', ascending: false)],
      ),
    );
    // Rows 80, 134, 136 tie at 19.5.
    expect(controller.rows.take(3), [80, 134, 136]);
    expect(tester.widget(cards.first).key, const Key('record-card-80'));
  });

  testWidgets('long notes do not overflow a card', (tester) async {
    await show(tester);
    await tester.tap(find.byKey(const Key('database-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '20269888');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('record-card-7')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the peek opens with all 15 fields', (tester) async {
    await show(tester);
    await tester.tap(find.byKey(const Key('record-card-0')));
    await tester.pumpAndSettle();
    final scrollable = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(Scrollable),
    );
    final data = await source.load();
    expect(data.columns, hasLength(15));
    for (final column in data.columns.skip(1)) {
      await tester.scrollUntilVisible(
        sheetText(column.name),
        200,
        scrollable: scrollable.first,
      );
      expect(sheetText(column.name), findsOneWidget, reason: column.name);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('adding a row saves all 15 cells', (tester) async {
    await show(tester);
    await tester.tap(find.byKey(const Key('database-new')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('property-add')).first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('property-edit')), 'Ada');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    closeSheet(tester);
    await tester.pumpAndSettle();
    expect(source.saveCalls, hasLength(1));
    expect(source.saveCalls.single.added, [
      ['Ada', '', '', '', '', '', '', '', '', '', '', '', '', '', ''],
    ]);
    expect(source.saveCalls.single.edited, isEmpty);
    expect(source.saveCalls.single.deleted, isEmpty);
  });

  testWidgets('renaming a column writes the header and keeps every row', (
    tester,
  ) async {
    await show(tester);
    final data = await source.load();
    await openColumn(tester, 'First name');
    await tester.tap(find.text('Rename column'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Given name',
    );
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    expect(source.saveCalls, hasLength(1));
    final changes = source.saveCalls.single;
    expect(changes.header, [
      'Given name',
      ...data.columns.skip(1).map((column) => column.name),
    ]);
    expect(changes.allRows, data.rows);
  });

  testWidgets('changing a column type saves settings', (tester) async {
    await show(tester);
    await openColumn(tester, 'First name');
    await tester.tap(find.text('Change type'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Text').last);
    await tester.pumpAndSettle();
    expect(source.saveSettingsCalls, isNotEmpty);
    expect(source.saveSettingsCalls.last.types['First name'], ColumnType.text);
  });

  testWidgets('shows the read-only notice below the toolbar', (tester) async {
    await show(tester, use: _NoticeSource('Not UTF-8: opened read-only'));
    final notice = find.text('Not UTF-8: opened read-only');
    expect(notice, findsOneWidget);
    expect(
      tester.getTopLeft(notice).dy,
      greaterThan(
        tester.getBottomLeft(find.byKey(const Key('database-title'))).dy,
      ),
    );
  });

  testWidgets('shows no notice when none is provided', (tester) async {
    await show(tester, use: _NoticeSource(null));
    expect(find.textContaining('read-only'), findsNothing);
  });
}
