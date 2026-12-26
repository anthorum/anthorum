import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/table/table_entry.dart';
import 'package:anthorum_ui/table/database_screen.dart';

const _source =
    '#table(columns: 2, [*Name*], [*Qty*], [apples], [3])\n\n'
    'see #tylog.ref-note("x")[X] here';

AnthorumEditingController _controller([String source = _source]) =>
    AnthorumEditingController(
      source: source,
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
    );

Future<bool?> _tap(
  WidgetTester tester,
  AnthorumEditingController controller,
  String id,
) async {
  bool? opened;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => opened = await openNoteTable(
              context,
              controller,
              id,
              'notes/n.typ',
            ),
            child: const Text('Tap'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Tap'));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
  return opened;
}

void main() {
  testWidgets('a note table opens the database screen', (tester) async {
    final controller = _controller();
    addTearDown(controller.dispose);
    final id = controller.document.blocks
        .firstWhere(
          (b) =>
              b.isProtected &&
              b.originalSource.trimLeft().startsWith('#table('),
        )
        .id;

    expect(await _tap(tester, controller, id), isTrue);
    expect(find.byType(DatabaseScreen), findsOneWidget);
    expect(find.byKey(const Key('table-title')), findsNothing);
  });

  testWidgets('a reference atom does not open a table', (tester) async {
    final controller = _controller();
    addTearDown(controller.dispose);
    final id = controller.document.blocks
        .expand((b) => b.parts)
        .firstWhere(
          (p) => p.isAtom && (p.source?.startsWith('#tylog.ref-note') ?? false),
        )
        .id!;

    expect(await _tap(tester, controller, id), isFalse);
    expect(find.byType(DatabaseScreen), findsNothing);
  });

  for (final (name, source) in <(String, String)>[
    (
      'a header, rich cell and footer',
      '#table(columns: 2, table.header([*Name*], [*Qty*]), [apples], '
          '[#strong[3]], table.footer([Total], [3]))',
    ),
    ('a table without columns', '#table(stroke: none, [a])'),
    (
      'a table with a colspan',
      '#table(columns: 2, [a], [b], table.cell(colspan: 2)[wide])',
    ),
    ('a table after a list marker', '- #table(columns: 1, [a], [b])'),
  ]) {
    testWidgets('$name opens the database screen', (tester) async {
      final controller = _controller(source);
      addTearDown(controller.dispose);
      final id = controller.document.blocks
          .firstWhere(
            (b) => b.isProtected && b.originalSource.contains('#table('),
          )
          .id;

      expect(await _tap(tester, controller, id), isTrue);
      expect(find.byType(DatabaseScreen), findsOneWidget);
    });
  }

  testWidgets('a table the model refuses does not open', (tester) async {
    final controller = _controller('#table(columns: 2, ..rows)');
    addTearDown(controller.dispose);
    final id = controller.document.blocks.firstWhere((b) => b.isProtected).id;

    expect(await _tap(tester, controller, id), isFalse);
    expect(find.byType(DatabaseScreen), findsNothing);
  });
}
