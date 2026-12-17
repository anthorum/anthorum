import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/review_queue.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

void main() {
  test('the articles-off marker is a health finding (W67.E-14)', () async {
    final dir = await Directory.systemTemp.createTemp('articles-off');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    await storage.createDirectory('_system');
    await storage.createDirectory('_system/enrich');
    await storage.writeText(
      '_system/enrich/articles-off.json',
      '{"mode": "off", "links": 3}',
    );
    final findings = await loadHealthFindings(storage);
    expect(findings.length, 1);
    expect(findings.single.code, 'articles-off');
    expect(findings.single.path, '_system/enrich/articles-off.json');
  });

  test('no marker and no report give no findings', () async {
    final dir = await Directory.systemTemp.createTemp('articles-on');
    addTearDown(() => deleteTempDir(dir));
    expect(await loadHealthFindings(LocalVaultStorage(dir)), isEmpty);
  });
}
