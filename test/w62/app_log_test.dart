// W62.I4 (#45): uncaught errors land in a bounded app_log.jsonl.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';

import '../support/temp_dir.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('w62_log_'));
  tearDown(() => deleteTempDir(dir));

  test('records one JSON line per error with source and stack', () async {
    final log = AppLog(File('${dir.path}/app_log.jsonl'));
    await log.record('flutter', StateError('boom'), StackTrace.current);
    final lines = await log.file.readAsLines();
    expect(lines, hasLength(1));
    final event = jsonDecode(lines.single) as Map<String, Object?>;
    expect(event['source'], 'flutter');
    expect(event['error'], contains('boom'));
    expect(event['stack'], isNotEmpty);
    expect(event['at'], isNotEmpty);
  });

  test('stays under its cap and keeps whole lines', () async {
    final log = AppLog(File('${dir.path}/app_log.jsonl'));
    final big = 'x' * 2000;
    for (var i = 0; i < 400; i++) {
      await log.record('zone', '$i $big', null);
    }
    final bytes = await log.file.length();
    expect(bytes, lessThanOrEqualTo(AppLog.maxBytes + 4096));
    final lines = await log.file.readAsLines();
    for (final line in lines) {
      expect(() => jsonDecode(line), returnsNormally);
    }
    expect(lines.last, contains('399 '));
  });

  test('a write failure never throws', () async {
    final log = AppLog(File('${dir.path}/missing/dir/is/a/file'));
    await File('${dir.path}/missing').writeAsString('not a dir');
    await expectLater(log.record('zone', 'x', null), completes);
  });
}
