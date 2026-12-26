import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

const _synonyms = '_system/tag-synonyms.json';
const _projects = '_system/settings/typst-projects.json';

/// Answers like Typst for a page with a header and counts how often.
class _Inspector implements TypstInspector {
  final inspected = <String>[];

  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async {
    inspected.add(input.path);
    if (!input.source.contains('tylog.note')) return const [];
    return [
      TypstMetadataRecord(
        label: '<tylog-note>',
        value: {
          'schema': 1,
          'entity': 'note',
          'id': 'a',
          'title': 'A',
          'kind': 'note',
          'tags': ['car'],
        },
      ),
    ];
  }
}

void main() {
  late Directory root;
  late LocalVaultStorage storage;
  late _Inspector inspector;

  Future<VaultIndex> scan([VaultIndex? previous]) => scanVaultStorage(
    storage,
    inspector: inspector,
    // As the app does it: through the file the index is kept in.
    previous: previous == null ? null : VaultIndex.fromJson(previous.toJson()),
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('cached-notes');
    storage = LocalVaultStorage(root);
    inspector = _Inspector();
    await storage.writeText(
      'notes/a.typ',
      '#import "/_system/tylog.typ" as tylog\n'
          '#show: tylog.note.with(\n  id: "a",\n  title: "A",\n'
          '  tags: ("car",),\n)\n',
    );
    await storage.writeText('notes/b.typ', 'Plain #tylog.tag("car")\n');
  });
  tearDown(() => root.delete(recursive: true));

  test('new tag synonyms reach unchanged notes, with no compiling', () async {
    final first = await scan();
    expect(first.notesByPath['notes/a.typ']!.tags, contains('car'));
    final compiled = inspector.inspected.length;

    await storage.writeText(_synonyms, '{"synonyms": {"car": "vehicle"}}');
    final merged = await scan(first);
    for (final path in ['notes/a.typ', 'notes/b.typ']) {
      expect(merged.notesByPath[path]!.tags, contains('vehicle'), reason: path);
      expect(
        merged.notesByPath[path]!.tags,
        isNot(contains('car')),
        reason: path,
      );
    }

    await storage.delete(_synonyms);
    final back = await scan(merged);
    for (final path in ['notes/a.typ', 'notes/b.typ']) {
      expect(back.notesByPath[path]!.tags, contains('car'), reason: path);
    }
    expect(inspector.inspected.length, compiled);
  });

  test('a folder that becomes a document, and stops being one', () async {
    await storage.writeText('projects/t/main.typ', '#include "ch/one.typ"\n');
    await storage.writeText('projects/t/ch/one.typ', '= One\n');
    final plain = await scan();
    expect(plain.notesByPath['projects/t/ch/one.typ']!.isProjectFile, isFalse);

    await storage.writeText(
      _projects,
      '[{"root":"projects/t","main":"main.typ"}]',
    );
    final project = await scan(plain);
    final chapter = project.notesByPath['projects/t/ch/one.typ']!;
    expect(chapter.isProjectFile, isTrue);

    final compiled = inspector.inspected.length;
    final again = await scan(project);
    expect(again.notesByPath['projects/t/ch/one.typ']!.kind, chapter.kind);
    expect(inspector.inspected.length, compiled);

    await storage.delete(_projects);
    final after = await scan(project);
    expect(after.notesByPath['projects/t/ch/one.typ']!.isProjectFile, isFalse);
  });

  test('a page follows the Typst file it takes a value from', () async {
    Future<void> kind(String text) =>
        storage.writeText('templates/kind.typ', '#let kind = "$text"\n');
    await kind('one');
    await storage.writeText('templates/all.typ', '#import "kind.typ": kind\n');
    await storage.writeText('templates/other.typ', '#let x = 1\n');
    await storage.writeText('_system/tylog.typ', '#let note = 1\n');
    await storage.writeText(
      'notes/c.typ',
      '#import "../templates/all.typ": kind\n'
          '#show: tylog.note.with(id: "c", kind: kind)\n',
    );
    var index = await scan();
    Future<List<String>> again() async {
      inspector.inspected.clear();
      index = await scan(index);
      return inspector.inspected;
    }

    expect(await again(), isEmpty);
    await kind('three');
    // A scan that reads no page leaves the change for the next one.
    index = await scanVaultStorage(storage, previous: index, syntaxOnly: true);
    expect(await again(), ['notes/c.typ']);
    expect(await again(), isEmpty);

    await storage.writeText('templates/other.typ', '#let x = 1000\n');
    await storage.writeText('_system/tylog.typ', '#let note = 1000\n');
    expect(await again(), isEmpty);
  });

  test('new synonyms and stamps are a change worth saving', () async {
    final index = await scan();
    final same = VaultIndex.fromJson(index.toJson());
    expect(sameIndexContents(index, same), isTrue);
    await storage.writeText(_synonyms, '{"synonyms": {"boat": "ship"}}');
    final stamped = await scan(index);
    expect(sameIndexContents(index, stamped), isFalse);
    await storage.writeText('templates/x.typ', '#let x = 1\n');
    expect(sameIndexContents(stamped, await scan(stamped)), isFalse);
  });
}
