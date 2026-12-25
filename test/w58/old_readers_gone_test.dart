import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('old table readers and writer have no callers in lib', () {
    const oldNames = [
      'typstTableCells',
      'typstTableSourceCells',
      'typstTableDisplayCells',
      'typstTableFromRows',
    ];
    final lib = Directory('lib');
    final offenders = <String>[];
    for (final entity in lib.listSync(recursive: true, followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final source = entity.readAsStringSync();
      if (oldNames.any(source.contains)) offenders.add(entity.path);
    }

    expect(
      offenders,
      isEmpty,
      reason:
          'Old table reader/writer names remain in: ${offenders.join(', ')}',
    );

    final controlledEditor = File(
      'lib/controlled_editor.dart',
    ).readAsStringSync();
    expect(controlledEditor, contains('markdownTableSource'));
    expect(controlledEditor, contains('_tableSnippet'));
  });
}
