import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/error_text.dart';

import '../support/temp_dir.dart';

void main() {
  test('a status line says why in plain words and logs the rest', () async {
    final dir = await Directory.systemTemp.createTemp('anthorum-line-');
    addTearDown(() => deleteTempDir(dir));
    final before = AppLog.instance;
    final log = AppLog.instance = AppLog(File('${dir.path}/log.jsonl'));
    addTearDown(() => AppLog.instance = before);

    expect(
      failedLine('Save failed', StateError('The page is open elsewhere.')),
      'Save failed: The page is open elsewhere.',
    );
    expect(
      failedLine('Save failed', const FormatException('Not a page.', 'x', 0)),
      'Save failed: Not a page.',
    );
    final line = failedLine('Save failed', ArgumentError('_raw#12'));
    expect(line, 'Save failed: Try again.');
    await log.record('last', 'end', null);
    expect(
      await File('${dir.path}/log.jsonl').readAsString(),
      contains('_raw#12'),
    );
  });
}
