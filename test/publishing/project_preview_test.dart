import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/thesis/project_preview.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show LocalVaultStorage, TypstProject;

import '../fixtures/typst_project.dart';

void main() {
  final main = typstProjectFixture['main.typ']!;

  test('a chapter previews with the template and only its own include', () {
    final source = projectPreviewSource(main, 'chapters/02-method.typ');
    expect(source, contains('#import "template.typ": thesis'));
    expect(source, contains('#show: thesis.with('));
    expect(source, contains('#include "chapters/02-method.typ"'));
    expect(source, isNot(contains('01-intro')));
    expect(source, contains('#bibliography("references.bib"'));
  });

  test(
    'a chapter main.typ does not include yet goes before the bibliography',
    () {
      final source = projectPreviewSource(main, 'chapters/03-new.typ');
      expect(source, isNot(contains('01-intro')));
      expect(
        source.indexOf('#include "chapters/03-new.typ"'),
        lessThan(source.indexOf('#bibliography(')),
      );
    },
  );

  test('main.typ and the template preview as the whole project', () {
    expect(projectPreviewSource(main, 'main.typ'), main);
    expect(projectPreviewSource(main, 'template.typ'), main);
  });

  test('a Mermaid diagram in a chapter is drawn in the preview', () async {
    final dir = await Directory.systemTemp.createTemp('mermaid-preview');
    addTearDown(() => dir.delete(recursive: true));
    const chapter =
        '= Method\n```mermaid\nsequenceDiagram\n  Ana->>Rui: Hello\n```\n';
    for (final (path, text) in [
      ('main.typ', '#include "chapters/one.typ"\n'),
      ('chapters/one.typ', chapter),
    ]) {
      final file = File('${dir.path}/projects/thesis/$path');
      await file.parent.create(recursive: true);
      await file.writeAsString(text);
    }
    final files = await loadProjectFiles(
      LocalVaultStorage(dir),
      const TypstProject(root: 'projects/thesis', main: 'main.typ'),
    );
    final shown = utf8.decode(files['chapters/one.typ']!);
    expect(shown, isNot(contains('```mermaid')));
    expect(shown, contains('@preview/anthorum-diagram:0.1.0'));
    expect(
      await File('${dir.path}/projects/thesis/chapters/one.typ').readAsString(),
      chapter,
      reason: 'the chapter itself keeps its text',
    );
  });

  test('only files that a source can mean are read', () async {
    final dir = await Directory.systemTemp.createTemp('preview-files');
    addTearDown(() => dir.delete(recursive: true));
    for (final (path, text) in [
      ('main.typ', '#image("figures/a.png")\n#let shot = "shots"\n'),
      ('data.csv', '1,2'),
      ('figures/a.png', 'a'),
      ('shots/one.png', 'b'),
      ('archive/old.mov', 'c'),
    ]) {
      final file = File('${dir.path}/projects/thesis/$path');
      await file.parent.create(recursive: true);
      await file.writeAsString(text);
    }
    final files = await loadProjectFiles(
      LocalVaultStorage(dir),
      const TypstProject(root: 'projects/thesis', main: 'main.typ'),
    );
    expect(files.keys.where((path) => !path.startsWith('/')).toSet(), {
      'main.typ',
      'data.csv',
      'figures/a.png',
      'shots/one.png',
    });
  });

  test('a chapter with a quote in its name', () {
    const main =
        '#include "chapters/a \\"b\\".typ"\n#include "chapters/c.typ"\n';
    expect(
      projectPreviewSource(main, 'chapters/a "b".typ'),
      '#include "chapters/a \\"b\\".typ"\n',
    );
    expect(
      projectPreviewSource('', 'chapters/a "b".typ'),
      contains(r'#include "chapters/a \"b\".typ"'),
    );
  });
}
