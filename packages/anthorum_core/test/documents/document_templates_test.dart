import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  late Directory dir;
  late LocalVaultStorage storage;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('doc-templates-');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => dir.delete(recursive: true));

  Future<void> write(String path, String text) async {
    final file = File('${dir.path}/$path');
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  group('documents record', () {
    test('old entries still parse; new fields round-trip', () {
      final old = parseTypstProjects(
        '[{"root":"projects/thesis","main":"thesis/main.typ"}]',
      );
      expect(old.single.name, isNull);
      expect(old.single.displayName, 'thesis');
      final full = parseTypstProjects(
        encodeTypstProjects([
          const TypstProject(
            root: 'projects/thesis',
            main: 'thesis/main.typ',
            name: 'Dissertation',
            style: 'apa',
            bibliography: 'references.bib',
            template: 'templates/iade',
            deadline: '2027-06-30',
          ),
        ]),
      ).single;
      expect(full.name, 'Dissertation');
      expect(full.style, 'apa');
      expect(full.bibliography, 'references.bib');
      expect(full.template, 'templates/iade');
      expect(full.deadline, '2027-06-30');
      expect(
        encodeTypstProjects(old),
        contains('"main": "thesis/main.typ"\n  }'),
      );
    });
  });

  group('templates', () {
    test('lists valid templates and skips broken ones', () async {
      await write(
        'templates/iade/template.json',
        '{"name":"IADE dissertation","main":"main.typ","style":"apa","description":"APA 7"}',
      );
      await write('templates/iade/main.typ', '= Title\n');
      await write(
        'templates/broken/template.json',
        '{"name":"x","main":"../evil.typ"}',
      );
      await write('templates/notjson/template.json', '{');
      final list = await listDocumentTemplates(storage);
      expect(list.map((t) => t.name), ['IADE dissertation']);
      expect(list.single.folder, 'templates/iade');
      expect(list.single.style, 'apa');
    });

    test(
      'the first template is listed, compiles and replaces nothing',
      () async {
        await write('templates/simple-report/template.json', '{');
        final made = await addStarterTemplate(storage);
        expect(made.folder, 'templates/simple-report-2');
        expect((await listDocumentTemplates(storage)).single.name, made.name);
        expect(
          await storage.readText('templates/simple-report/template.json'),
          '{',
        );
        final document = await createDocumentFromTemplate(
          storage,
          made,
          name: 'Tides',
        );
        final result = await Process.run('typst', [
          'compile',
          '${dir.path}/${document.root}/${document.main}',
          '${dir.path}/out.pdf',
        ]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
      },
    );

    test(
      'a new document copies the template and adds a Document entry',
      () async {
        await write(
          kTypstProjectsPath,
          '[{"root":"projects/thesis","main":"main.typ"}]',
        );
        await write(
          'templates/iade/template.json',
          '{"name":"IADE assignment","main":"main.typ","style":"apa","bibliography":"references.bib"}',
        );
        await write('templates/iade/main.typ', '#import "template.typ": *\n');
        await write('templates/iade/template.typ', '// layout\n');
        await write('templates/iade/chapters/intro.typ', '= Intro\n');
        final template = (await listDocumentTemplates(storage)).single;
        final made = await createDocumentFromTemplate(
          storage,
          template,
          name: 'Final Report!',
          deadline: '2027-01-20',
        );
        expect(made.root, 'projects/final-report');
        expect(
          File(
            '${dir.path}/projects/final-report/chapters/intro.typ',
          ).existsSync(),
          isTrue,
        );
        expect(
          File('${dir.path}/projects/final-report/template.json').existsSync(),
          isFalse,
        );
        final projects = parseTypstProjects(
          await storage.readText(kTypstProjectsPath),
        );
        expect(projects.map((p) => p.root), [
          'projects/thesis',
          'projects/final-report',
        ]);
        expect(projects.last.deadline, '2027-01-20');
        expect(projects.last.template, 'templates/iade');
        await expectLater(
          createDocumentFromTemplate(storage, template, name: 'final report'),
          throwsStateError,
        );
        // Stopped half-way: the name can be used again.
        await expectLater(
          createDocumentFromTemplate(_Full(dir), template, name: 'Next'),
          throwsA(isA<FileSystemException>()),
        );
        expect(Directory('${dir.path}/projects/next').existsSync(), isFalse);
        final next = await createDocumentFromTemplate(
          storage,
          template,
          name: 'Next',
        );
        expect(next.root, 'projects/next');
        // Two at once are both in the list.
        await Future.wait([
          for (final name in ['One', 'Two'])
            createDocumentFromTemplate(storage, template, name: name),
        ]);
        expect(
          parseTypstProjects(
            await storage.readText(kTypstProjectsPath),
          ).map((p) => p.root),
          containsAll(['projects/one', 'projects/two']),
        );
      },
    );
  });

  group('cite check', () {
    test(
      'finds missing and unused keys, ignoring labels, comments and code',
      () {
        final check = checkCitations(
          [
            'As @warburg1927 shows, see @fig:atlas and #cite(<derrida1995>).\n'
                '#figure(image("a.png")) <fig:atlas>\n'
                '// @commented\n'
                'Mail a@b.com and `@code` stay out. Also @missing2020.',
          ],
          {'warburg1927', 'derrida1995', 'unused2001'},
        );
        expect(check.missing, ['missing2020']);
        expect(check.unused, ['unused2001']);
        expect(check.ok, isFalse);
      },
    );
  });
}

/// The disk is full after the first files.
class _Full extends LocalVaultStorage {
  _Full(super.root);

  int _left = 2;

  @override
  Future<void> writeBytes(String path, List<int> bytes) {
    if (_left-- == 0) throw const FileSystemException('No space left');
    return super.writeBytes(path, bytes);
  }
}
