// Draws the board, quick-chip, display-sheet and wide-table screens of release
// 2b with real fonts and saves PNGs, for a look next to the frames of
// design/figcraft/specs. Skipped unless RENDER_DIR names a folder:
//
//   RENDER_DIR=/tmp/render flutter test test/table/board_render_test.dart
//
// Fake data only.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/table/display_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_core/table.dart';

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
int _ago(int days) => _now.subtract(Duration(days: days)).millisecondsSinceEpoch;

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
  ],
  rows: const [
    ['Sparse attention at scale', 'arxiv.org', 'Reading'],
    ['Notes on lock-free queues', 'arxiv.org', 'Unread'],
    ['Reef restoration, a survey', 'nature.com', 'Done'],
  ],
  fixedColumns: true,
);

Future<void> _loadFonts() async {
  // .../bin/cache/artifacts/engine/<platform>/flutter_tester
  final cache =
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}/'
      'material_fonts';
  Future<ByteData> bytes(String name) async =>
      ByteData.sublistView(File('$cache/$name').readAsBytesSync());
  final roboto = FontLoader('Roboto')
    ..addFont(bytes('Roboto-Regular.ttf'))
    ..addFont(bytes('Roboto-Medium.ttf'))
    ..addFont(bytes('Roboto-Bold.ttf'));
  final icons = FontLoader('MaterialIcons')
    ..addFont(bytes('MaterialIcons-Regular.otf'));
  await roboto.load();
  await icons.load();
}

void main() {
  final dir = Platform.environment['RENDER_DIR'];
  final shot = GlobalKey();

  Future<void> save(WidgetTester tester, String name) async {
    await tester.runAsync(() async {
      final boundary =
          shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$dir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
  }

  Future<DatabaseController> screen(
    WidgetTester tester,
    Brightness brightness, {
    required TableData data,
    required DatabaseView view,
    required String title,
    required IconData icon,
    Size size = const Size(360, 800),
    TargetPlatform? platform,
  }) async {
    await tester.runAsync(_loadFonts);
    // Tests draw every shadow as a black outline unless told otherwise.
    debugDisableShadows = false;
    addTearDown(() => debugDisableShadows = true);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = DatabaseController(_Source(data), clock: () => _now);
    await controller.load();
    controller.setView(view);
    addTearDown(controller.dispose);
    var theme = anthorumTheme(brightness);
    if (platform != null) theme = theme.copyWith(platform: platform);
    await tester.pumpWidget(
      RepaintBoundary(
        key: shot,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme,
          home: Scaffold(
            body: SafeArea(
              child: DatabaseScreen(
                controller: controller,
                title: title,
                icon: icon,
                initialLayout: view.layout,
                onNew: () {},
                onOpenPath: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  const board = DatabaseView(
    id: 'all',
    name: 'All',
    layout: ViewLayout.board,
    group: 'organization',
    fields: ['role', 'email'],
  );

  for (final brightness in Brightness.values) {
    final tag = brightness.name;

    Future<DatabaseController> people(WidgetTester tester) => screen(
      tester,
      brightness,
      data: _people(),
      view: board,
      title: 'People',
      icon: Icons.people,
    );

    testWidgets('board, $tag', (tester) async {
      await people(tester);
      await save(tester, 'board-$tag');
    }, skip: dir == null);

    testWidgets('board with chips scrolled, $tag', (tester) async {
      await people(tester);
      await tester.drag(
        find.byKey(const Key('database-view-chips')),
        const Offset(-300, 0),
      );
      await tester.drag(
        find.byKey(const Key('database-board')),
        const Offset(-600, 0),
      );
      await tester.pumpAndSettle();
      await save(tester, 'board-chips-$tag');
    }, skip: dir == null);

    testWidgets('board mid-drag, $tag', (tester) async {
      await people(tester);
      await tester.drag(
        find.byKey(const Key('database-board')),
        const Offset(-150, 0),
      );
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('board-card-o1-0')).first),
        kind: PointerDeviceKind.touch,
      );
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(const Offset(70, 420));
      await tester.pump(const Duration(milliseconds: 100));
      await save(tester, 'board-drag-$tag');
      await gesture.up();
      await tester.pumpAndSettle();
    }, skip: dir == null);

    testWidgets('board without a group, $tag', (tester) async {
      await screen(
        tester,
        brightness,
        data: _people(),
        view: const DatabaseView(
          id: 'all',
          name: 'All',
          layout: ViewLayout.board,
          fields: ['role', 'email'],
        ),
        title: 'People',
        icon: Icons.people,
      );
      await save(tester, 'board-no-group-$tag');
    }, skip: dir == null);

    testWidgets('board with a read-only group, $tag', (tester) async {
      await screen(
        tester,
        brightness,
        data: _articles,
        view: const DatabaseView(
          id: 'all',
          name: 'All',
          layout: ViewLayout.board,
          group: 'source',
          fields: ['status'],
        ),
        title: 'Articles',
        icon: Icons.menu_book,
      );
      await save(tester, 'board-readonly-$tag');
    }, skip: dir == null);

    testWidgets('people table with chips and side panel, $tag', (tester) async {
      await screen(
        tester,
        brightness,
        data: _people(desktop: true),
        view: DatabaseView(
          id: 'all',
          name: 'All',
          layout: ViewLayout.table,
          fields: const ['organization', 'email', 'role', 'created'],
          extra: const {'rowLines': 2},
        ),
        title: 'People',
        icon: Icons.people,
        size: const Size(1280, 800),
        platform: TargetPlatform.macOS,
      );
      // A touch tap on a cell opens the side panel.
      await tester.tap(find.byKey(const Key('grid-cell-0-0')));
      await tester.pumpAndSettle();
      await save(tester, 'people-grid-desktop-chips-$tag');
    }, skip: dir == null);

    testWidgets('display sheet, $tag', (tester) async {
      final controller = await screen(
        tester,
        brightness,
        data: _people(desktop: true),
        view: DatabaseView(
          id: 'all',
          name: 'All',
          fields: const ['organization', 'email', 'role'],
          filter: FilterCondition('role', FilterOp.anyOf, const ['Engineer']),
          sort: const [SortKey('title')],
        ),
        title: 'People',
        icon: Icons.people,
      );
      unawaited(
        showDisplaySheet(
          tester.element(find.byType(DatabaseScreen)),
          controller: controller,
          layout: ViewLayout.cards,
          onLayout: (_) {},
          onSaveAsView: (_) async {},
        ),
      );
      await tester.pumpAndSettle();
      await save(tester, 'display-sheet-$tag');
    }, skip: dir == null);
  }
}
