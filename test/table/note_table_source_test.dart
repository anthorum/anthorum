import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum/table/note_table_source.dart';
import 'package:anthorum/table/table_entry.dart';
import 'package:anthorum_core/table.dart';

import '../support/temp_dir.dart';
import '../support/typst_compile.dart';

const _source =
    'intro\n\n#table(columns: 2, [*Name*], [*Qty*], [apples], [3], [pears], [5])\n\nend';

const _mixedBoldSource = '''#table(
  columns: 2,
  [Name], [*Qty*],
  [*Ann*], [1],
  [Bob], [2],
)''';

AnthorumEditingController _controller(String source) =>
    AnthorumEditingController(
      source: source,
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
    );

// A `#table(...)` is a whole protected block (see editing_controller.dart:1931).
String _tableId(AnthorumEditingController controller) => controller
    .document
    .blocks
    .firstWhere(
      (block) =>
          block.isProtected &&
          block.originalSource.trimLeft().startsWith('#table('),
    )
    .id;

Future<(AnthorumEditingController, NoteTableSource, String)> _loadNoteTable(
  String text,
) async {
  final controller = _controller(text);
  final id = _tableId(controller);
  final source = NoteTableSource(
    controller: controller,
    blockId: id,
    notePath: 'notes/table.typ',
  );
  await source.load();
  return (controller, source, id);
}

void main() {
  test('saving one mixed-bold cell preserves the complete source', () async {
    final (controller, source, id) = await _loadNoteTable(_mixedBoldSource);
    addTearDown(controller.dispose);

    expect(
      await source.save(
        const TableChanges(
          edited: {
            1: ['Bob', '3'],
          },
        ),
      ),
      SaveResult.saved,
    );
    expect(
      controller.protectedSource(id),
      _mixedBoldSource.replaceFirst('[2]', '[3]'),
    );
  });

  test('editing a bold body cell keeps it bold', () async {
    final (controller, source, id) = await _loadNoteTable(_mixedBoldSource);
    addTearDown(controller.dispose);

    await source.save(
      const TableChanges(
        edited: {
          0: ['Anna', '1'],
        },
      ),
    );

    expect(
      controller.protectedSource(id),
      _mixedBoldSource.replaceFirst('[*Ann*]', '[*Anna*]'),
    );
  });

  test('adding a row leaves all existing source lines unchanged', () async {
    final (controller, source, id) = await _loadNoteTable(_mixedBoldSource);
    addTearDown(controller.dispose);

    await source.save(
      const TableChanges(
        added: [
          ['Cy', '5'],
        ],
      ),
    );

    expect(
      controller.protectedSource(id),
      _mixedBoldSource.replaceFirst(
        '  [Bob], [2],\n)',
        '  [Bob], [2],\n  [Cy], [5],\n)',
      ),
    );
  });

  test('deleting a row leaves the header and other row unchanged', () async {
    final (controller, source, id) = await _loadNoteTable(_mixedBoldSource);
    addTearDown(controller.dispose);

    await source.save(const TableChanges(deleted: {0}));

    expect(
      controller.protectedSource(id),
      _mixedBoldSource.replaceFirst('  [*Ann*], [1],\n', ''),
    );
  });

  test('renaming a header preserves each cell bold style', () async {
    final (controller, source, id) = await _loadNoteTable(_mixedBoldSource);
    addTearDown(controller.dispose);

    await source.save(
      const TableChanges(
        header: ['Person', 'Qty'],
        allRows: [
          ['Ann', '1'],
          ['Bob', '2'],
        ],
      ),
    );

    expect(
      controller.protectedSource(id),
      _mixedBoldSource.replaceFirst(
        '  [Name], [*Qty*],',
        '  [Person], [*Qty*],',
      ),
    );
  });

  test(
    'adding a column preserves old styles and gives new cells defaults',
    () async {
      final (controller, source, id) = await _loadNoteTable(_mixedBoldSource);
      addTearDown(controller.dispose);

      await source.save(
        const TableChanges(
          header: ['Name', 'Qty', 'Note'],
          allRows: [
            ['Ann', '1', ''],
            ['Bob', '2', ''],
          ],
        ),
      );

      expect(controller.protectedSource(id), '''#table(
  columns: 3,
  [Name], [*Qty*], [Note],
  [*Ann*], [1], [],
  [Bob], [2], [],
)''');
    },
  );

  test('deleting a column retains the remaining column style', () async {
    final (controller, source, id) = await _loadNoteTable(_mixedBoldSource);
    addTearDown(controller.dispose);

    await source.save(
      const TableChanges(
        header: ['Qty'],
        allRows: [
          ['1'],
          ['2'],
        ],
      ),
    );

    expect(controller.protectedSource(id), '''#table(
  columns: 1,
  [*Qty*],
  [1],
  [2],
)''');
  });

  test(
    'app-generated table remains byte-identical except edited cell',
    () async {
      const appSource = '''#table(
  columns: 2,
  [*Name*], [*Qty*],
  [Ann], [1],
  [Bob], [2],
)''';
      final (controller, source, id) = await _loadNoteTable(appSource);
      addTearDown(controller.dispose);

      await source.save(
        const TableChanges(
          edited: {
            1: ['Bob', '3'],
          },
        ),
      );

      expect(
        controller.protectedSource(id),
        appSource.replaceFirst('[2]', '[3]'),
      );
    },
  );

  testWidgets('note table source loads and saves table edits', (tester) async {
    final controller = _controller(_source);
    addTearDown(controller.dispose);
    final source = NoteTableSource(
      controller: controller,
      blockId: _tableId(controller),
      notePath: 'notes/groceries.typ',
    );

    final table = await source.load();
    expect(table.title, 'groceries');
    expect(table.columns.map((column) => column.name), ['Name', 'Qty']);
    expect(
      table.columns.every((column) => column.type == ColumnType.text),
      isTrue,
    );
    expect(table.rows, [
      ['apples', '3'],
      ['pears', '5'],
    ]);

    expect(
      await source.save(
        const TableChanges(
          edited: {
            1: ['pears', '7'],
          },
        ),
      ),
      SaveResult.saved,
    );
    final saved = controller.document.toSource();
    expect(saved, contains('[pears], [7]'));
    expect(saved, startsWith('intro'));
    expect(saved, endsWith('end'));
    await expectTypstCompiles(tester, saved);
  });

  for (final waits in [false, true]) {
    test('only the formatting taken away is written '
        '(${waits ? 'after another edit' : 'at once'})', () async {
      final (note, source, id) = await _loadNoteTable(
        _mixedBoldSource.replaceFirst('[*Ann*]', '[#strong[An]n]'),
      );
      final table = DatabaseController(source);
      addTearDown(table.dispose);
      await table.load();
      final other = waits ? table.commitRow(1, ['Bob', '3']) : null;
      expect(
        await table.commitRow(0, ['Ann', '1'], sourceColumn: 0),
        SaveResult.saved,
      );
      await other;
      expect(note.protectedSource(id), contains('[Ann], [1]'));
      expect(note.protectedSource(id), contains(waits ? '[3]' : '[2]'));
    });
  }

  test('an edit beside a formatted cell keeps the formatting', () async {
    final (note, source, id) = await _loadNoteTable(
      _mixedBoldSource.replaceFirst('[*Ann*]', '[#strong[An]n]'),
    );
    final table = DatabaseController(source);
    addTearDown(table.dispose);
    await table.load();
    expect(await table.commitRow(0, ['Ann', '7']), SaveResult.saved);
    expect(note.protectedSource(id), contains('[#strong[An]n], [7]'));
  });

  test('article notes are read-only', () async {
    final controller = _controller(_source);
    addTearDown(controller.dispose);
    final article = await NoteTableSource(
      controller: controller,
      blockId: _tableId(controller),
      notePath: 'articles/x.typ',
    ).load();
    expect(article.readOnly, isTrue);

    final unsupportedController = _controller('#table(stroke: none, [a])');
    addTearDown(unsupportedController.dispose);
    final unsupported = await NoteTableSource(
      controller: unsupportedController,
      blockId: _tableId(unsupportedController),
      notePath: 'notes/x.typ',
    ).load();
    expect(unsupported.readOnly, isFalse);
    expect(unsupported.notice, isNull);
  });

  test('detects source changes and does not offer a copy', () async {
    final controller = _controller(_source);
    addTearDown(controller.dispose);
    final source = NoteTableSource(
      controller: controller,
      blockId: _tableId(controller),
      notePath: 'notes/groceries.typ',
    );
    await source.load();
    controller.replaceProtected(
      _tableId(controller),
      '#table(columns: 2, [x], [y])',
    );
    expect(await source.save(const TableChanges()), SaveResult.changedOnDisk);
    expect(await source.saveCopy(const TableChanges()), isNull);
  });

  testWidgets('a second save from the same screen still saves', (tester) async {
    final controller = _controller(_source);
    addTearDown(controller.dispose);
    final source = NoteTableSource(
      controller: controller,
      blockId: _tableId(controller),
      notePath: 'notes/groceries.typ',
    );
    await source.load();
    expect(
      await source.save(
        const TableChanges(
          edited: {
            0: ['apples', '4'],
          },
        ),
      ),
      SaveResult.saved,
    );
    expect(
      await source.save(
        const TableChanges(
          edited: {
            1: ['pears', '9'],
          },
        ),
      ),
      SaveResult.saved,
    );
    final text = controller.document.toSource();
    expect(text, contains('[apples], [4]'));
    expect(text, contains('[pears], [9]'));
  });

  testWidgets('a record says Saved only once the page is written', (
    tester,
  ) async {
    final controller = _controller(_source);
    addTearDown(controller.dispose);
    var writes = false;
    await tester.pumpWidget(
      MaterialApp(
        home: TableHost(
          desktop: false,
          source: NoteTableSource(
            controller: controller,
            blockId: _tableId(controller),
            notePath: 'notes/groceries.typ',
            writePage: () async => writes,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('apples'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('property-edit')), '4');
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(find.textContaining('Saved 1 change'), findsNothing);
    expect(
      find.text('Could not save your page. Your edits are still here.'),
      findsOneWidget,
    );
    expect(controller.document.toSource(), contains('[apples], [4]'));
    expect(find.text('4'), findsOneWidget);

    writes = true;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Saved 1 change'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('a page table writes its page file at once', () async {
    final directory = await Directory.systemTemp.createTemp('table-page-');
    addTearDown(() => deleteTempDir(directory));
    final storage = LocalVaultStorage(directory);
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
      databaseForVault: (_) async => null,
      useForegroundService: false,
    );
    addTearDown(workspace.dispose);
    await workspace.openVault(
      VaultEntry(id: 'local', name: 'Local', path: directory.path),
      storage: storage,
    );
    workspace.note = 'notes/groceries.typ';
    workspace.edit(_source);
    expect(await writeOpenPage(workspace), isTrue);
    expect(await storage.readText('notes/groceries.typ'), contains('[apples]'));

    // The folder of the page takes no more writes.
    await Process.run('chmod', ['500', '${directory.path}/notes']);
    addTearDown(() => Process.run('chmod', ['700', '${directory.path}/notes']));
    workspace.edit('$_source more');
    expect(await writeOpenPage(workspace), isFalse);
    expect(workspace.dirty, isTrue);
  });
}
