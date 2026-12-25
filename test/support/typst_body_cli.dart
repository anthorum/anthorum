import 'dart:convert';
import 'dart:io';

import 'package:anthorum/typst_body_check.dart';
import 'package:anthorum_core/helper_name.dart';

/// [typstBodyCheck] with the `typst` command: unit tests have no native Typst.
Future<void> checkTypstBodyWithCli(String body) async {
  final root = await Directory.systemTemp.createTemp('anthorum-body-check-');
  try {
    final helper = File('${root.path}/_system/$helperName.typ');
    await helper.create(recursive: true);
    await helper.writeAsString(typstHelperStub);
    final source = File('${root.path}/body.typ');
    await source.writeAsString(typstBodySource(body));
    final result = await Process.run('typst', [
      'compile',
      '--root',
      root.path,
      source.path,
      '${root.path}/body.pdf',
    ], stderrEncoding: utf8);
    if (result.exitCode != 0) throw FormatException('${result.stderr}');
  } finally {
    await root.delete(recursive: true);
  }
}
