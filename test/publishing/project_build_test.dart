import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/thesis/project_build.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show LocalVaultStorage, TypstProject;

import '../fixtures/typst_project.dart';

void main() {
  const project = TypstProject(
    root: 'projects/thesis',
    main: 'thesis/main.typ',
  );

  test('the project directory is where the main file is', () {
    expect(projectDir(project), 'projects/thesis/thesis');
    expect(projectDir(const TypstProject(root: 'p', main: 'main.typ')), 'p');
  });

  test('requested files map under the project directory, never outside', () {
    const dir = 'projects/thesis/thesis';
    expect(projectFilePath(dir, 'template.typ'), '$dir/template.typ');
    expect(projectFilePath(dir, '/chapters/a.typ'), '$dir/chapters/a.typ');
    expect(projectFilePath(dir, '../x.typ'), isNull);
    expect(projectFilePath(dir, '/../../_system/tylog.typ'), isNull);
    expect(projectFilePath(dir, ''), isNull);
    expect(
      projectFilePath(dir, '/_system/packages/preview/x/0.1.0/lib.typ'),
      '_system/packages/preview/x/0.1.0/lib.typ',
      reason: 'the packages of the vault serve every project',
    );
    expect(projectFilePath(dir, '/_system/packages/../../notes/a.typ'), isNull);
  });

  test('a Final build checks citations against the bibliography', () async {
    final dir = await Directory.systemTemp.createTemp('cite-check');
    addTearDown(() => dir.delete(recursive: true));
    Future<void> write(String path, String text) async {
      final file = File('${dir.path}/projects/thesis/thesis/$path');
      await file.parent.create(recursive: true);
      await file.writeAsString(text);
    }

    await write('main.typ', 'See @warburg1927.\n#include "chapters/one.typ"\n');
    await write('chapters/one.typ', 'And @nobody2020, @fig:x.\n<fig:x>\n');
    await write(
      'references.bib',
      '@book{warburg1927, title={Mnemosyne}}\n@book{spare2001, title={X}}\n',
    );
    final storage = LocalVaultStorage(dir);
    final check = await checkProjectCitations(storage, project);
    expect(check!.missing, ['nobody2020']);
    expect(check.unused, ['spare2001']);
    expect(citeCheckMessage(check), '1 citation has no entry: @nobody2020');
    expect(
      await checkProjectCitations(
        storage,
        const TypstProject(root: 'projects/none', main: 'main.typ'),
      ),
      isNull,
    );
  });

  test('a chapter may import the page helper of the vault, no other page', () {
    const dir = 'projects/book';
    expect(
      projectFilePath(dir, '/_system/anthorum.typ'),
      '_system/anthorum.typ',
    );
    expect(
      projectFilePath(dir, '_system/packages/a/lib.typ'),
      '_system/packages/a/lib.typ',
    );
    expect(projectFilePath(dir, 'chapters/one.typ'), '$dir/chapters/one.typ');
    expect(
      projectFilePath(dir, '_system/settings/a.typ'),
      '$dir/_system/settings/a.typ',
    );
    expect(projectFilePath(dir, '_system/../notes/a.typ'), isNull);
  });

  test('the fixture compiles; the final build drops draft notes', () async {
    if ((await Process.run('typst', ['--version'])).exitCode != 0) return;
    final dir = await Directory.systemTemp.createTemp('typst-project');
    addTearDown(() => dir.delete(recursive: true));
    for (final entry in typstProjectFixture.entries) {
      final file = File('${dir.path}/${entry.key}');
      await file.parent.create(recursive: true);
      await file.writeAsString(entry.value);
    }
    Future<String> build(bool finalBuild) async {
      final out = '${dir.path}/${finalBuild ? 'final' : 'draft'}.pdf';
      final result = await Process.run('typst', [
        'compile',
        if (finalBuild) ...['--input', 'final=true'],
        '${dir.path}/main.typ',
        out,
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      return out;
    }

    final draft = await File(await build(false)).length();
    final finalPdf = await File(await build(true)).length();
    expect(finalPdf, lessThan(draft), reason: 'the draft note is 900 words');
  });
}
