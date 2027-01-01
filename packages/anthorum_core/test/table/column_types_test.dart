import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/table.dart';

void main() {
  final original = File(
    '../../test/fixtures/students_fake.csv',
  ).readAsStringSync();

  test('detects the student fixture column types', () {
    final document = CsvDocument.parse(original);
    final expected = <String, ColumnType>{
      'First name': ColumnType.text,
      'Last name': ColumnType.text,
      'Student number': ColumnType.text,
      'Email': ColumnType.email,
      'Birth date': ColumnType.date,
      'Course': ColumnType.select,
      'Year': ColumnType.select,
      'Status': ColumnType.select,
      'Tags': ColumnType.multiSelect,
      'Scholarship holder': ColumnType.checkbox,
      'Average grade': ColumnType.number,
      'Advisor': ColumnType.relation,
      'First instruction day': ColumnType.date,
      'Last instruction day': ColumnType.date,
      'Notes': ColumnType.text,
    };

    for (final entry in expected.entries) {
      final column = document.header.indexOf(entry.key);
      expect(column, isNot(-1), reason: 'missing ${entry.key} column');
      expect(
        detectColumnType(document.rows.map((row) => row[column]).toList()),
        entry.value,
        reason: entry.key,
      );
    }
  });

  test('parses supported table date formats', () {
    final expected = DateTime(2026, 1, 19);
    expect(parseTableDate('19 January 2026'), expected);
    expect(parseTableDate('2026-01-19'), expected);
    expect(parseTableDate('19/01/2026'), expected);
    expect(parseTableDate('x'), isNull);
  });

  test('formats dates using the column convention', () {
    expect(
      formatTableDate(DateTime(2003, 2, 1), ['9 August 2007']),
      '1 February 2003',
    );
  });

  test('parses linked and plain relations', () {
    expect(
      parseRelation('Prof. Rita Cardoso (https://www.notion.so/x?pvs=21)'),
      (name: 'Prof. Rita Cardoso', link: 'https://www.notion.so/x?pvs=21'),
    );
    expect(parseRelation('Ana'), (name: 'Ana', link: null));
  });

  test('compares cells according to their type', () {
    expect(compareCells('9.5', '10.1', ColumnType.number), lessThan(0));
    expect(
      compareCells('1 February 2003', '9 August 2007', ColumnType.date),
      lessThan(0),
    );
    expect(compareCells('', 'anything', ColumnType.text), greaterThan(0));
    expect(compareCells('alpha', 'BRAVO', ColumnType.text), lessThan(0));
  });

  test('splits and joins multi-select values', () {
    expect(splitMultiSelect('a, b'), ['a', 'b']);
    expect(splitMultiSelect(''), isEmpty);
    expect(joinMultiSelect(['a', 'b']), 'a, b');
  });

  test('a value with a line break stays one value', () {
    for (final values in [
      ['one\ntwo', 'c'],
      ['one\ntwo'],
      ['x, y\nz', 'c'],
    ]) {
      expect(splitMultiSelect(joinMultiSelect(values)), values);
    }
  });

  test('very long integer IDs stay text and do not throw', () {
    expect(
      detectColumnType([
        '1234567890123456789012345',
        '9234567890123456789012345',
      ]),
      ColumnType.text,
    );
  });
}
