// frame: w64_db_menu_diagram
// frame: w64_db_diagram_sheet
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/database_controller.dart';
import 'package:anthorum/table/database_screen.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

class _People implements TableSource {
  _People([this.many = 0]);
  final int many;
  @override
  Future<TableData> load() async => many > 0
      ? TableData(
          title: 'People',
          columns: const [
            TableColumn(
              'title',
              ColumnType.text,
              label: 'Name',
              readOnly: true,
            ),
          ],
          rows: [
            for (var i = 0; i < many; i++) ['P$i'],
          ],
          rowPaths: [for (var i = 0; i < many; i++) 'notes/p$i.typ'],
          fixedColumns: true,
        )
      : const TableData(
          title: 'People',
          columns: [
            TableColumn(
              'title',
              ColumnType.text,
              label: 'Name',
              readOnly: true,
            ),
          ],
          rows: [
            ['Lord Byron'],
            ['Ada Lovelace'],
          ],
          rowPaths: ['notes/byron.typ', 'notes/ada.typ'],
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

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('db-diagram');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  const byron = NoteRef(
    id: 'byron',
    path: 'notes/byron.typ',
    title: 'Lord Byron',
    kind: 'person',
    outgoingLinks: [],
  );
  const ada = NoteRef(
    id: 'ada',
    path: 'notes/ada.typ',
    title: 'Ada Lovelace',
    kind: 'person',
    outgoingLinks: ['byron'],
    properties: {'parents': '[[byron|Lord Byron]]'},
  );
  final index = VaultIndex(
    notesByPath: {
      byron.path: byron,
      ada.path: ada,
      for (var i = 0; i < 305; i++)
        'notes/p$i.typ': NoteRef(
          id: 'p$i',
          path: 'notes/p$i.typ',
          title: 'P$i',
          kind: 'person',
          outgoingLinks: const [],
        ),
    },
    backlinksByTarget: const {},
  );

  Future<List<Board>> choose(
    WidgetTester tester,
    String option, {
    String? entityId,
    int many = 0,
  }) async {
    final opened = <Board>[];
    final controller = DatabaseController(_People(many));
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatabaseScreen(
            controller: controller,
            title: 'People',
            kind: 'person',
            icon: Icons.people,
            diagram: DatabaseDiagram(
              storage: storage,
              index: index,
              ontology: Ontology.core,
              entityId: entityId,
              onOpenBoard: (context, board) => opened.add(board),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('database-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Diagram'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining(option));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create board'));
    await tester.pumpAndSettle();
    // The save is real file IO: let it and its continuations run.
    for (var i = 0; i < 20 || (i < 300 && opened.isEmpty); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    return opened;
  }

  Future<List<Board>> written(WidgetTester tester) async =>
      (await tester.runAsync(() async {
        final d = Directory('${dir.path}/boards');
        if (!d.existsSync()) return <Board>[];
        return [
          for (final f in d.listSync().whereType<File>())
            parseBoard(f.readAsStringSync()),
        ];
      }))!;

  testWidgets('Schema writes a board of record cards and opens it', (
    tester,
  ) async {
    final opened = await choose(tester, 'Schema', entityId: 'proj');
    final boards = await written(tester);
    expect(boards, hasLength(1));
    expect(boards.single.cards, isNotEmpty);
    expect(boards.single.cards.every((c) => c.type == 'record'), isTrue);
    expect(boards.single.scopeEntity, 'proj');
    expect(opened.single.id, boards.single.id);
  });

  testWidgets('These rows draws one card per row and never overwrites', (
    tester,
  ) async {
    final opened = await choose(tester, 'These rows');
    final boards = await written(tester);
    expect(boards.single.cards.map((c) => c.id).toSet(), {'byron', 'ada'});
    expect(opened, hasLength(1));
    // A second run adds a second board.
    await choose(tester, 'These rows');
    expect(await written(tester), hasLength(2));
  });

  testWidgets(
    'These rows draws at most kDiagramMaxRows cards and says so (W64.38h)',
    (tester) async {
      await choose(tester, 'These rows', many: 305);
      final boards = await written(tester);
      expect(boards.single.cards, hasLength(kDiagramMaxRows));
      expect(
        find.textContaining('first $kDiagramMaxRows of 305'),
        findsOneWidget,
      );
    },
  );
}
