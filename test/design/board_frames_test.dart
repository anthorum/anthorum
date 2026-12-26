import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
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
  options: [
    'Engineer',
    'Designer',
    'Advisor',
    'Editor',
    'Editor in chief',
    'Analyst',
  ],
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

TableData _people({bool desktop = false, bool dragging = false}) => TableData(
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
      dragging ? _harbor : '',
      'teo.brandt@example.org',
      'Designer',
      if (desktop) ...['', '2026-02-17'],
    ],
    [
      'Ines Okafor',
      _northwind,
      'ines@example.org',
      dragging ? 'Analyst' : '',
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
      'Noor Haddad',
      _harbor,
      'noor.haddad@example.org',
      'Editor',
      if (desktop) ...['', '2026-03-20'],
    ],
  ],
  rowPaths: [for (var i = 0; i < 7; i++) 'notes/p$i.typ'],
  rowModified: [_ago(2), null, null, _ago(30), _ago(3), null, _ago(1)],
  fixedColumns: true,
);

const _source = TableColumn(
  'source',
  ColumnType.text,
  label: 'Source',
  readOnly: true,
);
const _status = TableColumn(
  'status',
  ColumnType.select,
  label: 'Status',
  options: ['Unread', 'Reading', 'Done'],
);

final _articles = TableData(
  title: 'Articles',
  columns: const [
    TableColumn('title', ColumnType.text, label: 'Title', readOnly: true),
    _source,
    _status,
    TableColumn('rating', ColumnType.number, label: 'Rating'),
  ],
  rows: const [
    ['Sparse attention at scale', 'arxiv.org', 'Reading', ''],
    ['Notes on lock-free queues', 'arxiv.org', 'Unread', ''],
    ['Reef recovery after bleaching', 'nature.com', 'Done', ''],
    ['A field guide to tide pools', '', 'Unread', ''],
  ],
  rowModified: [_ago(2), null, null, null],
  fixedColumns: true,
);

void main() {
  final frames =
      (jsonDecode(File('design/screens.json').readAsStringSync())
              as Map)['frames']
          as Map;
  const board = DatabaseView(
    id: 'all',
    name: 'All',
    layout: ViewLayout.board,
    group: 'organization',
    fields: ['role', 'email'],
  );
  const noGroup = DatabaseView(
    id: 'all',
    name: 'All',
    layout: ViewLayout.board,
    fields: ['role', 'email'],
  );
  const readOnly = DatabaseView(
    id: 'all',
    name: 'All',
    layout: ViewLayout.board,
    group: 'source',
    fields: ['status'],
  );
  const names = [
    'db_board',
    'db_board_chips',
    'db_board_drag',
    'db_board_no_group',
    'db_board_readonly',
  ];
  for (final frame in names) {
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
        final articles = frame == 'db_board_readonly';
        final view = articles
            ? readOnly
            : frame == 'db_board_no_group'
            ? noGroup
            : board;
        final store =
            frame == 'db_board_chips' || frame == 'db_board_drag' || articles
            ? DatabaseViewStore(_MemStorage(), articles ? 'articles' : 'people')
            : null;
        if (store != null) {
          await store.load();
          await store.save(
            DatabaseViews([
              view,
              if (articles)
                const DatabaseView(id: 'to_read', name: 'To read')
              else ...[
                const DatabaseView(id: 'contacts', name: 'My contacts'),
                const DatabaseView(id: 'lab', name: 'Lab'),
              ],
            ]),
          );
        }
        final controller = DatabaseController(
          _Source(
            articles ? _articles : _people(dragging: frame == 'db_board_drag'),
          ),
          clock: () => _now,
        );
        await controller.load();
        controller.setView(view);
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: anthorumTheme(brightness),
            home: Scaffold(
              body: SafeArea(
                child: DatabaseScreen(
                  controller: controller,
                  store: store,
                  title: articles ? 'Articles' : 'People',
                  icon: articles ? Icons.menu_book : Icons.people,
                  initialLayout: view.layout,
                  onNew: () {},
                  onOpenPath: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        TestGesture? gesture;
        if (frame == 'db_board_chips') {
          await tester.drag(
            find.byKey(const Key('database-view-chips')),
            const Offset(-300, 0),
          );
          // The board builds only the columns near the view: here all four,
          // and the frame names them all.
          tester
              .widget<ListView>(find.byKey(const Key('database-board')))
              .controller!
              .jumpTo(480);
          await tester.pumpAndSettle();
        } else if (articles) {
          await tester.drag(
            find.byKey(const Key('database-board')),
            const Offset(-300, 0),
          );
          await tester.pumpAndSettle();
        } else if (frame == 'db_board_drag') {
          await tester.drag(
            find.byKey(const Key('database-board')),
            const Offset(-150, 0),
          );
          await tester.pumpAndSettle();
          gesture = await tester.startGesture(
            tester.getCenter(find.byKey(const Key('board-card-o1-0')).first),
            kind: PointerDeviceKind.touch,
          );
          await tester.pump(const Duration(milliseconds: 600));
          await gesture.moveTo(const Offset(70, 420));
          await tester.pump(const Duration(milliseconds: 100));
        }
        final drift =
            ((frames[frame] as Map)['knownDrift'] as List? ?? const [])
                .cast<String>()
                .toSet();
        final result = compareScreen(
          tester,
          frameDigest(spec),
          brightness: brightness,
          knownDrift: drift,
          scrolled: find.byKey(const Key('database-board')),
        );
        if (gesture != null) {
          await gesture.up();
          await tester.pumpAndSettle();
        }
        expect(result.ok, isTrue, reason: result.toString());
      });
    }
  }
}
