import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/screen_sources.dart';

void main() {
  test('old table readers and writer have no callers', () {
    const oldNames = [
      'typstTableCells',
      'typstTableSourceCells',
      'typstTableDisplayCells',
      'typstTableFromRows',
    ];
    final offenders = <String>[];
    for (final entity in screenSources()) {
      final source = entity.readAsStringSync();
      if (oldNames.any(source.contains)) offenders.add(entity.path);
    }

    expect(
      offenders,
      isEmpty,
      reason: 'Old table reader/writer names remain in: ${offenders.join(', ')}',
    );

    final controlledEditor = File(
      'lib/controlled_editor.dart',
    ).readAsStringSync();
    expect(controlledEditor, contains('markdownTableSource'));
    expect(controlledEditor, contains('_tableSnippet'));
  });
}
