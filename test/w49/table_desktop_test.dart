import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/table/table_entry.dart';
import 'package:anthorum/table/database_screen.dart';
import 'package:anthorum/vault_storage.dart';
import 'package:anthorum_core/table.dart';

Future<void> _open(
  WidgetTester tester,
  Future<void> Function(BuildContext) open,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => open(context),
            child: const Text('Go'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Go'));
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 300)),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('table-desktop-');
    await Directory('${root.path}/assets').create();
    await File('${root.path}/assets/s.csv').writeAsString('a,b\n1,2\n');
  });
  tearDown(() => root.delete(recursive: true));

  for (final desktop in [true, false]) {
    testWidgets('CSV opens in the expected layout ($desktop)', (tester) async {
      final storage = LocalVaultStorage(root);
      await _open(
        tester,
        (c) => openTableForAttachment(
          c,
          storage,
          'assets/s.csv',
          desktop: desktop,
        ),
      );
      expect(find.byType(DatabaseScreen), findsOneWidget);
      expect(
        tester
            .widget<DatabaseScreen>(find.byType(DatabaseScreen))
            .initialLayout,
        ViewLayout
            .table, // W66.B3: phones open note tables and CSV as a table too
      );
    });

    testWidgets('note table opens in the expected layout ($desktop)', (
      tester,
    ) async {
      final controller = AnthorumEditingController(
        source: '#table(columns: 2, [*Name*], [*Qty*], [apples], [3])',
        onSourceChanged: (_) {},
        onError: (_) {},
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      final id = controller.document.blocks.firstWhere((b) => b.isProtected).id;
      await _open(
        tester,
        (c) =>
            openNoteTable(c, controller, id, 'notes/n.typ', desktop: desktop),
      );
      expect(find.byType(DatabaseScreen), findsOneWidget);
      expect(
        tester
            .widget<DatabaseScreen>(find.byType(DatabaseScreen))
            .initialLayout,
        ViewLayout
            .table, // W66.B3: phones open note tables and CSV as a table too
      );
    });
  }
}
