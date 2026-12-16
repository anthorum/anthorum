import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/thesis/project_preview.dart';

import 'fixtures/typst_project.dart';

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
}
