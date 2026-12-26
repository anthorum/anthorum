import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/database_view_store.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

final _now = DateTime(2026, 3, 30);

class _Source implements TableSource {
  _Source(this.data);
  final TableData data;

  @override
  Future<TableData> load() async => data;
  @override
  Future<SaveResult> save(TableChanges changes) async => SaveResult.saved;
  @override
  Future<String?> saveCopy(TableChanges changes) async => null;
  @override
  TableSettings get settings => const TableSettings();
  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

class _MemStorage extends Fake implements VaultStorage {
  final files = <String, String>{};
  @override
  Future<bool> exists(String path) async => files.containsKey(path);
  @override
  Future<String> readText(String path) async => files[path]!;
  @override
  Future<void> createDirectory(String path) async {}
  @override
  Future<void> writeText(String path, String value) async =>
      files[path] = value;
}

TableData _people() => TableData(
  title: 'People',
  columns: const [
    TableColumn('title', ColumnType.text, label: 'Name', readOnly: true),
    TableColumn(
      'role',
      ColumnType.select,
      label: 'Role',
      options: ['Engineer', 'Editor in chief', 'Designer'],
    ),
    TableColumn('organization', ColumnType.text, label: 'Organization'),
    TableColumn('email', ColumnType.email, label: 'Email'),
    TableColumn('part_of', ColumnType.text, label: 'Part of'),
  ],
  rows: const [
    [
      'Mara Voss',
      'Engineer',
      'Northwind Labs',
      'mara.voss@example.org',
      'Platform team',
    ],
    [
      'Dr. Alexandra Wojciechowska-Lindqvist',
      'Editor in chief',
      'Harbor Press',
      'a.wojciechowska-lindqvist@example.net',
      '',
    ],
    ['Teo Brandt', 'Designer', '', '', 'Platform team'],
    ['Ines Okafor', '', 'Northwind Labs', 'ines@example.org', ''],
  ],
  rowPaths: const [
    'notes/mara.typ',
    'notes/alexandra.typ',
    'notes/teo.typ',
    'notes/ines.typ',
  ],
  rowModified: [DateTime(2026, 3, 29).millisecondsSinceEpoch, null, null, null],
  fixedColumns: true,
);

TableData _papers() => TableData(
  title: 'Papers',
  columns: const [
    TableColumn('title', ColumnType.text, label: 'Title', readOnly: true),
    TableColumn('citekey', ColumnType.text, label: 'Citekey', readOnly: true),
    TableColumn('year', ColumnType.number, label: 'Year'),
    TableColumn('authors', ColumnType.text, label: 'Authors'),
    TableColumn('doi', ColumnType.url, label: 'DOI', readOnly: true),
    TableColumn(
      'status',
      ColumnType.select,
      label: 'Status',
      options: ['To read', 'Read', 'Reading'],
    ),
  ],
  rows: const [
    [
      'Sparse retrieval revisited',
      'voss2024sparse',
      '2024',
      'Mara Voss, Teo Brandt, Ines Okafor and four more authors',
      '10.5555/example.0001',
      'Read',
    ],
    [
      'A very long title about indexing plain text notes without a database',
      'park2023plain',
      '2023',
      'Jun Park',
      '10.5555/example.0002',
      'To read',
    ],
    [
      'Links as first-class data',
      'okafor2025links',
      '2025',
      'Ines Okafor, Jun Park',
      '',
      'Reading',
    ],
  ],
  rowPaths: const ['papers/voss.typ', 'papers/park.typ', 'papers/okafor.typ'],
  rowModified: [DateTime(2026, 3, 29).millisecondsSinceEpoch, null, null],
  fixedColumns: true,
);

TableData _storage() => TableData(
  title: 'Storage',
  columns: const [
    TableColumn('title', ColumnType.text, label: 'Name', readOnly: true),
    TableColumn('location', ColumnType.text, label: 'Location'),
    TableColumn(
      'type',
      ColumnType.select,
      label: 'Type',
      options: ['Fridge', 'Freezer', 'Shelf'],
    ),
    TableColumn('setpoint', ColumnType.text, label: 'Setpoint'),
  ],
  rows: const [
    ['Reagent fridge A', 'Cold room 2', 'Fridge', '4 C'],
    ['Sample freezer B', 'Cold room 2', 'Freezer', '-20 C'],
    ['Shelf unit C', 'Prep lab', 'Shelf', 'Ambient'],
  ],
  rowPaths: const [
    'storage/fridge.typ',
    'storage/freezer.typ',
    'storage/shelf.typ',
  ],
  lockedRows: const {0: 'pack', 1: 'pack', 2: 'pack'},
  notice:
      'Installed pack: Lab storage. These rows are read-only; the pack updates them.',
  fixedColumns: true,
);

void main() {
  final frames =
      (jsonDecode(File('design/screens.json').readAsStringSync())
              as Map)['frames']
          as Map;
  for (final frame in [
    'db_people_cards',
    'db_papers_cards',
    'db_locked_rows',
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets('$frame ${brightness.name}', (tester) async {
        final spec =
            (jsonDecode(
                      File(
                        'design/figcraft/specs/${frame}_${brightness.name}.json',
                      ).readAsStringSync(),
                    )
                    as Map)
                .cast<String, Object?>();
        tester.view.physicalSize = spec['size'] == 'desktop'
            ? const Size(1280, 800)
            : const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final data = switch (frame) {
          'db_people_cards' => _people(),
          'db_papers_cards' => _papers(),
          _ => _storage(),
        };
        final controller = DatabaseController(_Source(data), clock: () => _now);
        await controller.load();
        addTearDown(controller.dispose);
        final store = frame == 'db_papers_cards'
            ? DatabaseViewStore(_MemStorage(), 'papers')
            : null;
        if (store != null) {
          await store.load();
          await store.save(
            const DatabaseViews([
              DatabaseView(id: 'all', name: 'All'),
              DatabaseView(
                id: 'to_read',
                name: 'To read',
                filter: FilterCondition('status', FilterOp.equals, 'To read'),
              ),
              DatabaseView(
                id: 'read',
                name: 'Read',
                filter: FilterCondition('status', FilterOp.equals, 'Read'),
              ),
              DatabaseView(
                id: 'year_2024',
                name: '2024',
                filter: FilterCondition('year', FilterOp.equals, '2024'),
              ),
            ]),
          );
        }
        await tester.pumpWidget(
          MaterialApp(
            theme: anthorumTheme(brightness),
            home: Scaffold(
              body: SafeArea(
                child: DatabaseScreen(
                  controller: controller,
                  store: store,
                  title: data.title,
                  kind: frame == 'db_people_cards' ? 'person' : '',
                  icon: frame == 'db_people_cards'
                      ? Icons.people
                      : frame == 'db_papers_cards'
                      ? Icons.article
                      : Icons.inventory_2,
                  initialLayout: ViewLayout.cards,
                  onNew: () {},
                  onOpenPath: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final drift =
            ((frames[frame] as Map)['knownDrift'] as List? ?? const [])
                .cast<String>()
                .toSet();
        final result = compareScreen(
          tester,
          frameDigest(spec),
          brightness: brightness,
          knownDrift: drift,
        );
        expect(result.ok, isTrue, reason: result.toString());
      });
    }
  }
}
