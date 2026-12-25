import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/table.dart';

void main() {
  final original = File(
    '../../test/fixtures/students_fake.csv',
  ).readAsStringSync();

  test('parses the students fixture', () {
    final document = CsvDocument.parse(original);

    expect(document.header, hasLength(15));
    expect(document.header.take(3), [
      'First name',
      'Last name',
      'Student number',
    ]);
    expect(document.rows, hasLength(300));
    expect(document.rows[0][0], 'Tiago');
    expect(document.rows[0][2], '20255168');
    expect(document.rows[0][14], contains('\n'));
  });

  test('no-op serialization preserves every byte', () {
    expect(CsvDocument.parse(original).toText(), original);
  });

  test('editing a row leaves the surrounding text unchanged', () {
    final document = CsvDocument.parse(original);
    final changed = [...document.rows[5]]..[0] = 'Changed';
    final result = document.toText(edits: {5: changed});

    final rowText = encodeCsvRow(document.rows[5], document.dialect);
    final rowStart = original.indexOf(rowText);
    expect(rowStart, isNot(-1));
    final before = original.substring(0, rowStart);
    final after = original.substring(rowStart + rowText.length);
    expect(result.startsWith(before), isTrue);
    expect(result.endsWith(after), isTrue);
    expect(CsvDocument.parse(result).rows[5], changed);
  });

  test('deletes one row and appends a row using the file line ending', () {
    final document = CsvDocument.parse(original);
    final deleted = document.toText(deleted: {3});
    expect(CsvDocument.parse(deleted).rows, hasLength(299));
    expect(CsvDocument.parse(deleted).rows, [
      ...document.rows.take(3),
      ...document.rows.skip(4),
    ]);

    final addedRow = [...document.rows.last];
    addedRow[0] = 'Appended';
    final appended = document.toText(added: [addedRow]);
    expect(CsvDocument.parse(appended).rows.last, addedRow);
    expect(
      appended,
      endsWith(
        '${encodeCsvRow(addedRow, document.dialect)}${document.dialect.eol}',
      ),
    );
  });

  test('preserves semicolon dialect, CRLF, and leading BOM', () {
    const text = '\uFEFFname;note\r\nAna;"line 1\r\nline 2"\r\n';
    final document = CsvDocument.parse(text);

    expect(document.dialect.delimiter, ';');
    expect(document.dialect.eol, '\r\n');
    expect(document.dialect.bom, isTrue);
    expect(document.toText(), text);
  });

  test('quoted newline survives an edit and unclosed quotes are rejected', () {
    const text = 'name,note\nAna,"old\ntext"\n';
    final document = CsvDocument.parse(text);
    final changed = [...document.rows.single]..[1] = 'a "quote"\nand newline';
    final result = document.toText(edits: {0: changed});

    expect(CsvDocument.parse(result).rows.single, changed);
    expect(
      () => CsvDocument.parse('name,note\nAna,"unfinished'),
      throwsFormatException,
    );
  });

  test(
    'CSV row encoding quotes delimiters and line breaks and doubles quotes',
    () {
      const dialect = CsvDialect();
      expect(
        encodeCsvRow(['plain', 'a,b', 'a"b', 'a\rb', 'a\nb'], dialect),
        'plain,"a,b","a""b","a\rb","a\nb"',
      );
    },
  );

  test('edited row keeps its own line ending in a mixed file', () {
    const text = 'a,b\r\n1,2\n3,4\r\n';
    final doc = CsvDocument.parse(text);
    expect(
      doc.toText(
        edits: {
          0: ['x', 'y'],
        },
      ),
      'a,b\r\nx,y\n3,4\r\n',
    );
  });

  test('many rows added to a file without a last line end', () {
    final document = CsvDocument.parse('a,b\n1,2');
    final added = [for (var i = 0; i < 20000; i++) ['$i', 'x']];
    final text = document.toText(added: added);
    expect(text, startsWith('a,b\n1,2\n0,x\n1,x\n'));
    expect(CsvDocument.parse(text).rows, hasLength(20001));
  });

  test('short and blank rows are padded to the header length', () {
    final doc = CsvDocument.parse('a,b,c\n1\n\n4,5,6\n');
    expect(doc.rows, [
      ['1', '', ''],
      ['', '', ''],
      ['4', '5', '6'],
    ]);
    expect(doc.toText(), 'a,b,c\n1\n\n4,5,6\n');
  });

  test('text after a closing quote is kept, not an error', () {
    final doc = CsvDocument.parse('a,b\n"x" ,y\n');
    expect(doc.rows.single, ['x ', 'y']);
    expect(doc.toText(), 'a,b\n"x" ,y\n');
  });
}
