import 'package:test/test.dart';
import 'package:anthorum_core/src/table/typst_table.dart';

import 'typst_cli.dart';

const c =
    '#table(\n'
    '  columns: 2,\n'
    '  [*A*], [*B*],\n'
    '  [1], [2],\n'
    '  [3], [4],\n'
    ')';

String replaceOnce(String source, String old, String replacement) =>
    source.replaceFirst(old, replacement);

TypstPatch add(String source, String name) =>
    addTypstColumn(loadTypstTable(source).model!, name);

TypstPatch delete(String source, int column) =>
    deleteTypstColumn(loadTypstTable(source).model!, column);

List<(int, int, String)> placed(String source) {
  final grid = loadTypstTable(source).model!.grid;
  return [
    for (final cell in grid.cells)
      if (cell.child != null)
        (
          cell.row,
          cell.column,
          source.substring(cell.child!.body!.start, cell.child!.body!.end),
        ),
  ];
}

Future<void> expectAccepted(
  TypstPatch result,
  String expected, {
  String? before,
  int Function(int)? columnAfter,
}) async {
  expect(result.reason, isNull);
  expect(result.source, expected);
  final loaded = loadTypstTable(result.source!);
  expect(loaded.reason, isNull);
  expect(loaded.model, isNotNull);
  if (before != null) {
    final old = placed(before);
    final next = placed(result.source!);
    for (final cell in old) {
      if (!next.any((candidate) => candidate.$3 == cell.$3)) continue;
      expect(
        next,
        contains((cell.$1, columnAfter?.call(cell.$2) ?? cell.$2, cell.$3)),
      );
    }
  }
  await expectCompiles(result.source!);
}

void expectRefused(TypstPatch result, String reason) {
  expect(result.reason, reason);
  expect(result.source, isNull);
}

void main() {
  test('appends a column and fills each row', () async {
    await expectAccepted(
      add(c, 'C'),
      replaceOnce(c, 'columns: 2,', 'columns: 3,')
          .replaceFirst('[*B*],\n', '[*B*], [*C*],\n')
          .replaceFirst('[2],\n', '[2], [],\n')
          .replaceFirst('[4],\n', '[4], [],\n'),
      before: c,
    );
    expect(
      add(c, 'C').source,
      '#table(\n  columns: 3,\n  [*A*], [*B*], [*C*],\n  [1], [2], [],\n  [3], [4], [],\n)',
    );
  });

  test('the new names cell is bold only when every names cell is bold', () async {
    const mixed =
        '#table(columns: 3, [Name], [*Qty*], [*Note*], [a], [1], [x])';
    await expectAccepted(
      add(mixed, 'Due'),
      '#table(columns: 4, [Name], [*Qty*], [*Note*], [Due], [a], [1], [x], [])',
      before: mixed,
    );
  });

  test('names cell and escaping; tuple arguments', () async {
    const plain = '#table(columns: 2, [a], [b], [c], [d])';
    await expectAccepted(
      add(plain, 'Q&A #1'),
      '#table(columns: 3, [a], [b], [Q&A \\#1], [c], [d], [])',
      before: plain,
    );
    const tuples =
        '#table(columns: (1fr, 2fr), align: (left, right), [a], [b], [c], [d])';
    await expectAccepted(
      add(tuples, 'N'),
      '#table(columns: (1fr, 2fr, auto), align: (left, right, right), [a], [b], [N], [c], [d], [])',
      before: tuples,
    );
    const trailing = '#table(columns: (1fr, 2fr,), [a], [b])';
    await expectAccepted(
      add(trailing, 'N'),
      '#table(columns: (1fr, 2fr, auto,), [a], [b], [N], [])',
      before: trailing,
    );
    const otherLength =
        '#table(columns: 2, align: (left, center, right), stroke: (x: 1pt), [a], [b])';
    await expectAccepted(
      add(otherLength, 'N'),
      '#table(columns: 3, align: (left, center, right), stroke: (x: 1pt), [a], [b], [N], [])',
      before: otherLength,
    );
  });

  test(
    'adds inside headers and handles short, spanning, and placed rows',
    () async {
      const header = '#table(columns: 2, table.header([h1], [h2]), [a], [b])';
      await expectAccepted(
        add(header, 'H3'),
        '#table(columns: 3, table.header([h1], [h2], [H3]), [a], [b], [])',
        before: header,
      );
      const short = '#table(columns: 2, [a], [b], [c])';
      await expectAccepted(
        add(short, 'N'),
        '#table(columns: 3, [a], [b], [N], [c], [], [])',
        before: short,
      );
      const colspan =
          '#table(columns: 2, [a], [b], table.cell(colspan: 2)[wide])';
      await expectAccepted(
        add(colspan, 'N'),
        '#table(columns: 3, [a], [b], [N], table.cell(colspan: 2)[wide], [])',
        before: colspan,
      );
      const rowspan = '#table(columns: 2, table.cell(rowspan: 2)[a], [b], [c])';
      await expectAccepted(
        add(rowspan, 'N'),
        '#table(columns: 3, table.cell(rowspan: 2)[a], [b], [N], [c], [])',
        before: rowspan,
      );
    },
  );

  test('refuses adding where a row cannot be extended', () {
    expectRefused(
      add('#table(columns: 2, [a], table.cell(x: 1, y: 2)[z])', 'N'),
      "This column could not be added: edit the table's source.",
    );
    expectRefused(
      add('#table([a], [b])', 'N'),
      "This table has no columns: argument: edit its source.",
    );
  });

  test('deletes columns and keeps exact survivors', () async {
    await expectAccepted(
      delete(c, 1),
      replaceOnce(c, 'columns: 2,\n', 'columns: 1,\n')
          .replaceFirst('  [*A*], [*B*],\n', '  [*A*],\n')
          .replaceFirst('  [1], [2],\n', '  [1],\n')
          .replaceFirst('  [3], [4],\n', '  [3],\n'),
      before: c,
    );
    final three =
        '#table(\n'
        '  columns: 3,\n'
        '  [*A*], [*B*], [*C*],\n'
        '  [1], [2], [3],\n'
        ')';
    for (final entry in <(int, String)>[
      (2, '#table(\n  columns: 2,\n  [*A*], [*B*],\n  [1], [2],\n)'),
      (1, '#table(\n  columns: 2,\n  [*A*], [*C*],\n  [1], [3],\n)'),
      (0, '#table(\n  columns: 2,\n  [*B*], [*C*],\n  [2], [3],\n)'),
    ]) {
      await expectAccepted(
        delete(three, entry.$1),
        entry.$2,
        before: three,
        columnAfter: (column) => column < entry.$1 ? column : column - 1,
      );
    }
  });

  test('deletes tuple entries and matching table-level tuples', () async {
    const source =
        '#table(columns: (1fr, 2fr, 3fr), align: (left, center, right), [a], [b], [c])';
    await expectAccepted(
      delete(source, 1),
      '#table(columns: (1fr, 3fr), align: (left, right), [a], [c])',
      before: source,
      columnAfter: (column) => column < 1 ? column : column - 1,
    );
  });

  test('deletes covered cells, spanning cells, and header cells', () async {
    const colspan =
        '#table(columns: 3, [a], [b], [c], table.cell(colspan: 2)[wide], [x])';
    await expectAccepted(
      delete(colspan, 2),
      '#table(columns: 2, [a], [b], table.cell(colspan: 2)[wide])',
      before: colspan,
      columnAfter: (column) => column < 2 ? column : column - 1,
    );
    await expectAccepted(
      delete(colspan, 0),
      '#table(columns: 2, [b], [c], table.cell(colspan: 1)[wide], [x])',
      before: colspan,
      // 'wide' starts in column 0 and stays there with colspan 1.
      columnAfter: (column) => column == 0 ? 0 : column - 1,
    );
    await expectAccepted(
      delete(colspan, 1),
      '#table(columns: 2, [a], [c], table.cell(colspan: 1)[wide], [x])',
      before: colspan,
      columnAfter: (column) => column < 1 ? column : column - 1,
    );
    const rowspan = '#table(columns: 2, table.cell(rowspan: 2)[a], [b], [c])';
    await expectAccepted(
      delete(rowspan, 0),
      '#table(columns: 1, [b], [c])',
      before: rowspan,
      columnAfter: (column) => column < 0 ? column : column - 1,
    );
    const header = '#table(columns: 2, table.header([h1], [h2]), [a], [b])';
    await expectAccepted(
      delete(header, 1),
      '#table(columns: 1, table.header([h1]), [a])',
      before: header,
      columnAfter: (column) => column < 1 ? column : column - 1,
    );
  });

  test(
    'refuses deleting the last, missing, or structurally uneditable column',
    () {
      expectRefused(
        delete('#table(columns: 1, [a], [b])', 0),
        'A table needs at least one column.',
      );
      expectRefused(
        delete('#table(columns: 2, [a], [b])', 2),
        'There is no such column.',
      );
      expectRefused(
        delete('#table(columns: 3, [a], table.cell(x: 2, y: 1)[z])', 0),
        "This column could not be deleted: edit the table's source.",
      );
    },
  );

  // W58.14: found on a vault copy (21 tables): a per-column align function
  // indexes a tuple by column, so the added column breaks the compile.
  test(
    'a column-indexed align function grows and shrinks with the columns',
    () async {
      const source =
          '#table(columns: 2, align: (x, y) => (left, right).at(x), [a], [b])';
      final added = addTypstColumn(loadTypstTable(source).model!, 'zz');
      expect(added.source, contains('(left, right, right).at(x)'));
      await expectCompiles(added.source!);
      final deleted = deleteTypstColumn(loadTypstTable(source).model!, 0);
      expect(deleted.source, contains('(right,).at(x)'));
      await expectCompiles(deleted.source!);
    },
  );

  test(
    'add column on a table with a column-indexed align function refuses or compiles',
    () async {
      const source =
          '#table(columns: 2, align: (x, y) => (left, right).at(x), [a], [b])';
      final result = addTypstColumn(loadTypstTable(source).model!, 'zz');
      if (result.source != null) await expectCompiles(result.source!);
    },
  );

  // W58.14: the align function's column parameter is not always called `x`.
  test(
    'add column with a differently named align parameter refuses or compiles',
    () async {
      const source =
          '#table(columns: 3, align: (col, row) => (left, left, right,).at(col), [a], [b], [c])';
      final result = addTypstColumn(loadTypstTable(source).model!, 'zz');
      expect(result.source, contains('(left, left, right, right,).at(col)'));
      await expectCompiles(result.source!);
      // A row-indexed function is not a column tuple: left as written.
      const byRow =
          '#table(columns: 2, align: (col, row) => (left, right).at(row), [a], [b], [c], [d])';
      expect(
        addTypstColumn(loadTypstTable(byRow).model!, 'zz').source,
        anyOf(isNull, contains('(left, right).at(row)')),
      );
    },
  );

  // W58.14: found on a vault copy: deleting the last column left `(left,,)`.
  test(
    'delete last column of a two-entry align tuple with a trailing comma compiles',
    () async {
      const source =
          '#table(columns: 2, align: (x, y) => (left, right,).at(x), [a], [b])';
      final model = loadTypstTable(source).model!;
      final result = deleteTypstColumn(model, model.grid.columns - 1);
      expect(result.source, contains('(left,).at(x)'));
      await expectCompiles(result.source!);
      final first = deleteTypstColumn(model, 0);
      expect(first.source, contains('(right,).at(x)'));
      await expectCompiles(first.source!);
    },
  );
}
