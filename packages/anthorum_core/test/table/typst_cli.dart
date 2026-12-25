import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

class TypstError implements Exception {
  const TypstError(this.message);
  final String message;

  @override
  String toString() => message;
}

Future<bool> typstAvailable() async =>
    (await Process.run('typst', ['--version'])).exitCode == 0;

/// Compiles [source] as a note (the helper import is added) with the repo's `typst/tylog/lib.typ`
/// as `/_system/tylog.typ`; throws [TypstError] with Typst's message when it fails.
Future<void> typstCompiles(String source) async {
  final dir = await Directory.systemTemp.createTemp('w61_typst_');
  try {
    await Directory('${dir.path}/_system').create();
    await File(
      '../../typst/tylog/lib.typ',
    ).copy('${dir.path}/_system/tylog.typ');
    await File(
      '${dir.path}/a.typ',
    ).writeAsString('#import "/_system/tylog.typ" as tylog\n$source');
    final result = await Process.run('typst', [
      'compile',
      '--root',
      dir.path,
      '${dir.path}/a.typ',
      '${dir.path}/a.pdf',
    ]);
    if (result.exitCode != 0) throw TypstError(result.stderr.toString());
  } finally {
    await dir.delete(recursive: true);
  }
}

Future<List<List<int>>> typstCells(String table) async {
  final root = await Directory.systemTemp.createTemp('typst_table_query_');
  try {
    final file = File('${root.path}/table.typ')
      ..writeAsStringSync(
        '#show table.cell: it => { [#metadata((it.x, it.y, it.colspan, it.rowspan)) <c>]; it }\n$table\n',
      );
    final result = await Process.run('typst', [
      'query',
      file.path,
      '<c>',
      '--field',
      'value',
    ]);
    if (result.exitCode != 0) {
      final firstLine = result.stderr
          .toString()
          .split('\n')
          .firstWhere(
            (line) => line.startsWith('error: '),
            orElse: () => result.stderr.toString().trim(),
          );
      throw TypstError(
        firstLine.startsWith('error: ')
            ? firstLine.substring('error: '.length)
            : firstLine,
      );
    }
    final decoded = jsonDecode(result.stdout.toString()) as List<dynamic>;
    return decoded.map((item) {
      // `--field value` already yields the metadata values.
      final value = item as List<dynamic>;
      return value.map((part) => (part as num).toInt()).toList();
    }).toList();
  } finally {
    await root.delete(recursive: true);
  }
}

Future<void> expectCompiles(String source) async {
  final root = await Directory.systemTemp.createTemp('typst_table_compile_');
  addTearDown(() => root.delete(recursive: true));
  final file = File('${root.path}/page.typ')..writeAsStringSync(source);
  final result = await Process.run('typst', [
    'compile',
    file.path,
    '${root.path}/page.pdf',
  ]);
  expect(result.exitCode, 0, reason: result.stderr.toString());
}
