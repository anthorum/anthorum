// Draws the database screen at desktop size with real fonts and saves PNGs,
// for a look at the layout without a running app. Skipped unless RENDER_DIR
// names a folder:
//
//   RENDER_DIR=/tmp/render flutter test test/table/desktop_render_test.dart
//
// Fake data only.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_core/table.dart';

class _People implements TableSource {
  static const _first = ['Mara', 'Teo', 'Ines', 'Jun', 'Lena', 'Omar', 'Priya'];
  static const _last = ['Voss', 'Brandt', 'Okafor', 'Park', 'Haugen', 'Reyes'];
  static const _orgs = ['Northwind Labs', 'Harbor Press', 'Quill Guild', ''];
  static const _roles = ['Engineer', 'Designer', 'Advisor', 'Editor in chief'];

  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: const [
      TableColumn('title', ColumnType.text, label: 'Name', readOnly: true),
      TableColumn('organization', ColumnType.entity, label: 'Organization'),
      TableColumn('email', ColumnType.email, label: 'Email'),
      TableColumn('role', ColumnType.select, label: 'Role', options: _roles),
      TableColumn('started', ColumnType.date, label: 'Started'),
      TableColumn('active', ColumnType.checkbox, label: 'Active'),
      TableColumn(
        'created',
        ColumnType.text,
        label: 'Created',
        readOnly: true,
        managed: true,
      ),
    ],
    rows: [
      for (var i = 0; i < 40; i++)
        [
          i == 1
              ? 'Dr. Alexandra Wojciechowska-Lindqvist'
              : '${_first[i % _first.length]} ${_last[i % _last.length]}',
          _orgs[i % _orgs.length],
          i % 4 == 3
              ? ''
              : '${_first[i % _first.length].toLowerCase()}@example.org',
          i % 5 == 4 ? '' : _roles[i % _roles.length],
          i % 3 == 0 ? '' : '2026-0${1 + i % 9}-1${i % 9}',
          i.isEven ? 'true' : 'false',
          '2026-02-0${1 + i % 9}',
        ],
    ],
    rowPaths: [for (var i = 0; i < 40; i++) 'notes/person-$i.typ'],
    lockedRows: const {5: 'pack'},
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

  for (final brightness in Brightness.values) {
    testWidgets('desktop database screen, ${brightness.name}', (tester) async {
      await tester.runAsync(_loadFonts);
      // Tests draw every shadow as a black outline unless told otherwise.
      debugDisableShadows = false;
      addTearDown(() => debugDisableShadows = true);
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = DatabaseController(_People());
      await controller.load();
      await tester.pumpWidget(
        RepaintBoundary(
          key: shot,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: anthorumTheme(
              brightness,
            ).copyWith(platform: TargetPlatform.macOS),
            home: Scaffold(
              body: DatabaseScreen(
                controller: controller,
                title: 'People',
                kind: 'person',
                icon: Icons.people,
                initialLayout: ViewLayout.table,
                onNew: () {},
                onOpenPath: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final tag = brightness.name;
      await save(tester, 'desktop-table-$tag');
      await tester.tap(find.byKey(const Key('grid-cell-0-0')));
      await tester.pumpAndSettle();
      await save(tester, 'desktop-table-panel-$tag');
      for (final entry
          in Platform.environment['RENDER_STEPS']?.split(',') ??
              const <String>[]) {
        // name=key[:mouse]: taps the widget with that key, then saves.
        final parts = entry.split('=');
        final target = parts[1].split(':');
        await tester.tap(
          find.byKey(Key(target[0])).first,
          kind: target.length > 1
              ? ui.PointerDeviceKind.mouse
              : ui.PointerDeviceKind.touch,
          warnIfMissed: false,
        );
        await tester.pumpAndSettle();
        await save(tester, '${parts[0]}-$tag');
      }
    }, skip: dir == null);
  }
}
