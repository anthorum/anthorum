import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum/table/table_entry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum_core/table.dart';
import '../support/choose_layout.dart';

void main() {
  late Directory root;
  late LocalVaultStorage storage;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('table-e2e-');
    storage = LocalVaultStorage(root);
    await Directory('${root.path}/assets').create();
    await File(
      'test/fixtures/students_fake.csv',
    ).copy('${root.path}/assets/students_fake.csv');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  testWidgets('saves a row edit to the real CSV', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final original = await tester.runAsync(
      () => File('test/fixtures/students_fake.csv').readAsString(),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => openTableForAttachment(
                context,
                storage,
                'assets/students_fake.csv',
                desktop: false,
              ),
              child: const Text('Open CSV'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open CSV'));
    await tester.pump();
    for (var i = 0; i < 100 && find.text('Tiago').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(find.byType(DatabaseScreen), findsOneWidget);
    // W66.B3: phones open CSV as a table now; this test edits through a card.
    await tester.pumpAndSettle();
    await chooseLayout(tester, 'Cards');

    await tester.tap(find.byKey(const Key('record-card-0')));
    await tester.pumpAndSettle();
    final active = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.text('Active'),
    );
    await tester.scrollUntilVisible(
      active,
      200,
      scrollable: find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(active);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Suspended').last);
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    // Wait for the write itself, not just the list reappearing.
    String? saved;
    for (var i = 0; i < 100 && (saved == null || saved == original); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      saved = await tester.runAsync(
        () => File('${root.path}/assets/students_fake.csv').readAsString(),
      );
    }
    await tester.pumpAndSettle();
    expect(find.byType(DatabaseScreen), findsOneWidget);
    final before = CsvDocument.parse(original!);
    final after = CsvDocument.parse(saved!);
    expect(after.header, before.header);
    expect(after.rows.skip(1), before.rows.skip(1));
    final expectedRow = List<String>.of(before.rows[0]);
    expectedRow[before.header.indexOf('Status')] = 'Suspended';
    expect(after.rows[0], expectedRow);
    const rowOne = '\nTiago,Oliveira Santos,20243557,';
    expect(original, contains(rowOne));
    expect(saved, contains(rowOne));
    expect(
      saved.substring(saved.indexOf(rowOne)),
      original.substring(original.indexOf(rowOne)),
    );
    expect(tester.takeException(), isNull);
  });
}
