import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  group('parseTypstProjects', () {
    test('parses project root and main file', () {
      final projects = parseTypstProjects(
        '[{"root":"projects/thesis","main":"thesis/main.typ"}]',
      );

      expect(projects, hasLength(1));
      expect(projects.single.root, 'projects/thesis');
      expect(projects.single.main, 'thesis/main.typ');
    });

    test('returns empty for malformed or invalid config', () {
      expect(parseTypstProjects('{'), isEmpty);
      expect(parseTypstProjects('{"root":1}'), isEmpty);
      expect(parseTypstProjects('[{"root":"/abs","main":"m.typ"}]'), isEmpty);
      expect(
        parseTypstProjects('[{"root":"projects/../x","main":"m.typ"}]'),
        isEmpty,
      );
    });
  });

  group('typstProjectFor', () {
    test('finds a project by root path segment prefix', () {
      final projects = parseTypstProjects(
        '[{"root":"projects/thesis","main":"thesis/main.typ"}]',
      );

      expect(
        typstProjectFor('projects/thesis/thesis/main.typ', projects)?.root,
        'projects/thesis',
      );
      expect(typstProjectFor('projects/thesis-old/a.typ', projects), isNull);
    });
  });

  group('hasAnthorumHeader', () {
    test('recognizes tylog note show with whitespace after show colon', () {
      expect(
        hasAnthorumHeader(
          '#import "/_system/tylog.typ" as tylog\n'
          '#show: tylog.note.with(\n'
          '  id: "x",',
        ),
        isTrue,
      );
    });

    test('returns false for an unmanaged Typst note', () {
      expect(hasAnthorumHeader('= Introduction\n\nText @key.'), isFalse);
    });
  });

  group('projectFileKind', () {
    const project = TypstProject(
      root: 'projects/thesis',
      main: 'thesis/main.typ',
    );

    test('classifies files under chapters as chapters', () {
      expect(
        projectFileKind(
          'projects/thesis/thesis/chapters/01-introduction.typ',
          project,
        ),
        'chapter',
      );
    });

    test('classifies other project files as Typst files', () {
      expect(
        projectFileKind('projects/thesis/thesis/main.typ', project),
        'typst-file',
      );
    });
  });

  group('projectFileTitle', () {
    test('uses the first level-one heading without its label', () {
      expect(
        projectFileTitle(
          '= Introduction <intro>\n\n== Context',
          '01-introduction',
        ),
        'Introduction',
      );
    });

    test('falls back to the file stem when there is no level-one heading', () {
      expect(
        projectFileTitle('#import "template.typ": thesis', 'main'),
        'main',
      );
    });

    test('prefers set document title and show template title', () {
      expect(
        projectFileTitle(
          '#set document(title: "Supervisor meeting brief — 23 October 2026", author: "A")\n= #text("Supervisor meeting brief")',
          'supervisor-meeting-2026-10-23',
        ),
        'Supervisor meeting brief — 23 October 2026',
      );
      expect(
        projectFileTitle(
          '#import "template.typ": thesis\n#show: thesis.with(\n  title: "Agri-Edge Circular Framework: A Modular Digital Twin",\n)\n= Introduction',
          'main',
        ),
        'Agri-Edge Circular Framework: A Modular Digital Twin',
      );
      expect(
        projectFileTitle(
          '#show: thesis.with(\n  author: "A",\n)\n#outline(title: "Contents")\n= Introduction',
          'main',
        ),
        'Introduction',
      );
    });

    test('strips heading markup and decodes Typst strings', () {
      expect(
        projectFileTitle('= #text("Heading title")', 'x'),
        'Heading title',
      );
      expect(projectFileTitle('= #text[**A** _title_]', 'x'), 'A title');
      expect(
        projectFileTitle(
          r'#set document(title: "A \"quote\"\\ path")',
          'x',
        ),
        'A "quote"\\ path',
      );
    });
  });
}
