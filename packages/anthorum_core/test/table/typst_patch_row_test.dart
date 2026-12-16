import 'package:test/test.dart';
import 'package:anthorum_core/src/table/typst_table.dart';

import 'typst_cli.dart';

const r =
    '#table(\n'
    '  columns: 3,\n'
    '  [*Item*], [*Owner*], [*Notes*],\n'
    '  [Loan], [Marta], [Fri],\n'
    '  [Scans], [Rui], [Mon],\n'
    ')';

String replaceOnce(String source, String old, String replacement) =>
    source.replaceFirst(old, replacement);

TypstPatch add(String source) => addTypstRow(loadTypstTable(source).model!);

TypstPatch delete(String source, int row) =>
    deleteTypstRow(loadTypstTable(source).model!, row);

Future<void> expectAccepted(String source, String expected) async {
  final result = add(source);
  expect(result.reason, isNull);
  expect(result.source, expected);
  final loaded = loadTypstTable(result.source!);
  expect(loaded.reason, isNull);
  expect(loaded.model!.grid.rows, loadTypstTable(source).model!.grid.rows + 1);
  final added = loaded.model!.grid.cells
      .where((cell) => cell.row == loaded.model!.grid.rows - 1)
      .toList();
  expect(added, hasLength(loaded.model!.grid.columns));
  expect(added.every((cell) => cell.child != null), isTrue);
  await expectCompiles(result.source!);
}

List<String> bodies(String source) {
  final cells = loadTypstTable(source).model!.grid.cells;
  return [
    for (final c in cells)
      if (c.child != null)
        source.substring(c.child!.body!.start, c.child!.body!.end),
  ];
}

Future<void> expectDeleted(
  String source,
  int row,
  String expected, {
  List<String> removed = const [],
}) async {
  final result = delete(source, row);
  expect(result.reason, isNull);
  expect(result.source, expected);
  final loaded = loadTypstTable(result.source!);
  expect(loaded.reason, isNull);
  // The surviving cells keep their text, in order.
  final left = bodies(source)..removeWhere(removed.contains);
  expect(bodies(result.source!), left);
  await expectCompiles(result.source!);
}

void main() {
  test('adds a row after the last body row', () async {
    await expectAccepted(
      r,
      replaceOnce(r, '[Mon],\n)', '[Mon],\n  [], [], [],\n)'),
    );
    const short =
        '#table(\n'
        '  columns: 3,\n'
        '  [a], [b], [c],\n'
        '  [d], [e],\n'
        ')';
    await expectAccepted(
      short,
      replaceOnce(short, '[d], [e],\n)', '[d], [e], [],\n  [], [], [],\n)'),
    );
    const footer =
        '#table(\n'
        '  columns: 2,\n'
        '  [a], [b],\n'
        '  [c], [d],\n'
        '  table.footer([t1], [t2]),\n'
        ')';
    await expectAccepted(
      footer,
      replaceOnce(footer, '[c], [d],\n', '[c], [d],\n  [], [],\n'),
    );
    const oneLine = '#table(columns: 2, [a], [b])';
    await expectAccepted(oneLine, '#table(columns: 2, [a], [b],\n[], [])');
    const header = '#table(columns: 2, table.header([h1], [h2]))';
    await expectAccepted(
      header,
      '#table(columns: 2, table.header([h1], [h2]),\n[], [])',
    );
  });

  test('adds after a rowspan reaching the last body row', () async {
    const full = '#table(columns: 2, table.cell(rowspan: 2)[a], [b], [c])';
    await expectAccepted(
      full,
      '#table(columns: 2, table.cell(rowspan: 2)[a], [b], [c],\n[], [])',
    );
    const short =
        '#table(columns: 3, table.cell(rowspan: 2)[a], [b], [c], [d])';
    await expectAccepted(
      short,
      '#table(columns: 3, table.cell(rowspan: 2)[a], [b], [c], [d], [],\n[], [], [])',
    );
  });

  test('refuses adding to a table with no cells', () {
    expect(add('#table(columns: 2)').reason, 'This table has no cells.');
    expect(add('#table(columns: 2)').source, isNull);
  });

  test('deletes body rows and their exact source bytes', () async {
    await expectDeleted(
      r,
      1,
      replaceOnce(r, '  [Loan], [Marta], [Fri],\n', ''),
      removed: ['Loan', 'Marta', 'Fri'],
    );
    await expectDeleted(
      r,
      2,
      replaceOnce(r, '  [Scans], [Rui], [Mon],\n', ''),
      removed: ['Scans', 'Rui', 'Mon'],
    );
    const inline = '#table(columns: 2, [a], [b], [c], [d])';
    await expectDeleted(
      inline,
      1,
      '#table(columns: 2, [a], [b])',
      removed: ['c', 'd'],
    );
    const trailing = '#table(columns: 2, [a], [b], [c], [d],)';
    await expectDeleted(
      trailing,
      1,
      '#table(columns: 2, [a], [b],)',
      removed: ['c', 'd'],
    );
  });

  test('protects the names row', () {
    final result = delete(r, 0);
    expect(
      result.reason,
      'The first row holds the column names and cannot be deleted.',
    );
    expect(result.source, isNull);
    const header = '#table(columns: 2, table.header([h1], [h2]), [a], [b])';
    final headerResult = delete(header, 0);
    expect(
      headerResult.reason,
      'The first row holds the column names and cannot be deleted.',
    );
    expect(headerResult.source, isNull);
  });

  test('deletes footer rows', () async {
    const multiline =
        '#table(\n'
        '  columns: 2,\n'
        '  [h1], [h2],\n'
        '  [a], [b],\n'
        '  table.footer([f1], [f2]),\n'
        ')';
    await expectDeleted(
      multiline,
      2,
      replaceOnce(multiline, '  table.footer([f1], [f2]),\n', ''),
      removed: ['f1', 'f2'],
    );
    const inline =
        '#table(columns: 2, [h1], [h2], table.footer([f1], [f2], [g1], [g2]))';
    // Rows: 0 [h1][h2], 1 [f1][f2], 2 [g1][g2] (the brief said row 3, which does not exist).
    await expectDeleted(
      inline,
      2,
      '#table(columns: 2, [h1], [h2], table.footer([f1], [f2]))',
      removed: ['g1', 'g2'],
    );
  });

  test('shrinks a crossing rowspan and removes starting merged cells', () async {
    const rowspan =
        '#table(columns: 2, [h1], [h2], table.cell(rowspan: 3)[a], [b], [c], [d], [e])';
    await expectDeleted(
      rowspan,
      2,
      '#table(columns: 2, [h1], [h2], table.cell(rowspan: 2)[a], [b], [d], [e])',
      removed: ['c'],
    );
    final refused = delete(rowspan, 1);
    expect(
      refused.reason,
      "This row holds a merged cell: edit the table's source to delete it.",
    );
    expect(refused.source, isNull);
    const colspan =
        '#table(columns: 2, [h1], [h2], table.cell(colspan: 2)[wide], [x], [y])';
    await expectDeleted(
      colspan,
      1,
      '#table(columns: 2, [h1], [h2], [x], [y])',
      removed: ['wide'],
    );
  });

  test('refuses rows outside the grid', () {
    final result = delete(r, 3);
    expect(result.reason, 'There is no such row.');
    expect(result.source, isNull);
  });
}
