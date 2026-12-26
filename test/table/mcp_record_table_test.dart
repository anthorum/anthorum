import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/table/entity_table_source.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('unregistered MCP record fields appear in the entity table', () async {
    final notes = [
      for (final (id, title, source, status, owner, draftedAt) in [
        ('n1', 'First story', 'Example', 'draft', 'agent-a', '2026-12-07'),
        ('n2', 'Second story', 'Other', 'ready', 'agent-b', '2026-12-08'),
      ])
        scanNote(
          'notes/records/news-item/$id.typ',
          '${serializeNoteHeader(NoteMetadataDraft(id: id, title: title, kind: 'news-item', properties: {'source': source, 'status': status, 'owner': owner, 'drafted_at': draftedAt}))}\n\nBody\n',
        ),
    ];
    final source = EntityTableSource(
      kind: 'news-item',
      notes: () => notes,
      mutateNote: (_, _) async => false,
      createEntity: (_, _) async => null,
    );

    final table = await source.load();
    final columns = [for (final column in table.columns) column.name];
    const fields = ['Title', 'source', 'status', 'owner', 'drafted_at'];
    expect(columns, containsAll(fields));
    expect(table.rowPaths, [
      'notes/records/news-item/n1.typ',
      'notes/records/news-item/n2.typ',
    ]);
    expect(table.rows, hasLength(2));
    for (final (index, values) in [
      (0, ['First story', 'Example', 'draft', 'agent-a', '2026-12-07']),
      (1, ['Second story', 'Other', 'ready', 'agent-b', '2026-12-08']),
    ]) {
      for (final (column, value) in [
        for (var i = 0; i < values.length; i++) (fields[i], values[i]),
      ]) {
        expect(table.rows[index][columns.indexOf(column)], value);
      }
    }
  });
}
