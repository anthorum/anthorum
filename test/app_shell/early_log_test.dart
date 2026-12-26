import 'dart:io';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

void main() {
  test('a failure before the log is open is written once it is', () async {
    final dir = await Directory.systemTemp.createTemp('early-log');
    addTearDown(() => deleteTempDir(dir));
    final flutter = FlutterError.onError;
    final platform = PlatformDispatcher.instance.onError;
    addTearDown(() {
      FlutterError.onError = flutter;
      PlatformDispatcher.instance.onError = platform;
      AppLog.instance = null;
    });
    AppLog.recordEarly('earlier-settings', 'could not be moved');
    final file = File('${dir.path}/app_log.jsonl');
    installAppLog(file);
    await AppLog.instance!.record('later', 'second', null);
    final lines = await file.readAsLines();
    expect(lines, hasLength(2));
    expect(lines.first, contains('earlier-settings'));
  });
}
