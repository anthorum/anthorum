import 'dart:io';

import 'package:anthorum_core/helper_name.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

Future<void> expectTypstCompiles(WidgetTester tester, String source) async {
  await tester.runAsync(() async {
    final dir = await Directory.systemTemp.createTemp('w48_typst_');
    addTearDown(() => deleteTempDir(dir));
    await Directory('${dir.path}/_system').create();
    for (final name in helperNames) {
      await File('typst/tylog/lib.typ').copy('${dir.path}/_system/$name.typ');
    }
    await File('${dir.path}/a.typ').writeAsString(
      '#import "/_system/tylog.typ" as tylog\n$source',
    );
    final result = await Process.run('typst', [
      'compile',
      '--root',
      dir.path,
      '${dir.path}/a.typ',
      '${dir.path}/a.pdf',
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
  });
}
