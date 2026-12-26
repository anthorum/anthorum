import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum/table/note_table_source.dart';
import 'package:anthorum_ui/ds/constants.dart' show anthorumTheme;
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

void main() {
  Future<void> pumpTable(
    WidgetTester tester,
    String source,
  ) async {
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
    controller.setView(
      DatabaseView(id: 'all', name: 'All', layout: ViewLayout.table),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Scaffold(
          body: SafeArea(
            child: DatabaseScreen(
              controller: controller,
              title: 'Roster',
              icon: Icons.table_chart,
              initialLayout: ViewLayout.table,
              onNew: () {},
              onOpenPath: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('merged table notice sits below the grid', (tester) async {
    await pumpTable(tester, _merged);

    final notice = find.text(
      'Sort and filter are off: a cell in this table spans rows.',
    );
    expect(notice, findsOneWidget);
    expect(
      tester.getTopLeft(notice).dy,
      greaterThan(tester.getTopLeft(find.text('Wide note')).dy),
    );
  });

  testWidgets('footer table team headers use body styling', (tester) async {
    await pumpTable(tester, _footer);

    final theme = Theme.of(tester.element(find.text('Team A')));
    for (final label in ['Team A', 'Team B']) {
      final text = tester.widget<Text>(find.text(label));
      expect(text.style?.color, theme.colorScheme.onSurfaceVariant);
      expect(text.style?.fontSize, theme.textTheme.bodyMedium?.fontSize);
      expect(text.style?.fontWeight, theme.textTheme.bodyMedium?.fontWeight);
    }
  });
}
