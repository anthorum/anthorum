import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/table/note_table_source.dart';
import 'package:anthorum_core/table.dart';

AnthorumEditingController _controller(String source) =>
    AnthorumEditingController(
      source: source,
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
    );

String _tableId(AnthorumEditingController controller) => controller
    .document
    .blocks
    .firstWhere(
      (block) => block.isProtected && block.originalSource.contains('#table('),
    )
    .id;

Future<TableData> _load(String text, {String path = 'notes/x.typ'}) async {
  final controller = _controller(text);
  addTearDown(controller.dispose);
  return NoteTableSource(
    controller: controller,
    blockId: _tableId(controller),
    notePath: path,
  ).load();
}

List<(int, int, int, int)> _merges(TableData d) => [
  for (final m in d.merges) (m.row, m.column, m.rowSpan, m.colSpan),
];

void main() {
  test('loads header, footer, rich cells, and table metadata', () async {
    final d = await _load('''#table(
  columns: 2,
  table.header([*Name*], [*Qty*]),
  [apples], [#strong[3]],
  [pears], [5],
  table.footer([Total], [8]),
)''');

    expect(d.title, 'x');
    expect(d.columns.map((column) => column.name), ['Name', 'Qty']);
    expect(d.rows, [
      ['apples', '3'],
      ['pears', '5'],
      ['Total', '8'],
    ]);
    expect(d.fixedRows, {2: 'Footer'});
    expect(d.namesRow, 0);
    expect(d.readOnly, isFalse);
    expect(d.notice, isNull);
    expect(d.richSources, {
      0: {1: '#strong[3]'},
    });
    expect(d.merges, isEmpty);
  });

  test('repeats covered cell text and records row spans', () async {
    final d = await _load(
      '#table(columns: 2, [A], [B], table.cell(rowspan: 2)[r], [p], [q])',
    );
    expect(d.rows, [
      ['r', 'p'],
      ['r', 'q'],
    ]);
    expect(_merges(d), [(1, 0, 2, 1)]);
    expect(d.readOnly, isFalse);
    expect(
      d.notice,
      'Sort and filter are off: a cell in this table spans rows.',
    );
  });

  test(
    'records a colspan and repeats the cell value across the grid',
    () async {
      final d = await _load(
        '#table(columns: 2, [a], [b], table.cell(colspan: 2)[wide])',
      );
      expect(d.rows, [
        ['wide', 'wide'],
      ]);
      expect(_merges(d), [(1, 0, 1, 2)]);
      expect(d.notice, isNull);
    },
  );

  test('uses the last row of the first header as the names row', () async {
    final d = await _load(
      '#table(columns: 2, table.header([G1], [G2], [A], [B]), [x], [y])',
    );
    expect(d.columns.map((column) => column.name), ['A', 'B']);
    expect(d.namesRow, 1);
    expect(d.rows, [
      ['G1', 'G2'],
      ['x', 'y'],
    ]);
    expect(d.fixedRows, {0: 'Header'});
  });

  test('uses the first header as names when headers have levels', () async {
    final d = await _load(
      '#table(columns: 2, table.header(level: 1, [G1], [G2]), '
      'table.header(level: 2, [A], [B]), [x], [y])',
    );
    expect(d.columns.map((column) => column.name), ['G1', 'G2']);
    expect(d.namesRow, 0);
    expect(d.rows, [
      ['A', 'B'],
      ['x', 'y'],
    ]);
    expect(d.fixedRows, {0: 'Header'});
  });

  test('infers names without a header and pads a short final row', () async {
    final d = await _load('#table(columns: 2, [*a*], [*b*], [c], [d])');
    expect(d.columns.map((column) => column.name), ['a', 'b']);
    expect(d.rows, [
      ['c', 'd'],
    ]);

    final short = await _load('#table(columns: 3, [a], [b], [c], [d])');
    expect(short.rows, [
      ['d', '', ''],
    ]);
  });

  test('accepts an inferred-column table without columns argument', () async {
    final d = await _load('#table(stroke: none, [a])');
    expect(d.columns.map((column) => column.name), ['a']);
    expect(d.rows, isEmpty);
    expect(d.readOnly, isFalse);
  });

  test('loads a table after a list marker as editable', () async {
    final d = await _load('- #table(columns: 1, [a], [b])');
    expect(d.columns.map((column) => column.name), ['a']);
    expect(d.rows, [
      ['b'],
    ]);
    expect(d.readOnly, isFalse);
  });

  test('reports the precise reason a spread table is read-only', () async {
    final d = await _load('#table(columns: 2, ..rows)');
    expect(d.readOnly, isTrue);
    expect(
      d.notice,
      'This table builds cells with a spread (..): edit its source.',
    );
    expect(d.columns, isEmpty);
    expect(d.rows, isEmpty);
  });

  test('makes tables in designated folders read-only', () async {
    const source =
        '#table(columns: 2, [*Name*], [*Qty*], '
        '[apples], [#strong[3]], [pears], [5], table.footer([Total], [8]))';
    for (final (path, notice) in [
      ('articles/x.typ', 'Tables in articles/ are read-only.'),
      ('screenshots/a.typ', 'Tables in screenshots/ are read-only.'),
    ]) {
      final d = await _load(source, path: path);
      expect(d.rows, [
        ['apples', '3'],
        ['pears', '5'],
        ['Total', '8'],
      ]);
      expect(d.readOnly, isTrue);
      expect(d.notice, notice);
    }

    for (final path in ['notes/x.typ', 'projects/thesis/notes/x.typ']) {
      final note = await _load(source, path: path);
      expect(note.readOnly, isFalse, reason: path);
      expect(note.notice, isNull, reason: path);
    }
  });
}
