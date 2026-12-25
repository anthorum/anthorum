import 'package:test/test.dart';
import 'package:anthorum_core/src/table/typst_table.dart';

import 'typst_cli.dart';

typedef Cell = (int, int, int, int, bool);

List<Cell> cells(String src) => loadTypstTable(src).model!.grid.cells
    .map(
      (cell) => (
        cell.row,
        cell.column,
        cell.rowSpan,
        cell.colSpan,
        cell.child == null,
      ),
    )
    .toList();

void main() {
  final fixtures = <(String, List<Cell>, int, int)>[
    (
      '#table(columns: 3, [a], [b], [c], [d])',
      [
        (0, 0, 1, 1, false),
        (0, 1, 1, 1, false),
        (0, 2, 1, 1, false),
        (1, 0, 1, 1, false),
        (1, 1, 1, 1, true),
        (1, 2, 1, 1, true),
      ],
      2,
      0,
    ),
    (
      '#table(columns: 3, [a], table.cell(colspan: 2)[b], [c], [d])',
      [
        (0, 0, 1, 1, false),
        (0, 1, 1, 2, false),
        (1, 0, 1, 1, false),
        (1, 1, 1, 1, false),
        (1, 2, 1, 1, true),
      ],
      2,
      0,
    ),
    (
      '#table(columns: 2, table.cell(rowspan: 2)[a], [b], [c], [d])',
      [
        (0, 0, 2, 1, false),
        (0, 1, 1, 1, false),
        (1, 1, 1, 1, false),
        (2, 0, 1, 1, false),
        (2, 1, 1, 1, true),
      ],
      3,
      0,
    ),
    (
      '#table(columns: 3, table.header([h1], [h2]), [a], [b], [c], table.footer([f1]))',
      [
        (0, 0, 1, 1, false),
        (0, 1, 1, 1, false),
        (0, 2, 1, 1, true),
        (1, 0, 1, 1, false),
        (1, 1, 1, 1, false),
        (1, 2, 1, 1, false),
        (2, 0, 1, 1, false),
        (2, 1, 1, 1, true),
        (2, 2, 1, 1, true),
      ],
      3,
      0,
    ),
    (
      '#table(columns: 3, [a], table.cell(x: 2, y: 2)[z], [b], [c])',
      [
        (0, 0, 1, 1, false),
        (0, 1, 1, 1, false),
        (0, 2, 1, 1, false),
        (1, 0, 1, 1, true),
        (1, 1, 1, 1, true),
        (1, 2, 1, 1, true),
        (2, 0, 1, 1, true),
        (2, 1, 1, 1, true),
        (2, 2, 1, 1, false),
      ],
      3,
      0,
    ),
    (
      '#table(columns: 3, [a], table.cell(x: 0)[z], [b], [c])',
      [
        (0, 0, 1, 1, false),
        (0, 1, 1, 1, false),
        (0, 2, 1, 1, false),
        (1, 0, 1, 1, false),
        (1, 1, 1, 1, true),
        (1, 2, 1, 1, true),
      ],
      2,
      0,
    ),
    (
      '#table(columns: 3, [a], table.cell(y: 2)[z], [b], [c], [d])',
      [
        (0, 0, 1, 1, false),
        (0, 1, 1, 1, false),
        (0, 2, 1, 1, false),
        (1, 0, 1, 1, false),
        (1, 1, 1, 1, true),
        (1, 2, 1, 1, true),
        (2, 0, 1, 1, false),
        (2, 1, 1, 1, true),
        (2, 2, 1, 1, true),
      ],
      3,
      0,
    ),
    (
      '#table(columns: 2, [a], table.cell(rowspan: 3)[b], [c], [d])',
      [
        (0, 0, 1, 1, false),
        (0, 1, 3, 1, false),
        (1, 0, 1, 1, false),
        (2, 0, 1, 1, false),
      ],
      3,
      0,
    ),
    (
      '#table(columns: 2, [a], table.header([h]), [b])',
      [
        (0, 0, 1, 1, false),
        (0, 1, 1, 1, true),
        (1, 0, 1, 1, false),
        (1, 1, 1, 1, true),
        (2, 0, 1, 1, false),
        (2, 1, 1, 1, true),
      ],
      3,
      1,
    ),
    (
      '#table(columns: 2, table.header(level: 1, [h1], [h2]), table.header(level: 2, [g1], [g2]), [a], [b])',
      [
        (0, 0, 1, 1, false),
        (0, 1, 1, 1, false),
        (1, 0, 1, 1, false),
        (1, 1, 1, 1, false),
        (2, 0, 1, 1, false),
        (2, 1, 1, 1, false),
      ],
      3,
      0,
    ),
    (
      '#table(columns: 2, [a], [b], table.hline(), [c], table.vline(), [d])',
      [
        (0, 0, 1, 1, false),
        (0, 1, 1, 1, false),
        (1, 0, 1, 1, false),
        (1, 1, 1, 1, false),
      ],
      2,
      0,
    ),
    (
      '#table(columns: 2, table.cell(rowspan: 2)[a], [b], table.footer([f1], [f2]))',
      [
        (0, 0, 2, 1, false),
        (0, 1, 1, 1, false),
        (1, 1, 1, 1, true),
        (2, 0, 1, 1, false),
        (2, 1, 1, 1, false),
      ],
      3,
      0,
    ),
    (
      '#table(columns: 1, [a], table.cell(y: 5)[z])',
      [
        (0, 0, 1, 1, false),
        (1, 0, 1, 1, true),
        (2, 0, 1, 1, true),
        (3, 0, 1, 1, true),
        (4, 0, 1, 1, true),
        (5, 0, 1, 1, false),
      ],
      6,
      0,
    ),
  ];
  final errors = <(String, String)>[
    (
      '#table(columns: 3, [a], [b], table.cell(colspan: 2)[c])',
      "cell's colspan would cause it to exceed the available column(s)",
    ),
    (
      '#table(columns: 2, table.cell(colspan: 3)[a])',
      "cell's colspan would cause it to exceed the available column(s)",
    ),
    (
      '#table(columns: 2, table.footer([f1]), [a])',
      'footer must end at the last row',
    ),
    (
      '#table(columns: 2, table.cell(x: 0, y: 0)[a], table.cell(x: 0, y: 0)[b])',
      'attempted to place a second cell at column 0, row 0',
    ),
    (
      '#table(columns: 2, table.cell(x: 5)[a])',
      'cell could not be placed at invalid column 5',
    ),
  ];

  for (var i = 0; i < fixtures.length; i++) {
    final (source, expected, rows, namesRow) = fixtures[i];
    test('places fixture ${i + 1}', () {
      final loaded = loadTypstTable(source);
      expect(loaded.reason, isNull);
      expect(loaded.model!.grid.rows, rows);
      expect(loaded.model!.grid.columns, isNotNull);
      expect(loaded.model!.grid.namesRow, namesRow);
      expect(cells(source), expected);
    });
  }

  test(
    'placement errors return Typst reasons and parse failures pass through',
    () {
      for (final (source, reason) in errors) {
        final placed = placeTypstTable(parseTypstTable(source).table!);
        expect(placed.grid, isNull);
        expect(placed.reason, reason);
        final loaded = loadTypstTable(source);
        expect(loaded.model, isNull);
        expect(loaded.reason, reason);
      }
      const parseFailure = 'not a table';
      expect(
        loadTypstTable(parseFailure).reason,
        parseTypstTable(parseFailure).reason,
      );
    },
  );

  test('matches Typst 0.15 CLI cell positions and errors', () async {
    if (!await typstAvailable()) {
      markTestSkipped('Typst CLI is unavailable');
      return;
    }
    for (final fixture in fixtures) {
      final source = fixture.$1;
      final actual = await typstCells(source);
      final placed = cells(
        source,
      ).map((cell) => [cell.$2, cell.$1, cell.$4, cell.$3]).toList();
      expect(
        actual.map((e) => e.toString()).toList()..sort(),
        placed.map((e) => e.toString()).toList()..sort(),
        reason: source,
      );
    }
    for (final (source, reason) in errors) {
      await expectLater(
        typstCells(source),
        throwsA(
          isA<TypstError>().having((error) => error.message, 'message', reason),
        ),
      );
    }
  });
}
