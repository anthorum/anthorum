import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum/table/note_table_source.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_core/table.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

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

void main() {
  final frames =
      (jsonDecode(File('design/screens.json').readAsStringSync())
              as Map)['frames']
          as Map;

  Future<void> compare(
    WidgetTester tester,
    String frame,
    Brightness brightness,
    String source,
    ViewLayout layout, {
    bool editRichCell = false,
    bool refuseRichCell = false,
    bool deleteMergedRow = false,
  }) async {
    final spec =
        (jsonDecode(
                  File(
                    'design/figcraft/specs/${frame}_${brightness.name}.json',
                  ).readAsStringSync(),
                )
                as Map)
            .cast<String, Object?>();
    final wide = spec['size'] == 'desktop';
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
      MaterialApp(
        theme: anthorumTheme(brightness),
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
    );
    await tester.pumpAndSettle();
    if (editRichCell || refuseRichCell) {
      await tester.tap(
        find.byKey(const Key('grid-cell-0-1')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
    }
    if (refuseRichCell) {
      await tester.enterText(
        find.byKey(const Key('rich-cell-field')),
        '#strong[Lead engineer',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    }
    if (deleteMergedRow) {
      await tester.tap(find.text('Ines').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('record-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }
    final drift = ((frames[frame] as Map)['knownDrift'] as List? ?? const [])
        .cast<String>()
        .toSet();
    final result = compareScreen(
      tester,
      frameDigest(spec),
      brightness: brightness,
      knownDrift: drift,
      unordered: frame == 'db_typst_merged'
          ? {'Designer', 'Advisor', 'Wide note', 'Blue'}
          : const {},
    );
    expect(result.ok, isTrue, reason: result.toString());
  }

  for (final brightness in Brightness.values) {
    testWidgets('db_typst_cards ${brightness.name}', (tester) async {
      await compare(
        tester,
        'db_typst_cards',
        brightness,
        _cards,
        ViewLayout.cards,
      );
    });
    testWidgets('db_typst_footer ${brightness.name}', (tester) async {
      await compare(
        tester,
        'db_typst_footer',
        brightness,
        _footer,
        ViewLayout.table,
      );
    });
    testWidgets('db_typst_merged ${brightness.name}', (tester) async {
      await compare(
        tester,
        'db_typst_merged',
        brightness,
        _merged,
        ViewLayout.table,
      );
    });
    testWidgets('db_typst_rich_cell ${brightness.name}', (tester) async {
      await compare(
        tester,
        'db_typst_rich_cell',
        brightness,
        _rich,
        ViewLayout.table,
        editRichCell: true,
      );
    });
    testWidgets('db_typst_refused_dialog ${brightness.name}', (tester) async {
      await compare(
        tester,
        'db_typst_refused_dialog',
        brightness,
        _rich,
        ViewLayout.table,
        refuseRichCell: true,
      );
    });
    testWidgets('db_merged_row_snackbar ${brightness.name}', (tester) async {
      await compare(
        tester,
        'db_merged_row_snackbar',
        brightness,
        _cards,
        ViewLayout.cards,
        deleteMergedRow: true,
      );
    });
  }
}
