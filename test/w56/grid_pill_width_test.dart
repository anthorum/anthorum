import 'package:anthorum/table/table_grid.dart';
import 'package:anthorum/widgets/ds/property_pill.dart';
import 'package:anthorum_core/table.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// P30, 23 December: every pill got the same share of the cell, so a longer
/// tag was cut next to a short one although there was room.
void main() {
  Future<List<bool>> cut(WidgetTester tester, String tags) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TableGrid(
            data: TableData(
              title: 'Notes',
              columns: const [
                TableColumn('Name', ColumnType.text),
                TableColumn('Tags', ColumnType.multiSelect),
              ],
              rows: [
                ['Note', tags],
              ],
            ),
            order: const [0],
          ),
        ),
      ),
    );
    return [
      for (final text in tester.renderObjectList<RenderParagraph>(
        find.descendant(
          of: find.byType(PropertyPill),
          matching: find.byType(RichText),
        ),
      ))
        text.didExceedMaxLines ||
            text.size.width < text.getMaxIntrinsicWidth(double.infinity),
    ];
  }

  testWidgets('tags of different lengths are whole while they fit', (
    tester,
  ) async {
    expect(await cut(tester, 'ab, topic-2026'), [false, false]);
  });

  testWidgets('a long tag gives way, the short one stays whole', (
    tester,
  ) async {
    expect(
      await cut(tester, 'ab, a tag with a very long name that never fits'),
      [false, true],
    );
    expect(tester.takeException(), isNull);
  });
}
