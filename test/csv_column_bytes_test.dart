import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/table/csv_table_source.dart';
import 'package:anthorum_core/src/storage.dart';
import 'package:anthorum_core/table.dart';

// T64: adding, renaming or deleting a column touches only that field; every
// other byte of the file (BOM, line endings, blank lines, quotes, a missing
// final newline, short records) stays as written.
void main() {
  late Directory root;
  late LocalVaultStorage storage;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('csv-column-bytes-');
    storage = LocalVaultStorage(root);
  });
  tearDown(() => root.delete(recursive: true));

  // BOM, LF and CRLF lines, a blank line, an unneeded quote, a quoted field
  // with a comma, a doubled quote and a line break, a short record, and no
  // final newline.
  const original =
      '﻿Name,"Age",City\n'
      'Ann,30,Lisbon\r\n'
      '\n'
      '"Smith, B","say ""hi""","two\nlines"\r\n'
      'Short,1\n'
      'Zed,9,"Porto"';

  Future<String> apply(
    String text,
    TableChanges Function(TableData data) change,
  ) async {
    await storage.writeBytes('t.csv', utf8.encode(text));
    final source = CsvTableSource(storage: storage, path: 't.csv');
    final data = await source.load();
    expect(await source.save(change(data)), SaveResult.saved);
    final bytes = await storage.readBytes('t.csv');
    // `utf8.decode` drops a leading BOM, so put it back to compare it.
    final bom = bytes.length > 2 && bytes[0] == 0xEF && bytes[1] == 0xBB;
    return '${bom ? '\uFEFF' : ''}${utf8.decode(bytes)}';
  }

  List<String> names(TableData data) => [for (final c in data.columns) c.name];

  test('rename changes only that header field', () async {
    final out = await apply(original, (data) {
      final header = names(data)..[1] = 'Years';
      return TableChanges(header: header, allRows: data.rows);
    });
    expect(
      out,
      '﻿Name,Years,City\n'
      'Ann,30,Lisbon\r\n'
      '\n'
      '"Smith, B","say ""hi""","two\nlines"\r\n'
      'Short,1\n'
      'Zed,9,"Porto"',
    );
  });

  test('rename to a name that needs quotes quotes only that field', () async {
    final out = await apply(original, (data) {
      final header = names(data)..[0] = 'Full, name';
      return TableChanges(header: header, allRows: data.rows);
    });
    expect(out.startsWith('﻿"Full, name","Age",City\n'), isTrue);
    expect(
      out.substring(out.indexOf('\n')),
      original.substring(original.indexOf('\n')),
    );
  });

  test('add appends one empty field to the header and every record', () async {
    final out = await apply(original, (data) {
      final rows = [
        for (final row in data.rows) [...row, ''],
      ];
      return TableChanges(header: [...names(data), 'Note'], allRows: rows);
    });
    expect(
      out,
      '﻿Name,"Age",City,Note\n'
      'Ann,30,Lisbon,\r\n'
      '\n'
      '"Smith, B","say ""hi""","two\nlines",\r\n'
      'Short,1,\n'
      'Zed,9,"Porto",',
    );
  });

  test('delete removes the field and one adjacent separator', () async {
    for (final (index, expected) in [
      (
        0,
        '﻿"Age",City\n'
            '30,Lisbon\r\n'
            '\n'
            '"say ""hi""","two\nlines"\r\n'
            '1\n'
            '9,"Porto"',
      ),
      (
        1,
        '﻿Name,City\n'
            'Ann,Lisbon\r\n'
            '\n'
            '"Smith, B","two\nlines"\r\n'
            'Short\n'
            'Zed,"Porto"',
      ),
      (
        2,
        '﻿Name,"Age"\n'
            'Ann,30\r\n'
            '\n'
            '"Smith, B","say ""hi"""\r\n'
            'Short,1\n'
            'Zed,9',
      ),
    ]) {
      final out = await apply(original, (data) {
        final header = names(data)..removeAt(index);
        final rows = [
          for (final row in data.rows) [...row]..removeAt(index),
        ];
        return TableChanges(header: header, allRows: rows);
      });
      expect(out, expected, reason: 'delete column $index');
    }
  });

  test('a plain LF file with a final newline stays plain', () async {
    const text = 'a,b\n1,2\n3,4\n';
    final out = await apply(text, (data) {
      final rows = [
        for (final row in data.rows) [...row, ''],
      ];
      return TableChanges(header: [...names(data), 'c'], allRows: rows);
    });
    expect(out, 'a,b,c\n1,2,\n3,4,\n');
  });

  test('a CRLF file and a header-only file without a newline', () async {
    final crlf = await apply('a;b\r\n1;2\r\n', (data) {
      final rows = [
        for (final row in data.rows) [...row]..removeAt(0),
      ];
      return TableChanges(header: ['b'], allRows: rows);
    });
    expect(crlf, 'b\r\n2\r\n');
    final headerOnly = await apply('a,b', (data) {
      return TableChanges(header: ['a', 'b', 'c'], allRows: const []);
    });
    expect(headerOnly, 'a,b,c');
  });

  test('deleting one of two same-named columns removes that one', () async {
    final out = await apply('x,x,y\n1,2,3\n', (data) {
      final rows = [
        for (final row in data.rows) [...row]..removeAt(1),
      ];
      return TableChanges(header: ['x', 'y'], allRows: rows);
    });
    expect(out, 'x,y\n1,3\n');
  });
}
