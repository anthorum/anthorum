import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/table/create_table.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum/table/table_entry.dart';
import 'package:anthorum_ui/vault_storage.dart';

void main() {
  late Directory root;
  late LocalVaultStorage storage;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('table-entry-');
    storage = LocalVaultStorage(root);
    await Directory('${root.path}/assets').create();
    await File(
      'test/fixtures/students_fake.csv',
    ).copy('${root.path}/assets/students_fake.csv');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('formats a CSV chip with an optional row count', () {
    expect(
      csvChipLabel('students_fake.csv', 300),
      'students_fake.csv · 300 rows',
    );
    expect(csvChipLabel('students_fake.csv', 1), 'students_fake.csv · 1 row');
    expect(csvChipLabel('students_fake.csv', null), 'students_fake.csv');
  });

  test('counts CSV rows and returns null for an unparsable file', () async {
    expect(await csvRowCount(storage, 'assets/students_fake.csv'), 300);
    await storage.writeBytes('assets/unparsable.csv', [0x66, 0x6f, 0x80]);
    expect(await csvRowCount(storage, 'assets/unparsable.csv'), isNull);
  });

  testWidgets('opens a CSV attachment as a database only for CSV files', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                final opened = await openTableForAttachment(
                  context,
                  storage,
                  'assets/students_fake.csv',
                );
                expect(opened, isTrue);
              },
              child: const Text('Open CSV'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open CSV'));
    // Real file I/O only completes outside the fake-async zone.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(DatabaseScreen), findsOneWidget);
    expect(find.byKey(const Key('table-title')), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                final opened = await openTableForAttachment(
                  context,
                  storage,
                  'assets/a.pdf',
                );
                expect(opened, isFalse);
              },
              child: const Text('Open PDF'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open PDF'));
    await tester.pumpAndSettle();
    expect(find.byType(DatabaseScreen), findsNothing);
  });

  testWidgets('a newly created data table can receive its first row', (
    tester,
  ) async {
    final path = (await tester.runAsync(
      () => createDataTable(storage, 'New table', 2),
    ))!;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => openTableForAttachment(context, storage, path),
              child: const Text('Create table'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Create table'));
    // Real file I/O: wait for the table to load.
    for (
      var i = 0;
      i < 100 && find.byKey(const Key('database-new')).evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.byType(DatabaseScreen), findsOneWidget);
    expect(find.byKey(const Key('database-new')), findsOneWidget);
    await tester.tap(find.byKey(const Key('database-new')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('property-add')).first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('property-edit')), 'First');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    String? saved;
    for (var i = 0; i < 100 && !(saved ?? '').contains('First,'); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      saved = await tester.runAsync(() => storage.readText(path));
    }
    expect(saved, contains('First,'));
  });
}
