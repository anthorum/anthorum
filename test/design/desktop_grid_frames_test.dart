import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/database_view_store.dart';
import 'package:anthorum_ui/table/display_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

const _org = TableColumn(
  'organization',
  ColumnType.entity,
  label: 'Organization',
  range: 'organization',
  multiple: true,
);
const _email = TableColumn('email', ColumnType.email, label: 'Email');
const _role = TableColumn(
  'role',
  ColumnType.select,
  label: 'Role',
  options: ['Engineer', 'Designer', 'Advisor', 'Editor', 'Editor in chief'],
);

final _now = DateTime(2026, 3, 30);
int _ago(int days) =>
    _now.subtract(Duration(days: days)).millisecondsSinceEpoch;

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

const _northwind = '[[o1|Northwind Labs]]';
const _harbor = '[[o2|Harbor Press]]';
const _quill = '[[o3|Quill Guild]]';

TableData _people({bool desktop = false}) => TableData(
  title: 'People',
  columns: [
    const TableColumn('title', ColumnType.text, label: 'Name', readOnly: true),
    _org,
    _email,
    _role,
    if (desktop) ...[
      const TableColumn('part_of', ColumnType.entity, label: 'Part of'),
      const TableColumn(
        'created',
        ColumnType.date,
        label: 'Created',
        readOnly: true,
      ),
    ],
  ],
  rows: [
    [
      'Mara Voss',
      _northwind,
      'mara.voss@example.org',
      'Engineer',
      if (desktop) ...['', '2026-02-02'],
    ],
    [
      'Dr. Alexandra Wojciechowska-Lindqvist',
      _harbor,
      'a.wojciechowska-lindqvist@example.net',
      'Editor in chief',
      if (desktop) ...['', '2026-02-09'],
    ],
    [
      'Teo Brandt',
      '',
      'teo.brandt@example.org',
      'Designer',
      if (desktop) ...['', '2026-02-17'],
    ],
    [
      'Ines Okafor',
      _northwind,
      '',
      '',
      if (desktop) ...['', '2026-03-03'],
    ],
    [
      'Jun Park',
      '$_harbor, $_quill',
      'jun.park@example.net',
      'Advisor',
      if (desktop) ...['', '2026-03-11'],
    ],
    [
      'Lena Haugen',
      _quill,
      'lena.haugen@example.org',
      'Engineer',
      if (desktop) ...['', '2026-03-14'],
    ],
    [
      'Omar Reyes',
      _northwind,
      'omar.reyes@example.net',
      'Advisor',
      if (desktop) ...['', '2026-03-21'],
    ],
    [
      'Priya Nandakumar',
      '',
      'priya.n@example.org',
      '',
      if (desktop) ...['', '2026-03-28'],
    ],
    [
      'Sven Lindgren',
      _harbor,
      'sven.l@example.net',
      'Editor',
      if (desktop) ...['', '2026-04-02'],
    ],
    [
      'Yuki Tanaka',
      _quill,
      'yuki.tanaka@example.org',
      'Designer',
      if (desktop) ...['', '2026-04-09'],
    ],
    [
      'Hana Kovac',
      _northwind,
      '',
      'Engineer',
      if (desktop) ...['', '2026-04-15'],
    ],
    [
      'Bruno Silva',
      '',
      'bruno.silva@example.net',
      'Advisor',
      if (desktop) ...['', '2026-04-22'],
    ],
    for (var i = 12; i < 89; i++)
      [
        'Person $i',
        '',
        '',
        '',
        if (desktop) ...['', ''],
      ],
  ],
  rowPaths: [for (var i = 0; i < 89; i++) 'notes/p$i.typ'],
  rowModified: [
    _ago(2),
    null,
    null,
    _ago(30),
    _ago(3),
    for (var i = 5; i < 89; i++) null,
  ],
  fixedColumns: true,
);

void main() {
  final frames =
      (jsonDecode(File('design/screens.json').readAsStringSync())
              as Map)['frames']
          as Map;
  for (final frame in [
    'db_people_grid_desktop',
    'db_people_grid_desktop_chips',
    'db_display_sheet',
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
        final grid = frame == 'db_people_grid_desktop';
        final sheet = frame == 'db_display_sheet';
        final store = frame == 'db_people_grid_desktop_chips'
            ? DatabaseViewStore(_MemStorage(), 'people')
            : null;
        if (store != null) {
          await store.load();
          await store.save(
            const DatabaseViews([
              DatabaseView(id: 'all', name: 'All'),
              DatabaseView(id: 'contacts', name: 'My contacts'),
              DatabaseView(id: 'lab', name: 'Lab'),
            ]),
          );
        }
        final controller = DatabaseController(
          _Source(_people(desktop: true)),
          clock: () => _now,
        );
        await controller.load();
        controller.setView(
          sheet
              ? DatabaseView(
                  id: 'all',
                  name: 'All',
                  fields: const ['organization', 'email', 'role'],
                  filter: FilterCondition('role', FilterOp.anyOf, const [
                    'Engineer',
                  ]),
                  sort: const [SortKey('title')],
                )
              : DatabaseView(
                  id: 'all',
                  name: 'All',
                  layout: ViewLayout.table,
                  fields: const ['organization', 'email', 'role', 'created'],
                  extra: const {'rowLines': 2},
                ),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: spec['size'] == 'desktop'
                ? anthorumTheme(
                    brightness,
                  ).copyWith(platform: TargetPlatform.macOS)
                : anthorumTheme(brightness),
            home: Scaffold(
              body: SafeArea(
                child: DatabaseScreen(
                  controller: controller,
                  title: 'People',
                  kind: grid ? 'person' : '',
                  icon: Icons.people,
                  store: store,
                  initialLayout: sheet ? ViewLayout.cards : ViewLayout.table,
                  onNew: () {},
                  onOpenPath: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (sheet) {
          unawaited(
            showDisplaySheet(
              tester.element(find.byType(DatabaseScreen)),
              controller: controller,
              layout: ViewLayout.cards,
              onLayout: (_) {},
              onSaveAsView: (_) async {},
            ),
          );
        } else {
          await tester.tap(
            find.byKey(const Key('grid-cell-0-0')),
            kind: PointerDeviceKind.mouse,
          );
        }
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
