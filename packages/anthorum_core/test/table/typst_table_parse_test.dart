import 'package:test/test.dart';
import 'package:anthorum_core/table.dart';

String at(String source, TypstRange r) => source.substring(r.start, r.end);

void main() {
  group('parseTypstTable', () {
    test('parses arguments, cells and source ranges', () {
      const source = '#table(\n  columns: 3,\n  [a], [b], [c],\n)';
      final result = parseTypstTable(source);
      expect(result.reason, isNull);
      final table = result.table!;
      expect(table.columns, 3);
      expect(at(source, table.columnsValue!), '3');
      expect(table.columnEntries, isNull);
      expect(table.args.map((a) => a.name), ['columns']);
      expect(at(source, table.args.single.range), 'columns: 3');
      expect(at(source, table.range), source);
      expect(
        table.children.map((c) => c.kind),
        everyElement(TypstChildKind.cell),
      );
      expect(table.children.map((c) => at(source, c.range)), [
        '[a]',
        '[b]',
        '[c]',
      ]);
      expect(table.children.map((c) => at(source, c.body!)), ['a', 'b', 'c']);
    });

    test('parses tuple columns and named arguments', () {
      const source = '#table(columns: (1fr, 2fr,), stroke: none, [a], [b])';
      final table = parseTypstTable(source).table!;
      expect(table.columns, 2);
      expect(at(source, table.columnsValue!), '(1fr, 2fr,)');
      expect(table.columnEntries!.map((r) => at(source, r)), ['1fr', '2fr']);
      expect(table.args.map((a) => a.name), ['columns', 'stroke']);
      expect(at(source, table.args[1].value), 'none');
      expect(table.args[1].entries, isNull);
    });

    test('defaults columns when absent', () {
      for (final source in ['#table([a], [b])', '#table(stroke: none, [a])']) {
        final table = parseTypstTable(source).table!;
        expect(table.columns, 1);
        expect(table.columnsValue, isNull);
        expect(table.children, hasLength(source.contains('[b]') ? 2 : 1));
      }
    });

    test(
      'accepts surrounding whitespace and a list marker, rejects trailing text and non-tables',
      () {
        for (final source in [
          '- #table(columns: 1, [a])',
          '\n  #table(columns: 1, [a])\n',
        ]) {
          final result = parseTypstTable(source);
          expect(result.reason, isNull);
          expect(at(source, result.table!.range), '#table(columns: 1, [a])');
        }
        for (final source in [
          '#table(columns: 1, [a])x',
          '#grid(columns: 1, [a])',
          'plain text',
        ]) {
          final result = parseTypstTable(source);
          expect(result.table, isNull);
          expect(result.reason, 'This is not a #table(...).');
        }
      },
    );

    test('parses table child calls and their arguments', () {
      const source =
          '#table(columns: 2, table.header(repeat: false, [h1], [h2]), table.cell(colspan: 2)[b], table.cell(rowspan: 2, [c]), table.hline(stroke: 1pt), table.footer([f1], [f2]))';
      final table = parseTypstTable(source).table!;
      expect(table.children.map((c) => c.kind), [
        TypstChildKind.header,
        TypstChildKind.cell,
        TypstChildKind.cell,
        TypstChildKind.hline,
        TypstChildKind.footer,
      ]);
      final header = table.children[0];
      expect(
        at(source, header.range),
        'table.header(repeat: false, [h1], [h2])',
      );
      expect(header.args.map((a) => a.name), ['repeat']);
      expect(at(source, header.args.single.value), 'false');
      expect(header.body, isNull);
      expect(header.children.map((c) => at(source, c.body!)), ['h1', 'h2']);
      final colspan = table.children[1];
      expect(at(source, colspan.range), 'table.cell(colspan: 2)[b]');
      expect(colspan.args.map((a) => a.name), ['colspan']);
      expect(at(source, colspan.args.single.value), '2');
      expect(at(source, colspan.body!), 'b');
      final rowspan = table.children[2];
      expect(at(source, rowspan.range), 'table.cell(rowspan: 2, [c])');
      expect(rowspan.args.map((a) => a.name), ['rowspan']);
      expect(at(source, rowspan.body!), 'c');
      expect(table.children[3].args.map((a) => a.name), ['stroke']);
      expect(table.children[3].body, isNull);
      expect(table.children[4].children, hasLength(2));
    });

    test('leaves comments and trivia outside child ranges', () {
      const source =
          '#table(columns: 2, // two ]) cols\n  [a], /* x, ] */ [b], // end\n)';
      final table = parseTypstTable(source).table!;
      expect(table.columns, 2);
      expect(table.children.map((c) => at(source, c.range)), ['[a]', '[b]']);
    });

    test('handles nested brackets, escapes, strings and empty content', () {
      for (final pair in <String, String>{
        '#table([a [b] c])': 'a [b] c',
        r'#table([a \] b])': r'a \] b',
        '#table([#link("x]y")[z]])': '#link("x]y")[z]',
        '#table([])': '',
      }.entries) {
        final source = pair.key;
        final body = parseTypstTable(source).table!.children.single.body!;
        expect(at(source, body), pair.value);
        if (pair.value.isEmpty) expect(body.start, body.end);
      }
      const source = '#table(table.cell(fill: rgb("a)b"), [x]))';
      final cell = parseTypstTable(source).table!.children.single;
      expect(at(source, cell.args.single.value), 'rgb("a)b")');
      expect(at(source, cell.body!), 'x');
    });

    test('refuses spreads and code children', () {
      const spread =
          'This table builds cells with a spread (..): edit its source.';
      const code =
          'This table has a cell that is code, not [content]: edit its source.';
      for (final source in [
        '#table(columns: 2, ..rows)',
        '#table(columns: 2, table.header([h], ..rows))',
      ]) {
        expect(parseTypstTable(source), (table: null, reason: spread));
      }
      for (final source in [
        '#table(columns: 2, [a], cellb)',
        '#table(columns: 2, [a] + [b])',
        '#table(columns: 1, "text")',
        '#table(columns: 1, table.foo([a]))',
      ]) {
        expect(parseTypstTable(source), (table: null, reason: code));
      }
    });

    test('refuses dynamic or invalid columns', () {
      const reason =
          'This table has columns: that is not a number or a list of sizes: edit its source.';
      for (final source in [
        '#table(columns: (1fr,) * 3, [a])',
        '#table(columns: n, [a])',
        '#table(columns: 0, [a])',
        '#table(columns: auto, [a])',
      ]) {
        expect(parseTypstTable(source), (table: null, reason: reason));
      }
    });

    test('refuses malformed cell bodies and nonliteral spans or positions', () {
      const bodyReason =
          'This table has a cell whose body is not [content]: edit its source.';
      const numberReason =
          'This table has a cell span or position that is not a number: edit its source.';
      for (final source in [
        '#table(table.cell(colspan: 2))',
        '#table(table.cell(x: 1, "text"))',
      ]) {
        expect(parseTypstTable(source), (table: null, reason: bodyReason));
      }
      for (final source in [
        '#table(table.cell(colspan: n)[b])',
        '#table(table.cell(rowspan: n)[b])',
        '#table(table.cell(x: n)[b])',
        '#table(table.cell(y: n)[b])',
      ]) {
        expect(parseTypstTable(source), (table: null, reason: numberReason));
      }
    });

    test('refuses an unclosed table', () {
      expect(parseTypstTable('#table(columns: 2, [a]'), (
        table: null,
        reason: 'This table is not closed: edit its source.',
      ));
    });
  });
}
