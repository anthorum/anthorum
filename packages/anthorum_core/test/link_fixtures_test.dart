import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/scanner.dart';

void main() {
  final fixtures = File('../../spec/fixtures/links/cases.jsonl')
      .readAsLinesSync()
      .where((line) => line.trim().isNotEmpty)
      .map((line) => jsonDecode(line) as Map<String, dynamic>)
      .where((row) => row.containsKey('typ'))
      .toList();

  for (final row in fixtures) {
    final name = row['name'] as String;
    test(name, () {
      final source =
          '#import "/_system/tylog.typ" as tylog\n'
          '#show: tylog.note.with(id: "fixture", title: "Fixture", kind: "note")\n\n'
          '${row['typ'] as String}';
      final actual = scanNote(
        'notes/fixture.typ',
        source,
      ).outgoingLinks.toList()..sort();
      final expected =
          ((row['links'] as List<dynamic>?) ?? const <dynamic>[])
              .cast<String>()
              .toList()
            ..sort();
      final matches = _sameList(actual, expected);
      final todo = row['todo'] as String?;
      final known = row['known'] == true;

      if (todo != null) {
        expect(
          matches,
          isFalse,
          reason: 'todo $todo now passes; remove the todo tag',
        );
      } else if (known && matches) {
        print('known fixture now passes: $name');
      } else if (!known) {
        expect(actual, expected);
      }
    });
  }
}

bool _sameList(List<String> left, List<String> right) {
  if (left.length != right.length) return false;
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) return false;
  }
  return true;
}
