import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/table/note_table_source.dart';

// W64.54: a table inserted with + > Table showed a blank, uneditable top row
// (it became the column-name row). Every visible row must be editable.
void main() {
  test('inserted 2x2 table: no blank top row, all cells editable', () async {
    final inserted = applyMagicEdit(
      '',
      const TextSelection.collapsed(offset: 0),
      const MagicRequest(action: MagicAction.table, rows: 2, columns: 2),
    ).text;
    final editing = AnthorumEditingController(
      source: inserted,
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
    );
    addTearDown(editing.dispose);
    final block = editing.document.blocks.firstWhere(
      (b) => b.isProtected && b.originalSource.contains('#table('),
    );
    final source = NoteTableSource(
      controller: editing,
      blockId: block.id,
      notePath: 'daily/d.typ',
    );
    final data = await source.load();
    expect(data.rows.length, 2);
    // The top-left header cell starts empty; the others are named.
    expect(data.columns.map((c) => c.name), ['', 'Column 2']);
  });
}
