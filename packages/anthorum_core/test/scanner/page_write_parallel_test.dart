import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('two programs change one page: the second one is told', () async {
    final dir = await Directory.systemTemp.createTemp('anthorum_pages_');
    addTearDown(() => dir.delete(recursive: true));
    await Directory('${dir.path}/vault/.anthorum').create(recursive: true);
    final page = File('${dir.path}/vault/notes/page.typ');
    await page.create(recursive: true);
    await page.writeAsString('Before.\n');

    final runs = await Future.wait([
      for (final name in ['a', 'b'])
        Process.run(Platform.resolvedExecutable, [
          'run',
          'test/support/page_writer.dart',
          dir.path,
          name,
        ]),
    ]);

    final saved = [
      for (final (i, name) in ['a', 'b'].indexed)
        if (runs[i].exitCode == 0) name,
    ];
    expect(saved, hasLength(1), reason: '${runs.map((r) => r.stderr)}');
    expect(await page.readAsString(), 'After ${saved.single}.\n');
    expect(
      runs.map((r) => '${r.stderr}').join(),
      contains('The note changed meanwhile'),
    );
  });
}
