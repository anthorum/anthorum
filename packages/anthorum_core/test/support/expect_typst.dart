import 'dart:io';

import 'package:test/test.dart';

/// Expects that the Typst command line compiles [source].
Future<void> expectTypst(String source) async {
  final root = await Directory.systemTemp.createTemp('expect-typst');
  try {
    await File('${root.path}/a.typ').writeAsString(source);
    final ProcessResult result;
    try {
      result = await Process.run('typst', [
        'compile',
        '${root.path}/a.typ',
        '${root.path}/a.pdf',
      ]);
    } on ProcessException {
      markTestSkipped('typst not on PATH');
      return;
    }
    expect(result.exitCode, 0, reason: '${result.stderr}\n$source');
  } finally {
    await root.delete(recursive: true);
  }
}
