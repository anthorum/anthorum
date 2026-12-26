import 'dart:io';

import 'package:anthorum/flutter_typst_inspector.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

void main() {
  test(
    'a page that cites sources can be read without its bibliography',
    () async {
      const source =
          '= Results <results>\n'
          'As in @fisher1936 and @fisher1936[p. 3], #cite(<shannon1948>), '
          'see @results.\n'
          '#metadata("read")<page>\n';
      final read = metadataQuerySource(source);
      expect(read.split('\n').skip(1), source.split('\n').skip(1));

      try {
        await Process.run('typst', ['--version']);
      } on ProcessException {
        markTestSkipped('needs the typst command');
        return;
      }
      final root = await Directory.systemTemp.createTemp('anthorum_query_');
      addTearDown(() => deleteTempDir(root));
      final page = File('${root.path}/page.typ');
      Future<ProcessResult> query(String text) async {
        await page.writeAsString(text);
        return Process.run('typst', ['query', page.path, '<page>']);
      }

      expect((await query(source)).exitCode, isNot(0));
      final result = await query(read);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('read'));
    },
  );
}
