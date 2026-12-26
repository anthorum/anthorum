import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'temp_dir.dart';

/// A folder for one board test, gone after it.
Future<Directory> boardFolder(WidgetTester tester) async {
  final dir = await tester.runAsync(
    () => Directory.systemTemp.createTemp('w67-board'),
  );
  if (dir == null) throw StateError('No temp directory');
  addTearDown(() => deleteTempDir(dir));
  return dir;
}

/// Real file work ends outside the fake clock.
Future<void> letFilesFinish(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pump();
}
