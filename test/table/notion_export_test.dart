// ignore_for_file: avoid_print -- this opt-in check reports column types.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/table.dart';

// Opt-in local check on a real Notion export. Prints only file names, column
// names and detected types. Never print or copy cell values.
void main() {
  final dirPath = Platform.environment['NOTION_EXPORT_DIR'];

  test(
    'Notion CSV exports round-trip byte-identically and detect types',
    () {
      final dir = Directory(dirPath!);
      final files = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.csv'))
          .where((f) => !f.path.endsWith('_all.csv'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      expect(files, isNotEmpty, reason: 'no CSV files in NOTION_EXPORT_DIR');

      String? researchersEmailType;
      for (final file in files) {
        final name = file.uri.pathSegments.last;
        final text = file.readAsStringSync();
        final doc = CsvDocument.parse(text);
        // Boolean, not expect(string, string): a mismatch diff would print cells.
        expect(doc.toText() == text, isTrue, reason: '$name is not byte-identical');

        print('FILE $name');
        final rows = doc.rows;
        for (var i = 0; i < doc.header.length; i++) {
          final column = doc.header[i];
          final type = detectColumnType([for (final row in rows) row[i]]);
          print('  COLUMN "$column" type=${type.name}');
          if (name.contains('Researchers') && column == 'Email') {
            researchersEmailType = type.name;
          }
        }
      }

      expect(
        researchersEmailType,
        'email',
        reason: 'Researchers file must have an Email column detected as email',
      );
    },
    skip: dirPath == null ? 'set NOTION_EXPORT_DIR to run' : false,
  );
}
