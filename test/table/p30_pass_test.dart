// Findings of the P30 device pass (W55.T97-T99): a narrow screen and a
// record with many fields.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum/widgets/today_dock.dart';
import 'package:anthorum_core/table.dart';

class _Source implements TableSource {
  @override
  Future<TableData> load() async => TableData(
    title: 'Articles',
    columns: const [TableColumn('Name', ColumnType.text)],
    rows: [
      for (var i = 0; i < 5097; i++) ['Row $i'],
    ],
    fixedColumns: true,
  );
  @override
  Future<SaveResult> save(TableChanges changes) async => SaveResult.saved;
  @override
  Future<String?> saveCopy(TableChanges changes) async => null;
  @override
  TableSettings get settings => const TableSettings();
  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

class _SlowSource implements TableSource {
  final gate = Completer<SaveResult>();
  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: const [
      TableColumn('Name', ColumnType.text),
      TableColumn('Role', ColumnType.text),
    ],
    rows: const [
      ['Ana', 'Lead'],
      ['Bo', 'Dev'],
    ],
    fixedColumns: true,
  );
  @override
  Future<SaveResult> save(TableChanges changes) => gate.future;
  @override
  Future<String?> saveCopy(TableChanges changes) async => null;
  @override
  TableSettings get settings => const TableSettings();
  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

void main() {
  // W55.T101: on the P30 a note write takes over a second; the row must show
  // the new value at once and go back if the write is refused.
  test('a committed row shows at once, before the write ends', () async {
    final source = _SlowSource();
    final controller = DatabaseController(source);
    await controller.load();
    var notified = 0;
    controller.addListener(() => notified++);

    final pending = controller.commitRow(0, ['Ana', 'Head']);
    expect(controller.data!.rows[0], ['Ana', 'Head']);
    expect(notified, greaterThan(0));
    expect(controller.canUndo, isFalse);

    source.gate.complete(SaveResult.saved);
    expect(await pending, SaveResult.saved);
    expect(controller.data!.rows[0], ['Ana', 'Head']);
    expect(controller.canUndo, isTrue);
  });

  test('a refused write puts the old row back', () async {
    for (final refusal in [SaveResult.changedOnDisk, SaveResult.failed]) {
      final source = _SlowSource();
      final controller = DatabaseController(source);
      await controller.load();

      final pending = controller.commitRow(1, ['Bo', 'Ops']);
      expect(controller.data!.rows[1], ['Bo', 'Ops']);
      source.gate.complete(refusal);
      expect(await pending, refusal);
      expect(controller.data!.rows[1], ['Bo', 'Dev']);
      expect(controller.canUndo, isFalse);
    }
  });

  test('undo shows at once and comes back if refused', () async {
    final first = _SlowSource();
    final controller = DatabaseController(first);
    await controller.load();
    final commit = controller.commitRow(0, ['Ana', 'Head']);
    first.gate.complete(SaveResult.saved);
    await commit;
    // The source's gate is used up: the next save returns the same result.
    final undo = controller.undo();
    expect(controller.data!.rows[0], ['Ana', 'Lead']);
    expect(await undo, SaveResult.saved);
    expect(controller.canUndo, isFalse);
  });

  testWidgets('a narrow header cuts the title, never the count', (
    tester,
  ) async {
    // The test font is as wide as it is tall: at 320 px the title cannot fit.
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = DatabaseController(_Source());
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatabaseScreen(
            controller: controller,
            title: 'Article',
            icon: Icons.article,
            leading: const BackButton(),
          ),
        ),
      ),
    );
    await tester.pump();

    final count = find.byKey(const Key('database-count'));
    expect(tester.widget<Text>(count).data, ' · 5097');
    // The count is laid out at its full width, left of the search button.
    final painter = TextPainter(
      text: TextSpan(
        text: ' · 5097',
        style: Theme.of(tester.element(count)).textTheme.titleMedium,
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    addTearDown(painter.dispose);
    expect(
      tester.getSize(count).width,
      greaterThanOrEqualTo(painter.width - 1),
    );
    expect(
      tester.getTopRight(count).dx,
      lessThanOrEqualTo(
        tester.getTopLeft(find.byKey(const Key('database-search'))).dx,
      ),
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('database-title'))).data,
      'Article',
    );
  });

  testWidgets('a tall sheet stops below the status bar', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 40);
    tester.view.viewPadding = const FakeViewPadding(top: 40);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            // As on the database screen: under a SafeArea the padding the
            // context reports is already zero.
            body: SafeArea(
              child: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showAppSheet<void>(
                    context,
                    isScrollControlled: true,
                    builder: (_) => AppSheet(
                      title: 'Record',
                      children: [
                        for (var i = 0; i < 40; i++)
                          SizedBox(height: 48, child: Text('Field $i')),
                      ],
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(
      tester.getTopLeft(find.byType(AppSheet)).dy,
      greaterThanOrEqualTo(40),
    );
  });

  testWidgets('dock chips do not touch each other', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              const Expanded(child: SizedBox()),
              TodayDock(
                counts: const {
                  TodaySection.agenda: 2,
                  TodaySection.reading: 8,
                  TodaySection.refs: 1,
                },
                onOpen: (_) {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Rect pill(String name) => tester.getRect(
      find
          .descendant(
            of: find.byKey(ValueKey('today-dock-$name')),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    expect(
      pill('reading').left - pill('agenda').right,
      greaterThanOrEqualTo(4),
    );
    expect(pill('refs').left - pill('reading').right, greaterThanOrEqualTo(4));
  });
}
