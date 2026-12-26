import 'dart:io';

import 'package:anthorum/thesis/project_bibliography.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

void main() {
  test('a damaged list of documents is reported, no list is not', () async {
    final dir = await Directory.systemTemp.createTemp('projects');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    final damaged = <UnreadableSettings>[];
    Future<List<TypstProject>> load() =>
        loadTypstProjects(storage, onDamaged: damaged.add);
    Future<void> put(String text) async {
      final file = File('${dir.path}/$kTypstProjectsPath');
      await file.parent.create(recursive: true);
      await file.writeAsString(text);
    }

    expect(await load(), isEmpty);
    await put('[{"root":"projects/book","main":"main.typ"}]');
    expect((await load()).single.root, 'projects/book');
    expect(damaged, isEmpty);

    for (final bad in ['[{"root":', '[{"root":5}]', '{"root":"a"}']) {
      damaged.clear();
      await put(bad);
      expect(await load(), isEmpty);
      expect(damaged, hasLength(1), reason: bad);
    }
  });
}
