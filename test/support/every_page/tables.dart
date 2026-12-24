// Pages behind a table's or the Library's own menu.
import 'dart:async';
import 'dart:io';

import 'package:anthorum/table/add_field_dialog.dart';
import 'package:anthorum/table/database_controller.dart';
import 'package:anthorum/table/database_screen.dart';
import 'package:anthorum/widgets/screenshot_strip.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum/widgets/whiteboard_pictures.dart';
import 'package:anthorum/widgets/whiteboard_shapes.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart';
import 'package:material_ui/material_ui.dart';

import 'every_page.dart';

final Map<String, OpenPage> tablePages = {
  'BoardShapeSheet': (context) => openSheet(context, const BoardShapeSheet()),
  'PictureCropSheet': (context) => openSheet(
    context,
    const PictureCropSheet(shown: Rect.fromLTRB(0.1, 0, 0.9, 1)),
  ),
  'BoardsTab': (context) => openPage(
    context,
    Scaffold(
      appBar: AppBar(title: const Text('Boards')),
      body: BoardsTab(storage: _storage(), index: _index),
    ),
  ),
  'ScreenshotStrip': (context) => openPage(
    context,
    Scaffold(
      appBar: AppBar(title: const Text('A day with a screenshot')),
      body: ScreenshotStrip(
        index: _index,
        day: '2026-12-15',
        onOpenPath: (_) {},
      ),
    ),
  ),
  '_AddFieldDialog': (context) async =>
      unawaited(showAddFieldDialog(context, kind: 'person', onAdd: _added)),
  // Opened as a person does it: More > Diagram.
  '_DiagramSheet': (context) async {
    final controller = DatabaseController(_People());
    await controller.load();
    if (!context.mounted) return;
    final table = GlobalKey();
    await openPage(
      context,
      Scaffold(
        body: DatabaseScreen(
          key: table,
          controller: controller,
          title: 'People',
          kind: 'person',
          icon: Icons.people,
          onAddField: _added,
          diagram: DatabaseDiagram(
            storage: _storage(),
            index: _index,
            ontology: Ontology.core,
            onOpenBoard: (_, _) {},
          ),
        ),
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      void visit(Element element) {
        if (element.widget case final PopupMenuButton<String> more
            when more.key == const Key('database-more')) {
          more.onSelected!('diagram');
        } else {
          element.visitChildren(visit);
        }
      }

      (table.currentContext! as Element).visitChildren(visit);
    });
  },
};

VaultStorage _storage() =>
    LocalVaultStorage(Directory.systemTemp.createTempSync('every_page_'));

const _index = VaultIndex(
  notesByPath: {
    'screenshots/2026/12/seeds.typ': NoteRef(
      id: 'seeds',
      path: 'screenshots/2026/12/seeds.typ',
      title: 'Seed list',
      kind: 'screenshot',
      date: '2026-12-15',
      outgoingLinks: [],
    ),
  },
  backlinksByTarget: {},
);

Future<AddFieldStatus> _added({
  required String key,
  required String type,
  String? label,
  List<String> options = const [],
  bool multiple = false,
  String? range,
}) async => AddFieldStatus.added;

class _People implements TableSource {
  @override
  Future<TableData> load() async => const TableData(
    title: 'People',
    columns: [TableColumn('Name', ColumnType.text)],
    rows: [],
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
