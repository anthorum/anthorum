import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_core/storage.dart';

const _config = '[{"root":"projects/thesis","main":"thesis/main.typ"}]';
const _main =
    '#import "template.typ": thesis\n'
    '#include "chapters/01-introduction.typ"\n';
const _chapter =
    '= Introduction\n\nAs shown by @baddeley2000.\n\n'
    'See also #cite(<hitch2005>) and #cite(<cowan2001>, <baddeley2000>, supplement: [p. 3]).\n'
    '`#cite(<inraw>)` is code.\n';
const _paper = '''#import "/_system/tylog.typ" as tylog
#show: tylog.note.with(
  id: "20261128-120000-baddeley2000",
  title: "Baddeley 2000",
  kind: "paper",
)
= Baddeley 2000
''';

void main() {
  late Directory root;
  late LocalVaultStorage storage;

  Future<void> writeFixture({bool config = true}) async {
    if (config) {
      await storage.writeText('_system/settings/typst-projects.json', _config);
    }
    await storage.writeText('projects/thesis/thesis/main.typ', _main);
    await storage.writeText(
      'projects/thesis/thesis/chapters/01-introduction.typ',
      _chapter,
    );
    await storage.writeText('projects/thesis/papers/baddeley2000.typ', _paper);
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('tylog-project-files');
    storage = LocalVaultStorage(root);
  });

  tearDown(() => root.delete(recursive: true));

  test('project files are indexed as chapters without problems', () async {
    await writeFixture();

    final index = await scanVaultStorage(storage);
    final chapter = index
        .notesByPath['projects/thesis/thesis/chapters/01-introduction.typ']!;
    final main = index.notesByPath['projects/thesis/thesis/main.typ']!;

    expect(chapter.id, 'projects/thesis/thesis/chapters/01-introduction');
    expect(chapter.title, 'Introduction');
    expect(chapter.kind, 'chapter');
    expect(chapter.isProjectFile, isTrue);
    expect(chapter.citations, ['baddeley2000', 'cowan2001', 'hitch2005']);
    expect(main.kind, 'typst-file');
    expect(chapter.partOf, [main.id]);
    expect(main.partOf, isEmpty);
    expect(
      index.problems.where(
        (p) => p.subject.startsWith('projects/thesis/thesis/'),
      ),
      isEmpty,
    );
  });

  test('paper page inside a project stays a normal note', () async {
    await writeFixture();

    final index = await scanVaultStorage(storage);
    final paper = index.notesByPath['projects/thesis/papers/baddeley2000.typ']!;

    expect(paper.kind, 'paper');
    expect(paper.isProjectFile, isFalse);
  });

  test('rescan with previous index keeps project files clean', () async {
    await writeFixture();
    final first = await scanVaultStorage(storage);

    final second = await scanVaultStorage(storage, previous: first);

    expect(
      second.problems.where(
        (p) => p.subject.startsWith('projects/thesis/thesis/'),
      ),
      isEmpty,
    );
    expect(
      second
          .notesByPath['projects/thesis/thesis/chapters/01-introduction.typ']!
          .isProjectFile,
      isTrue,
    );
  });

  test('scanner never writes project files', () async {
    await writeFixture();
    final path = 'projects/thesis/thesis/chapters/01-introduction.typ';
    final before = await storage.readBytes(path);

    final first = await scanVaultStorage(storage);
    await scanVaultStorage(storage, previous: first);

    expect(await storage.readBytes(path), before);
  });

  test('without config, headerless project notes behave as before', () async {
    await writeFixture();
    await storage.delete('_system/settings/typst-projects.json');

    final index = await scanVaultStorage(storage, force: true);
    final chapter = index
        .notesByPath['projects/thesis/thesis/chapters/01-introduction.typ']!;

    expect(chapter.kind, 'project');
    expect(chapter.isProjectFile, isFalse);
  });

  test('malformed config behaves as no config', () async {
    await writeFixture();
    await storage.writeText('_system/settings/typst-projects.json', '{');

    final index = await scanVaultStorage(storage, force: true);
    final chapter = index
        .notesByPath['projects/thesis/thesis/chapters/01-introduction.typ']!;

    expect(chapter.kind, 'project');
    expect(chapter.isProjectFile, isFalse);
  });
}
