import 'package:test/test.dart';
import 'package:anthorum_core/src/table/typst_table.dart';

import 'typst_cli.dart';

const t =
    '#table(\n'
    '  columns: 3,\n'
    '  [*Item*], [*Owner*], [Notes],\n'
    '  [Loan], [Marta], [Promised _back_ by Friday],\n'
    '  [Scans], [Rui],\n'
    ')';

TypstPatch patch(String source, int row, int column, String text) {
  final model = loadTypstTable(source).model!;
  return patchTypstCellText(model, row, column, text);
}

String replaceOnce(String source, String old, String replacement) =>
    source.replaceFirst(old, replacement);

Future<void> expectAccepted(
  String source,
  String expected,
  int row,
  int column,
  String text, {
  bool shows = true,
}) async {
  final result = patch(source, row, column, text);
  expect(result.reason, isNull);
  expect(result.source, expected);
  final loaded = loadTypstTable(result.source!);
  expect(loaded.reason, isNull);
  final cell = loaded.model!.grid.cells.singleWhere(
    (cell) =>
        cell.row <= row &&
        row < cell.row + cell.rowSpan &&
        cell.column <= column &&
        column < cell.column + cell.colSpan,
  );
  expect(cell.child, isNotNull);
  final body = result.source!.substring(
    cell.child!.body!.start,
    cell.child!.body!.end,
  );
  // Rich text is written as typed, so its display text differs from it.
  if (shows) expect(typstCellText(body).text, text);
  await expectCompiles(result.source!);
}

void main() {
  test('slashes typed in a cell are not a comment', () async {
    await expectAccepted(
      t,
      replaceOnce(t, '[Rui]', r'[see \// later]'),
      2,
      1,
      'see // later',
    );
  });

  test('patches one cell while preserving all other source bytes', () async {
    await expectAccepted(
      t,
      replaceOnce(t, '[Loan]', r'[Fish \#1]'),
      1,
      0,
      'Fish #1',
    );
    await expectAccepted(
      t,
      replaceOnce(t, '[*Owner*]', '[*Boss*]'),
      0,
      1,
      'Boss',
    );
    await expectAccepted(t, replaceOnce(t, '[*Item*]', '[]'), 0, 0, '');
    await expectAccepted(
      t,
      replaceOnce(t, '[Promised _back_ by Friday]', '[Promised *soon*]'),
      1,
      2,
      'Promised *soon*',
      shows: false,
    );
    await expectAccepted(
      t,
      replaceOnce(t, '[Promised _back_ by Friday]', '[Done #1]'),
      1,
      2,
      'Done #1',
      shows: false,
    );
    await expectAccepted(
      t,
      replaceOnce(t, '[Promised _back_ by Friday]', r'[a \] b]'),
      1,
      2,
      r'a \] b',
      shows: false,
    );
  });

  test('refuses rich text that cannot stay in one cell', () {
    for (final text in ['a [b', 'a ] b', '(x', 'say "hi']) {
      final result = patch(t, 1, 2, text);
      expect(
        result.reason,
        'The text has an unclosed bracket, parenthesis, brace or quote.',
      );
      expect(result.source, isNull);
    }
    final trailingSlash = patch(t, 1, 2, 'end\\');
    expect(trailingSlash.reason, 'The text ends with a lone backslash.');
    expect(trailingSlash.source, isNull);
  });

  test('fills a group flow slot and escapes plain text', () async {
    final expected = replaceOnce(t, '[Rui],\n)', '[Rui], [x],\n)');
    await expectAccepted(t, expected, 2, 2, 'x');
    await expectAccepted(
      t,
      replaceOnce(
        t,
        '[Rui],\n)',
        r'[Rui], [a\#b],'
            '\n'
            ')',
      ),
      2,
      2,
      'a#b',
    );
  });

  test('uses a positioned table.cell for a non-next filler slot', () async {
    const source = '#table(columns: 3, [a])';
    await expectAccepted(
      source,
      '#table(columns: 3, [a], table.cell(x: 2, y: 0)[x])',
      0,
      2,
      'x',
    );
    await expectAccepted(source, '#table(columns: 3, [a], [x])', 0, 1, 'x');

    const withFooter = '#table(columns: 3, [a], table.footer([f]))';
    await expectAccepted(
      withFooter,
      '#table(columns: 3, [a], table.cell(x: 2, y: 0)[x], table.footer([f]))',
      0,
      2,
      'x',
    );
  });

  test('fills header and footer slots inside their calls', () async {
    const header = '#table(columns: 2, table.header([h1]), [a], [b])';
    await expectAccepted(
      header,
      '#table(columns: 2, table.header([h1], [H2]), [a], [b])',
      0,
      1,
      'H2',
    );
    const footer = '#table(columns: 2, [a], [b], table.footer([f1]))';
    await expectAccepted(
      footer,
      '#table(columns: 2, [a], [b], table.footer([f1], [F]))',
      1,
      1,
      'F',
    );
  });

  test('edits the cell covering a slot', () async {
    const source = '#table(columns: 3, [a], table.cell(colspan: 2)[b])';
    await expectAccepted(
      source,
      '#table(columns: 3, [a], table.cell(colspan: 2)[B])',
      0,
      2,
      'B',
    );
  });

  test('refuses slots outside the grid', () {
    for (final (row, column) in [(9, 9), (-1, 0), (0, -1)]) {
      final result = patch(t, row, column, 'x');
      expect(result.reason, 'There is no such cell.');
      expect(result.source, isNull);
    }
  });

  // W58.14: a no-op patch (the cell's own display text) must return the source
  // byte for byte. Found on a vault copy; each body below breaks it.
  group('no-op patch of a plain cell returns the source', () {
    const bodies = <String, List<String>>{
      'whitespace around the body': [' a '],
      'escape the display text keeps but the writer doubles': [
        r'a\:b',
        r'a\.b',
        r'a\,b',
        r'a\;b',
        r'a\!b',
        r'a\?b',
        r'a\%b',
        r'a\&b',
        r'a\|b',
        r'a\(b',
        r'a\)b',
        r'a\{b',
        r'a\}b',
        r'a\"b',
        r'\u{41}',
      ],
      'escape the reader drops and the writer does not restore': [
        r'a\/b',
        r'a\=b',
        r'a\+b',
        r'a\~b',
        r'a\>b',
        r'a\-b',
        r'5 \- 3',
      ],
      'bare character the writer escapes': ['a<b', 'a@b', 'a`b', 'a*b', 'a_b'],
    };
    for (final entry in bodies.entries) {
      for (final body in entry.value) {
        test('${entry.key}: [$body]', () {
          final source = '#table(columns: 1, [$body])';
          final text = typstCellText(body);
          expect(text.plain, isTrue);
          expect(patch(source, 0, 0, text.text).source, source);
        });
      }
    }
  });

  test('a line break `\\ ` makes the cell rich; a no-op keeps it', () {
    const source = r'#table(columns: 1, [a\ b])';
    final text = typstCellText(r'a\ b');
    expect(text.plain, isFalse);
    expect(text.text, r'a\ b');
    expect(patch(source, 0, 0, text.text).source, source);
  });

  test('display text drops escape backslashes and decodes unicode escapes', () {
    expect(typstCellText(r'a\:b').text, 'a:b');
    expect(typstCellText(r'a\#b').text, 'a#b');
    expect(typstCellText(r'\u{41}').text, 'A');
    expect(typstCellText(r'a\\b').text, r'a\b');
  });

  test('an edited plain cell is escaped so it shows what was typed', () async {
    const source = r'#table(columns: 1, [a\:b])';
    final result = patch(source, 0, 0, 'a#c');
    expect(result.source, r'#table(columns: 1, [a\#c])');
    await expectCompiles(result.source!);
  });

  group(
    'a cell that is one link or emphasis call (first column of vault tables)',
    () {
      test('shows the link text, not the markup', () {
        expect(
          typstCellText('#tylog.ref-note("obs-1")[Access Modifier]').text,
          'Access Modifier',
        );
        expect(
          typstCellText(r'#tylog.date-ref("2023-09-19")[2023\-09\-19]').text,
          '2023-09-19',
        );
      });

      test('is inline-editable: the text changes, the link stays', () async {
        const source =
            '#table(columns: 2, [#tylog.ref-note("obs-1")[HLSL]], [x])';
        expect(typstCellWrapper('#tylog.ref-note("obs-1")[HLSL]'), isNotNull);
        final result = patch(source, 0, 0, 'HLSL #2');
        expect(
          result.source,
          r'#table(columns: 2, [#tylog.ref-note("obs-1")[HLSL \#2]], [x])',
        );
        await typstCompiles(result.source!);
      });

      test('#strong keeps its wrapper', () async {
        const source = r'#table(columns: 1, [#strong[Grelhada\/Churrasco:]])';
        final result = patch(source, 0, 0, 'Grelhada:');
        expect(result.source, '#table(columns: 1, [#strong[Grelhada:]])');
        await expectCompiles(result.source!);
      });

      test('a wrapper around markup or with text after it is not one', () {
        expect(typstCellWrapper('#strong[a #emph[b]]'), isNull);
        expect(typstCellWrapper('#strong[a] b'), isNull);
        expect(typstCellWrapper('#image("a.png")'), isNull);
      });

      test('its source typed in the rich-cell editor is written as typed', () {
        // The table screen edits such a cell as Typst source: keeping the
        // wrapper around it wrote `#strong[\#strong\[4\]]`.
        final model = loadTypstTable('#table(columns: 1, [#strong[3]])').model!;
        expect(
          patchTypstCellText(model, 0, 0, '#strong[4]', asSource: true).source,
          '#table(columns: 1, [#strong[4]])',
        );
        expect(
          patchTypstCellText(model, 0, 0, '#strong[4', asSource: true).source,
          isNull,
        );
        // The same words without the markup.
        expect(
          patchTypstCellText(model, 0, 0, '3', asSource: true).source,
          '#table(columns: 1, [3])',
        );
      });
    },
  );
}
