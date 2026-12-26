// Draws the Wave 58 table screens (merged cells, header and footer rows, the
// Edit as Typst dialog, its refusal, the refused row delete, Header and Footer
// cards) with real fonts and saves PNGs, for a look next to the frames
// db_typst_* of design/figcraft/specs. Skipped unless RENDER_DIR names a folder:
//
//   RENDER_DIR=/tmp/render flutter test test/table/tables_render_test.dart
//
// Fake data only; the tables are made-up Typst sources read by NoteTableSource.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum/table/note_table_source.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_core/table.dart';

const _merged = '''#table(
  columns: 3,
  table.header([Name], [Role], [Team]),
  [Mara], [Engineer], [Blue],
  table.cell(rowspan: 2)[Ines], [Designer], [Blue],
  [Advisor], [Blue],
  table.cell(colspan: 2)[Wide note], [Blue],
)''';
const _footer = '''#table(
  columns: 2,
  table.header([Team A], [Team B], [Name], [Role]),
  [Mara], [Engineer],
  [Ines], [Designer],
  [Jun], [Advisor],
  table.footer([Total], [3]),
)''';
const _rich = '''#table(
  columns: 3,
  table.header([Name], [Role], [Team]),
  [Mara], [#strong[Lead] engineer], [Blue],
  [Ines], [Designer], [Blue],
)''';
const _cards = '''#table(
  columns: 2,
  table.header([Team A], [Team B], [Name], [Role]),
  table.cell(rowspan: 2)[Ines], [Designer],
  [Advisor],
  table.footer([Total], [3]),
)''';

Future<void> _loadFonts() async {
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

  Future<void> open(
    WidgetTester tester,
    Brightness brightness,
    String source, {
    required ViewLayout layout,
    bool wide = true,
  }) async {
    await tester.runAsync(_loadFonts);
    debugDisableShadows = false;
    addTearDown(() => debugDisableShadows = true);
    tester.view.physicalSize = wide
        ? const Size(1280, 800)
        : const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final editing = AnthorumEditingController(
      source: source,
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
    );
    addTearDown(editing.dispose);
    final block = editing.document.blocks.firstWhere(
      (b) => b.isProtected && b.originalSource.contains('#table('),
    );
    final controller = DatabaseController(
      NoteTableSource(
        controller: editing,
        blockId: block.id,
        notePath: 'notes/roster.typ',
      ),
    );
    await controller.load();
    controller.setView(DatabaseView(id: 'all', name: 'All', layout: layout));
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      RepaintBoundary(
        key: shot,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: anthorumTheme(
            brightness,
          ).copyWith(platform: wide ? TargetPlatform.macOS : null),
          home: Scaffold(
            body: SafeArea(
              child: DatabaseScreen(
                controller: controller,
                title: 'Roster',
                icon: Icons.table_chart,
                initialLayout: layout,
                onNew: () {},
                onOpenPath: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> click(WidgetTester tester, int row, int column) async {
    await tester.tap(
      find.byKey(Key('grid-cell-$row-$column')),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
  }

  for (final brightness in Brightness.values) {
    final tag = brightness.name;

    testWidgets('F1 merged cells, $tag', (tester) async {
      await open(tester, brightness, _merged, layout: ViewLayout.table);
      await save(tester, 'merged-$tag');
    }, skip: dir == null);

    testWidgets('F2 header and footer rows, $tag', (tester) async {
      await open(tester, brightness, _footer, layout: ViewLayout.table);
      await save(tester, 'footer-$tag');
    }, skip: dir == null);

    testWidgets('F3 edit as Typst, $tag', (tester) async {
      await open(tester, brightness, _rich, layout: ViewLayout.table);
      await click(tester, 0, 1);
      await save(tester, 'rich-cell-$tag');
    }, skip: dir == null);

    testWidgets('F4 refused bracket, $tag', (tester) async {
      await open(
        tester,
        brightness,
        _rich,
        layout: ViewLayout.table,
        wide: false,
      );
      await click(tester, 0, 1);
      await tester.enterText(
        find.byKey(const Key('rich-cell-field')),
        '#strong[Lead engineer',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await save(tester, 'refused-dialog-$tag');
    }, skip: dir == null);

    testWidgets('F4 refused row delete, $tag', (tester) async {
      await open(
        tester,
        brightness,
        _cards,
        layout: ViewLayout.cards,
        wide: false,
      );
      await tester.tap(find.byKey(const Key('record-card-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('record-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await save(tester, 'refused-snack-$tag');
    }, skip: dir == null);

    testWidgets('F5 header and footer cards, $tag', (tester) async {
      await open(
        tester,
        brightness,
        _cards,
        layout: ViewLayout.cards,
        wide: false,
      );
      await save(tester, 'cards-$tag');
    }, skip: dir == null);
  }
}
