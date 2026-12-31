import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show VaultIndex, loadDecisions, redirectDecisionSource;

import '../support/temp_dir.dart';

class _DelayedStorage extends LocalVaultStorage {
  _DelayedStorage(super.root);

  int activeReads = 0;
  int maxActiveReads = 0;

  @override
  Future<String> readText(String path) async {
    activeReads++;
    if (activeReads > maxActiveReads) maxActiveReads = activeReads;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return await super.readText(path);
    } finally {
      activeReads--;
    }
  }
}

/// Another device writes the kept page right after the merge did.
class _LateEdit extends LocalVaultStorage {
  _LateEdit(super.root);

  bool late = false;
  String trigger = 'notes/keep.typ';

  @override
  Future<void> writeText(String path, String value) async {
    await super.writeText(path, value);
    if (late && path == trigger) {
      late = false;
      await super.writeText('notes/keep.typ', 'Text of another device\n');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('links to the removed page', () {
    test(
      'a merge that stopped half way is finished without a second copy',
      () async {
        final root = await Directory.systemTemp.createTemp('merge-again-');
        final storage = LocalVaultStorage(root);
        final vault = Vault.withStorage(storage);
        await vault.ensureCreated();
        final workspace = WorkspaceController(
          taskScheduler: TaskScheduler(),
          reconcileTasks: (_) async {},
        )..vault = vault;
        addTearDown(() async {
          workspace.dispose();
          await deleteTempDir(root);
        });
        String page(String id, String title, String body) =>
            replaceNoteHeader(body, NoteMetadataDraft(id: id, title: title));
        final gone = page('gone-1', 'Gone', 'Gone body.\n');
        await storage.writeText(
          'notes/keep.typ',
          page('keep-1', 'Keep', 'K.\n'),
        );
        await storage.writeText('notes/gone.typ', gone);
        await storage.writeText(
          'notes/other.typ',
          page('other-1', 'Other', 'Nothing about it.\n'),
        );
        workspace.index = await scanVaultStorage(storage);
        await workspace.mergeDuplicate(
          await workspace.previewDuplicateMerge(
            'notes/keep.typ',
            'notes/gone.typ',
          ),
        );
        // The other page is there again, as if its deletion had failed.
        await storage.writeText('notes/gone.typ', gone);
        workspace.index = await scanVaultStorage(storage);
        final again = await workspace.previewDuplicateMerge(
          'notes/keep.typ',
          'notes/gone.typ',
        );
        await workspace.mergeDuplicate(again);
        final kept = await storage.readText('notes/keep.typ');
        expect('Gone body.'.allMatches(kept), hasLength(1));
        expect('== Merged from'.allMatches(kept), hasLength(1));
        expect(await storage.exists('notes/gone.typ'), isFalse);
        expect(
          await storage.readText('notes/other.typ'),
          contains('Nothing about it.'),
        );
      },
    );

    test('a merge done again looks at the kept page once more', () async {
      final root = await Directory.systemTemp.createTemp('merge-late-');
      final storage = _LateEdit(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      final workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      )..vault = vault;
      addTearDown(() async {
        workspace.dispose();
        await deleteTempDir(root);
      });
      String page(String id, String title, String body) =>
          replaceNoteHeader(body, NoteMetadataDraft(id: id, title: title));
      final gone = page('gone-1', 'Gone', 'Gone body.\n');
      const link = '#tylog.ref-note("gone-1")[Gone]';
      await storage.writeText('notes/keep.typ', page('keep-1', 'Keep', 'K.\n'));
      await storage.writeText('notes/gone.typ', gone);
      workspace.index = await scanVaultStorage(storage);
      await workspace.mergeDuplicate(
        await workspace.previewDuplicateMerge(
          'notes/keep.typ',
          'notes/gone.typ',
        ),
      );
      await storage.writeText('notes/gone.typ', gone);
      await storage.writeText(
        'notes/links.typ',
        page('links-1', 'Links', '$link\n'),
      );
      workspace.index = await scanVaultStorage(storage);
      final again = await workspace.previewDuplicateMerge(
        'notes/keep.typ',
        'notes/gone.typ',
      );
      expect(again.after.keys, isNot(contains('notes/keep.typ')));
      expect(again.after.keys, contains('notes/links.typ'));
      storage
        ..trigger = 'notes/links.typ'
        ..late = true;
      await expectLater(workspace.mergeDuplicate(again), throwsStateError);
      expect(await storage.readText('notes/gone.typ'), gone);
    });

    test('repoints links and parents without creating a self-parent', () async {
      final root = await Directory.systemTemp.createTemp('merge-links-');
      final storage = LocalVaultStorage(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      final workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      )..vault = vault;
      addTearDown(() async {
        workspace.dispose();
        await deleteTempDir(root);
      });
      final notes = {
        'notes/keep.typ': replaceNoteHeader(
          'Keep body.\n',
          const NoteMetadataDraft(id: 'keep-1', title: 'Keep'),
        ),
        'notes/gone.typ': replaceNoteHeader(
          'Gone body.\n',
          const NoteMetadataDraft(
            id: 'gone-1',
            title: 'Gone',
            properties: {
              'part_of': ['keep-1'],
            },
          ),
        ),
        'notes/a.typ': replaceNoteHeader(
          'A body.\n',
          const NoteMetadataDraft(
            id: 'a',
            title: 'A',
            properties: {
              'organization': ['[[gone-1|Gone]]'],
            },
          ),
        ),
        'notes/b.typ': replaceNoteHeader(
          'B body.\n',
          const NoteMetadataDraft(
            id: 'b',
            title: 'B',
            properties: {
              'part_of': ['gone-1'],
            },
          ),
        ),
        'notes/c.typ': replaceNoteHeader(
          'See [[Gone]].\n',
          const NoteMetadataDraft(id: 'c', title: 'C'),
        ),
        'notes/d.typ': replaceNoteHeader(
          'D body.\n',
          const NoteMetadataDraft(
            id: 'd',
            title: 'D',
            properties: {
              'part_of': ['gone-1', 'keep-1'],
            },
          ),
        ),
      };
      for (final entry in notes.entries) {
        await storage.writeText(entry.key, entry.value);
      }
      workspace.index = await scanVaultStorage(storage);
      await expectLater(
        workspace
            .previewDuplicateMerge('notes/keep.typ', 'notes/gone.typ')
            .then(workspace.mergeDuplicate),
        completes,
      );

      final a = await storage.readText('notes/a.typ');
      final b = await storage.readText('notes/b.typ');
      final c = await storage.readText('notes/c.typ');
      final d = await storage.readText('notes/d.typ');
      final keep = await storage.readText('notes/keep.typ');
      expect(scanNote('notes/a.typ', a).properties['organization'], [
        '[[keep-1|Gone]]',
      ]);
      expect(scanNote('notes/b.typ', b).partOf, ['keep-1']);
      expect(c, contains('[[keep-1|Gone]]'));
      expect(scanNote('notes/d.typ', d).partOf, ['keep-1']);
      expect(
        scanNote('notes/keep.typ', keep).partOf,
        isNot(contains('keep-1')),
      );
      expect(await storage.exists('notes/gone.typ'), isFalse);

      String outsideProperties(String text) => text
          .split('\n')
          .where((line) => !line.trimLeft().startsWith('properties:'))
          .join('\n');
      for (final entry in {
        'notes/a.typ': a,
        'notes/b.typ': b,
        'notes/d.typ': d,
      }.entries) {
        expect(
          outsideProperties(entry.value),
          outsideProperties(notes[entry.key]!),
        );
      }
      expect(
        c,
        notes['notes/c.typ']!.replaceFirst('[[Gone]]', '[[keep-1|Gone]]'),
      );

      await for (final entity in root.list(recursive: true)) {
        if (entity is! File) continue;
        // An in-flight atomic write's temp file can be renamed away mid-walk.
        if (entity.uri.pathSegments.last.endsWith('.tmp')) continue;
        // Receipts keep earlier texts of a note as this device's sync merge
        // base; history, not live content.
        if (entity.uri.path.contains('/.anthorum/local-history/')) continue;
        final content = utf8.decode(
          await entity.readAsBytes(),
          allowMalformed: true,
        );
        for (final line in const LineSplitter().convert(content)) {
          if (!line.contains('gone-1')) continue;
          if (entity.uri.path.contains('/_system/decisions/')) {
            final row = jsonDecode(line) as Map<String, dynamic>;
            expect(row['source'], redirectDecisionSource);
            expect(row['item'], 'gone-1');
            expect(row['target'], 'keep-1');
          } else {
            expect(
              line.trimLeft(),
              startsWith('aliases:'),
              reason: entity.path,
            );
          }
        }
      }
      for (final path in [
        'notes/keep.typ',
        'notes/a.typ',
        'notes/b.typ',
        'notes/c.typ',
        'notes/d.typ',
      ]) {
        final compile = Process.runSync('typst', [
          'compile',
          '--root',
          root.path,
          '${root.path}/$path',
          '${root.path}/out.pdf',
        ]);
        expect(compile.exitCode, 0, reason: '$path: ${compile.stderr}');
      }
    });
  });
  test(
    "a kept page with the short header takes the removed page's properties",
    () async {
      final root = await Directory.systemTemp.createTemp('merge-kept-short-');
      final storage = LocalVaultStorage(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      final workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      )..vault = vault;
      addTearDown(() async {
        workspace.dispose();
        await deleteTempDir(root);
      });
      await storage.writeText(
        'notes/Geometry Nodes.typ',
        '#import "/_system/tylog.typ" as tylog\n\n'
            '#show: tylog.note.with(\n'
            '  id: "20261113-105723-geometry-nodes",\n'
            '  title: "Geometry Nodes",\n'
            '  kind: "note",\n'
            '  tags: (),\n'
            ')\n\nKeep. #tylog.ref-note("geonode-id")[geonode]\n',
      );
      await storage.writeText(
        'notes/geonode.typ',
        replaceNoteHeader(
          'Other body.\n',
          const NoteMetadataDraft(
            id: 'geonode-id',
            title: 'geonode',
            properties: {
              'import_format': 'logseq',
              'import_source_name': 'geonode.md',
            },
          ),
        ),
      );
      workspace.index = await scanVaultStorage(storage);
      final preview = await workspace.previewDuplicateMerge(
        'notes/Geometry Nodes.typ',
        'notes/geonode.typ',
      );
      await workspace.mergeDuplicate(preview);
      final text = await storage.readText('notes/Geometry Nodes.typ');
      final metadata = scanNote('notes/Geometry Nodes.typ', text);
      expect(text, contains('  date: none,\n  tags: (),\n  aliases:'));
      expect(text, contains('  project: none,\n  properties:'));
      expect(metadata.properties, containsPair('import_format', 'logseq'));
      expect(
        metadata.properties,
        containsPair('import_source_name', 'geonode.md'),
      );
      expect(metadata.aliases, contains('geonode'));
      expect(text, contains('Keep.'));
      expect(text, contains('Other body.'));
      expect(
        text,
        contains(
          '#anthorum.ref-note("20261113-105723-geometry-nodes")[geonode]',
        ),
      );
      expect(await storage.exists('notes/geonode.typ'), isFalse);
      final compile = Process.runSync('typst', [
        'compile',
        '--root',
        root.path,
        '${root.path}/notes/Geometry Nodes.typ',
        '${root.path}/out.pdf',
      ]);
      expect(compile.exitCode, 0, reason: '${compile.stderr}');
    },
  );

  test(
    "a kept short header with tags merges the removed page's tags",
    () async {
      final root = await Directory.systemTemp.createTemp('merge-kept-tags-');
      final storage = LocalVaultStorage(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      final workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      )..vault = vault;
      addTearDown(() async {
        workspace.dispose();
        await deleteTempDir(root);
      });
      await storage.writeText(
        'notes/a.typ',
        '#import "/_system/tylog.typ" as tylog\n\n'
            '#show: tylog.note.with(\n'
            '  id: "a",\n  title: "A",\n  kind: "note",\n  tags: (),\n'
            ')\n\nKeep.\n',
      );
      await storage.writeText(
        'notes/b.typ',
        replaceNoteHeader(
          'Other.\n',
          const NoteMetadataDraft(id: 'b', title: 'B', tags: ['blender']),
        ),
      );
      workspace.index = await scanVaultStorage(storage);
      final preview = await workspace.previewDuplicateMerge(
        'notes/a.typ',
        'notes/b.typ',
      );
      await workspace.mergeDuplicate(preview);
      final text = await storage.readText('notes/a.typ');
      expect(scanNote('notes/a.typ', text).tags, contains('blender'));
      final compile = Process.runSync('typst', [
        'compile',
        '--root',
        root.path,
        '${root.path}/notes/a.typ',
        '${root.path}/out.pdf',
      ]);
      expect(compile.exitCode, 0, reason: '${compile.stderr}');
    },
  );

  test(
    'a kept non-canonical header with other keys is still refused',
    () async {
      final root = await Directory.systemTemp.createTemp('merge-kept-extra-');
      final storage = LocalVaultStorage(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      final workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      )..vault = vault;
      addTearDown(() async {
        workspace.dispose();
        await deleteTempDir(root);
      });
      await storage.writeText(
        'notes/a.typ',
        '#import "/_system/tylog.typ" as tylog\n\n'
            '#show: tylog.note.with(\n'
            '  date: "2026-01-01",\n  id: "a",\n  title: "A",\n'
            '  kind: "note",\n  tags: (),\n)\n\nKeep.\n',
      );
      await storage.writeText(
        'notes/b.typ',
        replaceNoteHeader(
          'Other.\n',
          const NoteMetadataDraft(id: 'b', title: 'B', properties: {'x': '1'}),
        ),
      );
      workspace.index = await scanVaultStorage(storage);
      await expectLater(
        workspace.previewDuplicateMerge('notes/a.typ', 'notes/b.typ'),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('Line 4 of a, “date: "2026-01-01",”'),
          ),
        ),
      );
    },
  );

  test('a page with the short bulk-created header merges', () async {
    final root = await Directory.systemTemp.createTemp('merge-short-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    await storage.writeText(
      'notes/a.typ',
      replaceNoteHeader(
        '= A\n\nKeep.\n',
        const NoteMetadataDraft(id: 'a', title: 'A'),
      ),
    );
    String short(String extra, String body) =>
        '#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(\n'
        '  id: "b",\n  title: "B",\n  kind: "note",\n  tags: (),\n$extra)\n\n$body';
    // An empty property list says nothing that a merge could lose.
    await storage.writeText(
      'notes/b.typ',
      short('  properties: (:),\n', '= B\n\nFrom B.\n'),
    );
    await storage.writeText(
      'daily/d.typ',
      replaceNoteHeader(
        '- saw #tylog.ref-note("b")[B]\n',
        const NoteMetadataDraft(id: 'd', title: 'D'),
      ),
    );
    workspace.index = await scanVaultStorage(storage);
    await workspace.mergeDuplicate(
      await workspace.previewDuplicateMerge('notes/a.typ', 'notes/b.typ'),
    );
    final merged = await storage.readText('notes/a.typ');
    expect(merged, contains('From B.'));
    expect(merged, contains('"B"'));
    expect(await storage.exists('notes/b.typ'), isFalse);
    expect(
      await storage.readText('daily/d.typ'),
      contains('saw #anthorum.ref-note("a")[B]'),
    );
    expect(merged, isNot(contains('part_of')));

    // On one line and without the empty lines, as programs write it.
    const line =
        '#import "/_system/anthorum.typ" as anthorum\n'
        '#show: anthorum.note.with(id: "b", title: "B", kind: "note")\n';
    for (final (gap, body) in [('\n', '= B\n\nOf one.'), ('', 'Of two.')]) {
      await storage.writeText('notes/b.typ', '$line$gap$body\n');
      workspace.index = await scanVaultStorage(storage);
      await workspace.mergeDuplicate(
        await workspace.previewDuplicateMerge('notes/a.typ', 'notes/b.typ'),
      );
    }
    expect(
      await storage.readText('notes/a.typ'),
      allOf(contains('From B.'), contains('Of one.'), contains('Of two.')),
    );

    // Aliases only the index knows survive, and a kept page that already
    // lists the removed name needs no change.
    await storage.writeText('notes/b.typ', short('', '= B\n'));
    final scanned = await scanVaultStorage(storage);
    final kept = scanned.notesByPath['notes/a.typ']!;
    workspace.index = VaultIndex(
      notesByPath: {
        ...scanned.notesByPath,
        'notes/a.typ': kept.copyWith(aliases: [...kept.aliases, 'Old name']),
      },
      backlinksByTarget: scanned.backlinksByTarget,
    );
    await workspace.mergeDuplicate(
      await workspace.previewDuplicateMerge('notes/a.typ', 'notes/b.typ'),
    );
    expect(await storage.readText('notes/a.typ'), contains('"Old name"'));
    expect(await storage.exists('notes/b.typ'), isFalse);

    // A header holding anything else is still refused.
    await storage.writeText(
      'notes/b.typ',
      short('  properties: (x: "1",),\n', '= B\n'),
    );
    workspace.index = await scanVaultStorage(storage);
    await expectLater(
      workspace.previewDuplicateMerge('notes/a.typ', 'notes/b.typ'),
      throwsStateError,
    );
  });

  test('a person page written before kinds became tags merges', () async {
    // Real vault 2026-11-29: "Алешандрэ" (kind person, tags: ()) refused to
    // merge into "Alexandre Pestana" — the canonical header then wrote
    // tags: ("person",), so the app's own older header did not match.
    final root = await Directory.systemTemp.createTemp('merge-kind-tag-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    String person(String id, String title, String tags, String aliases) =>
        '#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(\n'
        '  id: "$id",\n  title: "$title",\n  kind: "person",\n  date: none,\n'
        '  tags: $tags,\n  aliases: $aliases,\n  project: none,\n'
        '  properties: (:),\n)\n\n= $title\n\n';
    await storage.writeText(
      'notes/AlexandrePestana.typ',
      person('ap', 'Alexandre Pestana', '("person",)', '("AlexandrePestana",)'),
    );
    await storage.writeText(
      'notes/Алешандрэ.typ',
      person('al', 'Алешандрэ', '()', '()'),
    );
    await storage.writeText(
      'daily/d.typ',
      replaceNoteHeader(
        '- приходил #tylog.ref-note("al")[Алешандрэ]\n',
        const NoteMetadataDraft(id: 'd', title: 'D'),
      ),
    );
    workspace.index = await scanVaultStorage(storage);
    await workspace.mergeDuplicate(
      await workspace.previewDuplicateMerge(
        'notes/AlexandrePestana.typ',
        'notes/Алешандрэ.typ',
      ),
    );
    expect(await storage.exists('notes/Алешандрэ.typ'), isFalse);
    expect(
      await storage.readText('daily/d.typ'),
      contains('#anthorum.ref-note("ap")[Алешандрэ]'),
    );
    final kept = await storage.readText('notes/AlexandrePestana.typ');
    expect(kept, contains('"Алешандрэ"'));
    expect(kept, contains('kind: "person"'));
  });

  test('a loser page written with the literal kind tag still merges', () async {
    // Headers written before W45.12 carry `tags: ("person",)`; the merge must
    // still separate their header from the body.
    final root = await Directory.systemTemp.createTemp('merge-legacy-tag-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    String person(String id, String title, String tags) =>
        '#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(\n'
        '  id: "$id",\n  title: "$title",\n  kind: "person",\n  date: none,\n'
        '  tags: $tags,\n  aliases: (),\n  project: none,\n'
        '  properties: (:),\n)\n\n= $title\n\nMet at the fair.\n';
    await storage.writeText(
      'notes/Ana Silva.typ',
      person('ana', 'Ana Silva', '()'),
    );
    await storage.writeText(
      'notes/Ana.typ',
      person('ana2', 'Ana', '("person",)'),
    );
    workspace.index = await scanVaultStorage(storage);
    await workspace.mergeDuplicate(
      await workspace.previewDuplicateMerge(
        'notes/Ana Silva.typ',
        'notes/Ana.typ',
      ),
    );
    expect(await storage.exists('notes/Ana.typ'), isFalse);
    expect(
      await storage.readText('notes/Ana Silva.typ'),
      contains('Met at the fair.'),
    );
  });

  test('merge drops the removed title heading and empty sections', () async {
    final root = await Directory.systemTemp.createTemp('merge-heading-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    await storage.writeText(
      'notes/a.typ',
      replaceNoteHeader(
        '= A\n\nKeep.\n',
        const NoteMetadataDraft(id: 'a', title: 'A'),
      ),
    );
    await storage.writeText(
      'notes/b.typ',
      replaceNoteHeader(
        '= B\n\nFrom B.\n',
        const NoteMetadataDraft(id: 'b', title: 'B'),
      ),
    );
    await storage.writeText(
      'notes/c.typ',
      replaceNoteHeader(
        '= c\n',
        const NoteMetadataDraft(id: 'c', title: 'C page'),
      ),
    );
    for (final lose in ['notes/b.typ', 'notes/c.typ']) {
      workspace.index = await scanVaultStorage(storage);
      await workspace.mergeDuplicate(
        await workspace.previewDuplicateMerge('notes/a.typ', lose),
      );
    }
    final result = await storage.readText('notes/a.typ');
    expect(result, contains('Keep.\n\n== Merged from B\n\nFrom B.'));
    expect(result, isNot(contains('\n= B')));
    expect(result, isNot(contains('Merged from C page')));
    expect(await storage.exists('notes/c.typ'), isFalse);
  });

  test('merges a cross-folder body with labelled links and tasks', () async {
    final root = await Directory.systemTemp.createTemp('merge-links-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    await storage.createDirectory('projects');
    await storage.writeText(
      'projects/a.typ',
      replaceNoteHeader('Keep.', const NoteMetadataDraft(id: 'a', title: 'A')),
    );
    await storage.writeText(
      'notes/b.typ',
      replaceNoteHeader(
        '- in #tylog.ref-note("Portugal")[Portugal]\n'
        '#tylog.task(id: "t1", text: "Call")\n',
        const NoteMetadataDraft(id: 'b', title: 'B'),
      ),
    );
    workspace.index = await scanVaultStorage(storage);
    await workspace.mergeDuplicate(
      await workspace.previewDuplicateMerge('projects/a.typ', 'notes/b.typ'),
    );
    expect(
      await storage.readText('projects/a.typ'),
      contains('#anthorum.ref-note("Portugal")[Portugal]'),
    );
    expect(await storage.exists('notes/b.typ'), isFalse);
  });

  test(
    'merges cross-folder prose with bullet and middle-dot separators',
    () async {
      final root = await Directory.systemTemp.createTemp('merge-separators-');
      final storage = LocalVaultStorage(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      final workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      )..vault = vault;
      addTearDown(() async {
        workspace.dispose();
        await deleteTempDir(root);
      });
      await storage.createDirectory('notes/other');
      await storage.writeText(
        'notes/a.typ',
        replaceNoteHeader(
          'Keep.',
          const NoteMetadataDraft(id: 'a', title: 'A'),
        ),
      );
      await storage.writeText(
        'notes/other/b.typ',
        replaceNoteHeader(
          'Agenda • review · next steps.',
          const NoteMetadataDraft(id: 'b', title: 'B'),
        ),
      );
      workspace.index = await scanVaultStorage(storage);
      await workspace.mergeDuplicate(
        await workspace.previewDuplicateMerge(
          'notes/a.typ',
          'notes/other/b.typ',
        ),
      );
      final result = await storage.readText('notes/a.typ');
      expect(result, contains('Agenda • review · next steps.'));
      expect(await storage.exists('notes/other/b.typ'), isFalse);
      final decisions = await loadDecisions(storage);
      expect(decisions.any((row) => row.source == 'duplicate-merge'), isTrue);
      // The loser's title became a survivor alias, so only its id redirects.
      final redirects = decisions
          .where((row) => row.source == redirectDecisionSource)
          .map((row) => (row.item, row.target, row.context))
          .toList();
      expect(redirects, contains(('b', 'a', 'merge')));
      expect(redirects.map((row) => row.$1), isNot(contains('B')));
      expect(
        decisions
            .where(
              (row) => row.source == redirectDecisionSource && row.item == 'b',
            )
            .single
            .target,
        'a',
      );
      final compile = Process.runSync('typst', [
        'compile',
        '--root',
        root.path,
        '${root.path}/notes/a.typ',
        '${root.path}/out.pdf',
      ]);
      expect(compile.exitCode, 0, reason: '${compile.stderr}');
    },
  );
  test('merges cross-folder prose with emoji', () async {
    final root = await Directory.systemTemp.createTemp('merge-emoji-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    await storage.createDirectory('notes/other');
    await storage.writeText(
      'notes/a.typ',
      replaceNoteHeader('Keep.', const NoteMetadataDraft(id: 'a', title: 'A')),
    );
    await storage.writeText(
      'notes/other/b.typ',
      replaceNoteHeader(
        'Progress ✅ and team 👩‍💻.',
        const NoteMetadataDraft(id: 'b', title: 'B'),
      ),
    );
    workspace.index = await scanVaultStorage(storage);
    await workspace.mergeDuplicate(
      await workspace.previewDuplicateMerge('notes/a.typ', 'notes/other/b.typ'),
    );
    final result = await storage.readText('notes/a.typ');
    expect(result, contains('Progress ✅ and team 👩‍💻.'));
    expect(await storage.exists('notes/other/b.typ'), isFalse);
    expect(await loadDecisions(storage), isNotEmpty);
    final compile = Process.runSync('typst', [
      'compile',
      '--root',
      root.path,
      '${root.path}/notes/a.typ',
      '${root.path}/out.pdf',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stderr}');
  });
  test('merges cross-folder prose with arrow symbols', () async {
    final root = await Directory.systemTemp.createTemp('merge-arrow-symbols-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    await storage.createDirectory('notes/other');
    await storage.writeText(
      'notes/a.typ',
      replaceNoteHeader('Keep.', const NoteMetadataDraft(id: 'a', title: 'A')),
    );
    await storage.writeText(
      'notes/other/b.typ',
      replaceNoteHeader(
        'Flow: input → output ← feedback ↔ review.',
        const NoteMetadataDraft(id: 'b', title: 'B'),
      ),
    );
    workspace.index = await scanVaultStorage(storage);
    await workspace.mergeDuplicate(
      await workspace.previewDuplicateMerge('notes/a.typ', 'notes/other/b.typ'),
    );
    final result = await storage.readText('notes/a.typ');
    expect(result, contains('Flow: input → output ← feedback ↔ review.'));
    expect(await storage.exists('notes/other/b.typ'), isFalse);
    expect(await loadDecisions(storage), isNotEmpty);
    final compile = Process.runSync('typst', [
      'compile',
      '--root',
      root.path,
      '${root.path}/notes/a.typ',
      '${root.path}/out.pdf',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stderr}');
  });
  test('merges cross-folder prose with mathematical symbols', () async {
    final root = await Directory.systemTemp.createTemp('merge-math-symbols-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    await storage.createDirectory('notes/other');
    await storage.writeText(
      'notes/a.typ',
      replaceNoteHeader('Keep.', const NoteMetadataDraft(id: 'a', title: 'A')),
    );
    await storage.writeText(
      'notes/other/b.typ',
      replaceNoteHeader(
        'Results: 3 × 4 ÷ 2 ≠ 5; 6 ≤ 7 ≥ 4; ∞.',
        const NoteMetadataDraft(id: 'b', title: 'B'),
      ),
    );
    workspace.index = await scanVaultStorage(storage);
    await workspace.mergeDuplicate(
      await workspace.previewDuplicateMerge('notes/a.typ', 'notes/other/b.typ'),
    );
    final result = await storage.readText('notes/a.typ');
    expect(result, contains('Results: 3 × 4 ÷ 2 ≠ 5; 6 ≤ 7 ≥ 4; ∞.'));
    expect(await storage.exists('notes/other/b.typ'), isFalse);
    expect(await loadDecisions(storage), isNotEmpty);
    final compile = Process.runSync('typst', [
      'compile',
      '--root',
      root.path,
      '${root.path}/notes/a.typ',
      '${root.path}/out.pdf',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stderr}');
  });
  test('merges cross-folder prose with common symbols', () async {
    final root = await Directory.systemTemp.createTemp('merge-symbols-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    await storage.createDirectory('notes/other');
    await storage.writeText(
      'notes/a.typ',
      replaceNoteHeader('Keep.', const NoteMetadataDraft(id: 'a', title: 'A')),
    );
    await storage.writeText(
      'notes/other/b.typ',
      replaceNoteHeader(
        'Copyright © 2026; registered ®; 20 °C ± 2.',
        const NoteMetadataDraft(id: 'b', title: 'B'),
      ),
    );
    workspace.index = await scanVaultStorage(storage);
    await workspace.mergeDuplicate(
      await workspace.previewDuplicateMerge('notes/a.typ', 'notes/other/b.typ'),
    );
    final result = await storage.readText('notes/a.typ');
    expect(result, contains('Copyright © 2026; registered ®; 20 °C ± 2.'));
    expect(await storage.exists('notes/other/b.typ'), isFalse);
    expect(await loadDecisions(storage), isNotEmpty);
    final compile = Process.runSync('typst', [
      'compile',
      '--root',
      root.path,
      '${root.path}/notes/a.typ',
      '${root.path}/out.pdf',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stderr}');
  });
  test('merges cross-folder prose with currency symbols', () async {
    final root = await Directory.systemTemp.createTemp('merge-currency-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    await storage.createDirectory('notes/other');
    await storage.writeText(
      'notes/a.typ',
      replaceNoteHeader('Keep.', const NoteMetadataDraft(id: 'a', title: 'A')),
    );
    await storage.writeText(
      'notes/other/b.typ',
      replaceNoteHeader(
        'Budget: €20, £30, ¥400.',
        const NoteMetadataDraft(id: 'b', title: 'B'),
      ),
    );
    workspace.index = await scanVaultStorage(storage);
    final preview = await workspace.previewDuplicateMerge(
      'notes/a.typ',
      'notes/other/b.typ',
    );
    await workspace.mergeDuplicate(preview);
    expect(
      await storage.readText('notes/a.typ'),
      contains('Budget: €20, £30, ¥400.'),
    );
    expect(await storage.exists('notes/other/b.typ'), isFalse);
    expect(await loadDecisions(storage), isNotEmpty);
    final compile = Process.runSync('typst', [
      'compile',
      '--root',
      root.path,
      '${root.path}/notes/a.typ',
      '${root.path}/out.pdf',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stderr}');
  });
  test('merges cross-folder prose with typographic punctuation', () async {
    final root = await Directory.systemTemp.createTemp('merge-typography-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    await storage.createDirectory('notes/other');
    await storage.writeText(
      'notes/a.typ',
      replaceNoteHeader('Keep.', const NoteMetadataDraft(id: 'a', title: 'A')),
    );
    await storage.writeText(
      'notes/other/b.typ',
      replaceNoteHeader(
        '“Quoted” — pages 1–3…',
        const NoteMetadataDraft(id: 'b', title: 'B'),
      ),
    );
    workspace.index = await scanVaultStorage(storage);
    await workspace.mergeDuplicate(
      await workspace.previewDuplicateMerge('notes/a.typ', 'notes/other/b.typ'),
    );
    final result = await storage.readText('notes/a.typ');
    expect(result, contains('“Quoted” — pages 1–3…'));
    expect(await storage.exists('notes/other/b.typ'), isFalse);
    expect(await loadDecisions(storage), isNotEmpty);
    final compile = Process.runSync('typst', [
      'compile',
      '--root',
      root.path,
      '${root.path}/notes/a.typ',
      '${root.path}/out.pdf',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stderr}');
  });
  test(
    'merges cross-folder prose with percent signs and vertical bars',
    () async {
      final root = await Directory.systemTemp.createTemp('merge-percent-');
      final storage = LocalVaultStorage(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      final workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      )..vault = vault;
      addTearDown(() async {
        workspace.dispose();
        await deleteTempDir(root);
      });
      await storage.createDirectory('notes/other');
      await storage.writeText(
        'notes/a.typ',
        replaceNoteHeader(
          'Keep.',
          const NoteMetadataDraft(id: 'a', title: 'A'),
        ),
      );
      await storage.writeText(
        'notes/other/b.typ',
        replaceNoteHeader(
          'Progress: 50% | remaining: 50%.',
          const NoteMetadataDraft(id: 'b', title: 'B'),
        ),
      );
      workspace.index = await scanVaultStorage(storage);
      await workspace.mergeDuplicate(
        await workspace.previewDuplicateMerge(
          'notes/a.typ',
          'notes/other/b.typ',
        ),
      );
      final result = await storage.readText('notes/a.typ');
      expect(result, contains('Progress: 50% | remaining: 50%.'));
      expect(await storage.exists('notes/other/b.typ'), isFalse);
      expect(await loadDecisions(storage), isNotEmpty);
      final compile = Process.runSync('typst', [
        'compile',
        '--root',
        root.path,
        '${root.path}/notes/a.typ',
        '${root.path}/out.pdf',
      ]);
      expect(compile.exitCode, 0, reason: '${compile.stderr}');
    },
  );
  test(
    'merges matching custom text properties and rejects disagreements',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'merge-matching-property-',
      );
      final storage = LocalVaultStorage(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      final workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      )..vault = vault;
      addTearDown(() async {
        workspace.dispose();
        await deleteTempDir(root);
      });
      for (final id in ['a', 'b']) {
        await storage.writeText(
          'notes/$id.typ',
          replaceNoteHeader(
            'Body $id.\n',
            NoteMetadataDraft(
              id: id,
              title: id.toUpperCase(),
              properties: const {'role': 'author'},
            ),
          ),
        );
      }
      workspace.index = await scanVaultStorage(storage);
      final preview = await workspace.previewDuplicateMerge(
        'notes/a.typ',
        'notes/b.typ',
      );
      await workspace.mergeDuplicate(preview);
      final result = await storage.readText('notes/a.typ');
      expect(scanNote('notes/a.typ', result).properties['role'], 'author');
      expect(result, contains('Body b.'));
      expect(await storage.exists('notes/b.typ'), isFalse);
      expect(await loadDecisions(storage), isNotEmpty);
      final compile = Process.runSync('typst', [
        'compile',
        '--root',
        root.path,
        '${root.path}/notes/a.typ',
        '${root.path}/out.pdf',
      ]);
      expect(compile.exitCode, 0, reason: '${compile.stderr}');
      await storage.writeText(
        'notes/c.typ',
        replaceNoteHeader(
          '',
          const NoteMetadataDraft(
            id: 'c',
            title: 'C',
            properties: {'role': 'editor'},
          ),
        ),
      );
      workspace.index = await scanVaultStorage(storage);
      await expectLater(
        workspace.previewDuplicateMerge('notes/a.typ', 'notes/c.typ'),
        throwsStateError,
      );
      expect(await storage.readText('notes/a.typ'), result);
      expect(await storage.exists('notes/c.typ'), isTrue);
    },
  );
  test(
    'merges matching scalar properties and rejects differing values',
    () async {
      final root = await Directory.systemTemp.createTemp('merge-scalars-');
      final storage = LocalVaultStorage(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      final workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      )..vault = vault;
      addTearDown(() async {
        workspace.dispose();
        await deleteTempDir(root);
      });
      for (final id in ['a', 'b']) {
        await storage.writeText(
          'notes/$id.typ',
          replaceNoteHeader(
            'Body $id.',
            NoteMetadataDraft(
              id: id,
              title: id.toUpperCase(),
              properties: const {'count': 3, 'enabled': true, 'empty': null},
            ),
          ),
        );
      }
      workspace.index = await scanVaultStorage(storage);
      await workspace.mergeDuplicate(
        await workspace.previewDuplicateMerge('notes/a.typ', 'notes/b.typ'),
      );
      final result = await storage.readText('notes/a.typ');
      expect(
        scanNote('notes/a.typ', result).properties,
        containsPair('count', 3),
      );
      expect(
        scanNote('notes/a.typ', result).properties,
        containsPair('enabled', true),
      );
      expect(
        scanNote('notes/a.typ', result).properties,
        containsPair('empty', null),
      );
      expect(result, contains('Body b.'));
      expect(await storage.exists('notes/b.typ'), isFalse);
      final compile = Process.runSync('typst', [
        'compile',
        '--root',
        root.path,
        '${root.path}/notes/a.typ',
        '${root.path}/out.pdf',
      ]);
      expect(compile.exitCode, 0, reason: '${compile.stderr}');
      await storage.writeText(
        'notes/c.typ',
        replaceNoteHeader(
          '',
          const NoteMetadataDraft(
            id: 'c',
            title: 'C',
            properties: {'count': 4},
          ),
        ),
      );
      workspace.index = await scanVaultStorage(storage);
      await expectLater(
        workspace.previewDuplicateMerge('notes/a.typ', 'notes/c.typ'),
        throwsStateError,
      );
      expect(await storage.readText('notes/a.typ'), result);
      expect(await storage.exists('notes/c.typ'), isTrue);
    },
  );
  test('merges cross-folder prose with decomposed accents', () async {
    final root = await Directory.systemTemp.createTemp('merge-accents-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    await storage.createDirectory('notes/other');
    await storage.writeText(
      'notes/a.typ',
      replaceNoteHeader('First.', const NoteMetadataDraft(id: 'a', title: 'A')),
    );
    const body = 'Cafe\u0301 and ac\u0327a\u0303o.';
    await storage.writeText(
      'notes/other/b.typ',
      replaceNoteHeader(body, const NoteMetadataDraft(id: 'b', title: 'B')),
    );
    workspace.index = await scanVaultStorage(storage);
    await workspace.mergeDuplicate(
      await workspace.previewDuplicateMerge('notes/a.typ', 'notes/other/b.typ'),
    );
    final result = await storage.readText('notes/a.typ');
    expect(result, contains(body));
    expect(await storage.exists('notes/other/b.typ'), isFalse);
    expect(await loadDecisions(storage), isNotEmpty);
    final compile = Process.runSync('typst', [
      'compile',
      '--root',
      root.path,
      '${root.path}/notes/a.typ',
      '${root.path}/out.pdf',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stderr}');
  });
  test('merges cross-folder prose with ampersands and plus signs', () async {
    final root = await Directory.systemTemp.createTemp('merge-punctuation-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    await storage.createDirectory('notes/other');
    await storage.writeText(
      'notes/a.typ',
      replaceNoteHeader(
        'Keep.\n',
        const NoteMetadataDraft(id: 'a', title: 'A'),
      ),
    );
    await storage.writeText(
      'notes/other/b.typ',
      replaceNoteHeader(
        'Research & development + operations.\n',
        const NoteMetadataDraft(id: 'b', title: 'B'),
      ),
    );
    workspace.index = await scanVaultStorage(storage);
    final preview = await workspace.previewDuplicateMerge(
      'notes/a.typ',
      'notes/other/b.typ',
    );
    await workspace.mergeDuplicate(preview);
    final result = await storage.readText('notes/a.typ');
    expect(result, contains('Research & development + operations.'));
    expect(await storage.exists('notes/other/b.typ'), isFalse);
    expect(await loadDecisions(storage), isNotEmpty);
    final compile = Process.runSync('typst', [
      'compile',
      '--root',
      root.path,
      '${root.path}/notes/a.typ',
      '${root.path}/out.pdf',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stderr}');
  });
  test('merges inline raw text from another folder', () async {
    final root = await Directory.systemTemp.createTemp('merge-raw-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    await storage.createDirectory('notes/other');
    await storage.writeText(
      'notes/a.typ',
      replaceNoteHeader(
        'Keep.\n',
        const NoteMetadataDraft(id: 'a', title: 'A'),
      ),
    );
    await storage.writeText(
      'notes/other/b.typ',
      replaceNoteHeader(
        'Run `hello-world`.\n',
        const NoteMetadataDraft(id: 'b', title: 'B'),
      ),
    );
    workspace.index = await scanVaultStorage(storage);
    final preview = await workspace.previewDuplicateMerge(
      'notes/a.typ',
      'notes/other/b.typ',
    );
    await workspace.mergeDuplicate(preview);
    expect(
      await storage.readText('notes/a.typ'),
      contains('Run `hello-world`.'),
    );
    expect(await storage.exists('notes/other/b.typ'), isFalse);
    expect(await loadDecisions(storage), isNotEmpty);
    final compile = Process.runSync('typst', [
      'compile',
      '--root',
      root.path,
      '${root.path}/notes/a.typ',
      '${root.path}/out.pdf',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stderr}');
  });
  test('merges canonical custom properties and refuses conflicts', () async {
    final root = await Directory.systemTemp.createTemp('merge-properties-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    await storage.writeText(
      'notes/a.typ',
      replaceNoteHeader(
        'Keep.\n',
        const NoteMetadataDraft(
          id: 'a',
          title: 'A',
          properties: {'existing': 'kept'},
        ),
      ),
    );
    await storage.writeText(
      'notes/b.typ',
      replaceNoteHeader(
        'Other.\n',
        const NoteMetadataDraft(
          id: 'b',
          title: 'B',
          properties: {'custom': 'value', 'count': 3},
        ),
      ),
    );
    workspace.index = await scanVaultStorage(storage);
    final preview = await workspace.previewDuplicateMerge(
      'notes/a.typ',
      'notes/b.typ',
    );
    await workspace.mergeDuplicate(preview);
    final text = await storage.readText('notes/a.typ');
    expect(
      scanNote('notes/a.typ', text).properties,
      containsPair('existing', 'kept'),
    );
    expect(
      scanNote('notes/a.typ', text).properties,
      containsPair('custom', 'value'),
    );
    expect(scanNote('notes/a.typ', text).properties, containsPair('count', 3));
    expect(text, contains('Other.'));
    expect(await storage.exists('notes/b.typ'), isFalse);
    expect(await loadDecisions(storage), isNotEmpty);
    final compile = Process.runSync('typst', [
      'compile',
      '--root',
      root.path,
      '${root.path}/notes/a.typ',
      '${root.path}/out.pdf',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stderr}');
    await storage.writeText(
      'notes/c.typ',
      replaceNoteHeader(
        '',
        const NoteMetadataDraft(
          id: 'c',
          title: 'C',
          properties: {'custom': 'different'},
        ),
      ),
    );
    workspace.index = await scanVaultStorage(storage);
    await expectLater(
      workspace.previewDuplicateMerge('notes/a.typ', 'notes/c.typ'),
      throwsStateError,
    );
    expect(await storage.exists('notes/c.typ'), isTrue);
    expect(await storage.readText('notes/a.typ'), text);
  });
  test(
    'pages that differ only in import_source_name merge, keeping the kept page\'s value',
    () async {
      final root = await Directory.systemTemp.createTemp('merge-import-name-');
      final storage = LocalVaultStorage(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      final workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      )..vault = vault;
      addTearDown(() async {
        workspace.dispose();
        await deleteTempDir(root);
      });
      await storage.writeText(
        'notes/kaino.typ',
        replaceNoteHeader(
          'Keep.\n',
          const NoteMetadataDraft(
            id: 'kaino',
            title: 'Kaino',
            properties: {
              'import_format': 'logseq',
              'import_source_name': 'kaino.md',
            },
          ),
        ),
      );
      await storage.writeText(
        'notes/kaino-duplicate.typ',
        replaceNoteHeader(
          'Other.\n',
          const NoteMetadataDraft(
            id: 'kaino-duplicate',
            title: 'кайно',
            properties: {
              'import_format': 'logseq',
              'import_source_name': 'кайно.md',
            },
          ),
        ),
      );
      workspace.index = await scanVaultStorage(storage);
      await workspace.mergeDuplicate(
        await workspace.previewDuplicateMerge(
          'notes/kaino.typ',
          'notes/kaino-duplicate.typ',
        ),
      );
      final text = await storage.readText('notes/kaino.typ');
      final merged = scanNote('notes/kaino.typ', text);
      final properties = merged.properties;
      expect(properties, containsPair('import_format', 'logseq'));
      expect(properties, containsPair('import_source_name', 'kaino.md'));
      expect(merged.aliases, contains('кайно'));
      expect(text, contains('кайно'));
      expect(await storage.exists('notes/kaino-duplicate.typ'), isFalse);
      final compile = Process.runSync('typst', [
        'compile',
        '--root',
        root.path,
        '${root.path}/notes/kaino.typ',
        '${root.path}/out.pdf',
      ]);
      expect(compile.exitCode, 0, reason: '${compile.stderr}');
    },
  );
  test('a merge that stopped before the delete can be done again', () async {
    final root = await Directory.systemTemp.createTemp('merge-again-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    // The kept page has the other's list already.
    for (final (id, text) in [('a', 'Keep.\n'), ('b', 'Other.\n')]) {
      await storage.writeText(
        'notes/$id.typ',
        replaceNoteHeader(
          text,
          NoteMetadataDraft(
            id: id,
            title: id.toUpperCase(),
            properties: const {
              'places': ['one', 'two'],
            },
          ),
        ),
      );
    }
    workspace.index = await scanVaultStorage(storage);
    await workspace.mergeDuplicate(
      await workspace.previewDuplicateMerge('notes/a.typ', 'notes/b.typ'),
    );
    expect(await storage.exists('notes/b.typ'), isFalse);
    final note = scanNote('notes/a.typ', await storage.readText('notes/a.typ'));
    expect(note.properties['places'], ['one', 'two']);
  });

  test('a differing non-import property still refuses', () async {
    final root = await Directory.systemTemp.createTemp('merge-status-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    for (final entry in {'a': 'open', 'b': 'closed'}.entries) {
      await storage.writeText(
        'notes/${entry.key}.typ',
        replaceNoteHeader(
          '',
          NoteMetadataDraft(
            id: entry.key,
            title: entry.key.toUpperCase(),
            properties: {'status': entry.value},
          ),
        ),
      );
    }
    workspace.index = await scanVaultStorage(storage);
    await expectLater(
      workspace.previewDuplicateMerge('notes/a.typ', 'notes/b.typ'),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'Both pages have the property status.',
        ),
      ),
    );
  });
  test('merge preview reads candidate notes concurrently', () async {
    final root = await Directory.systemTemp.createTemp('merge-parallel-');
    final storage = _DelayedStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    for (var i = 0; i < 12; i++) {
      await storage.writeText(
        'notes/$i.typ',
        replaceNoteHeader('', NoteMetadataDraft(id: 'n$i', title: 'N$i')),
      );
    }
    workspace.index = await scanVaultStorage(storage);
    storage.maxActiveReads = 0;
    await workspace.previewDuplicateMerge('notes/0.typ', 'notes/1.typ');
    expect(storage.maxActiveReads, greaterThan(1));
    expect(storage.maxActiveReads, lessThanOrEqualTo(4));
  });
  test(
    'preserves a canonical duplicate date and project, rejecting conflicts',
    () async {
      final root = await Directory.systemTemp.createTemp('merge-metadata-');
      final storage = LocalVaultStorage(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      final workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      )..vault = vault;
      addTearDown(() async {
        workspace.dispose();
        await deleteTempDir(root);
      });
      await storage.writeText(
        'notes/a.typ',
        replaceNoteHeader(
          'Keep.\n',
          const NoteMetadataDraft(id: 'a', title: 'A'),
        ),
      );
      await storage.writeText(
        'notes/b.typ',
        replaceNoteHeader(
          'Other.\n',
          const NoteMetadataDraft(
            id: 'b',
            title: 'B',
            date: '2026-11-04',
            project: 'project-one',
          ),
        ),
      );
      workspace.index = await scanVaultStorage(storage);
      final preview = await workspace.previewDuplicateMerge(
        'notes/a.typ',
        'notes/b.typ',
      );
      await workspace.mergeDuplicate(preview);
      final result = await storage.readText('notes/a.typ');
      final merged = scanNote('notes/a.typ', result);
      expect(merged.date, '2026-11-04');
      expect(merged.project, 'project-one');
      expect(result, contains('Other.'));
      expect(await storage.exists('notes/b.typ'), isFalse);
      final compile = Process.runSync('typst', [
        'compile',
        '--root',
        root.path,
        '${root.path}/notes/a.typ',
        '${root.path}/out.pdf',
      ]);
      expect(compile.exitCode, 0, reason: '${compile.stderr}');
      await storage.writeText(
        'notes/c.typ',
        replaceNoteHeader(
          '',
          const NoteMetadataDraft(id: 'c', title: 'C', date: '2026-11-05'),
        ),
      );
      workspace.index = await scanVaultStorage(storage);
      await expectLater(
        workspace.previewDuplicateMerge('notes/a.typ', 'notes/c.typ'),
        throwsStateError,
      );
      expect(await storage.exists('notes/c.typ'), isTrue);
    },
  );
  test('merges a cross-folder body containing a web URL', () async {
    final root = await Directory.systemTemp.createTemp('merge-url-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    await storage.createDirectory('notes/other');
    await storage.writeText(
      'notes/a.typ',
      replaceNoteHeader(
        'Keep.\n',
        const NoteMetadataDraft(id: 'a', title: 'A'),
      ),
    );
    await storage.writeText(
      'notes/other/b.typ',
      replaceNoteHeader(
        'See https://example.com/path.\n',
        const NoteMetadataDraft(id: 'b', title: 'B'),
      ),
    );
    workspace.index = await scanVaultStorage(storage);
    final preview = await workspace.previewDuplicateMerge(
      'notes/a.typ',
      'notes/other/b.typ',
    );
    await workspace.mergeDuplicate(preview);
    expect(
      await storage.readText('notes/a.typ'),
      contains('See https://example.com/path.'),
    );
    expect(await storage.exists('notes/other/b.typ'), isFalse);
    expect(await loadDecisions(storage), isNotEmpty);
    final compile = Process.runSync('typst', [
      'compile',
      '--root',
      root.path,
      '${root.path}/notes/a.typ',
      '${root.path}/out.pdf',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stderr}');
  });
  test('merges headings and lists from another folder', () async {
    final root = await Directory.systemTemp.createTemp('merge-list-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    await storage.createDirectory('notes/other');
    await storage.writeText(
      'notes/a.typ',
      replaceNoteHeader(
        'Original.\n',
        const NoteMetadataDraft(id: 'a', title: 'A'),
      ),
    );
    await storage.writeText(
      'notes/other/b.typ',
      replaceNoteHeader(
        '= Details\n\n- First item\n- *Second* item\n',
        const NoteMetadataDraft(id: 'b', title: 'B'),
      ),
    );
    workspace.index = await scanVaultStorage(storage);
    final preview = await workspace.previewDuplicateMerge(
      'notes/a.typ',
      'notes/other/b.typ',
    );
    await workspace.mergeDuplicate(preview);
    final text = await storage.readText('notes/a.typ');
    expect(text, contains('= Details\n\n- First item\n- *Second* item'));
    expect(await storage.exists('notes/other/b.typ'), isFalse);
    expect(await loadDecisions(storage), isNotEmpty);
    final compile = Process.runSync('typst', [
      'compile',
      '--root',
      root.path,
      '${root.path}/notes/a.typ',
      '${root.path}/out.pdf',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stderr}');
  });
  test('merges emphasized text from another folder', () async {
    final root = await Directory.systemTemp.createTemp('merge-emphasis-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    await storage.createDirectory('notes/other');
    await storage.writeText(
      'notes/a.typ',
      replaceNoteHeader(
        'Original.\n',
        const NoteMetadataDraft(id: 'a', title: 'A'),
      ),
    );
    await storage.writeText(
      'notes/other/b.typ',
      replaceNoteHeader(
        'A *bold* and _emphasized_ paragraph.\n',
        const NoteMetadataDraft(id: 'b', title: 'B'),
      ),
    );
    await storage.writeText(
      'notes/ref.typ',
      '#import "/_system/tylog.typ" as tylog\n#tylog.ref-note("b")[B]\n',
    );
    workspace.index = await scanVaultStorage(storage);
    final preview = await workspace.previewDuplicateMerge(
      'notes/a.typ',
      'notes/other/b.typ',
    );
    expect(
      preview.files,
      containsAll(['notes/a.typ', 'notes/other/b.typ', 'notes/ref.typ']),
    );
    await workspace.mergeDuplicate(preview);
    final text = await storage.readText('notes/a.typ');
    expect(text, contains('A *bold* and _emphasized_ paragraph.'));
    expect(
      await storage.readText('notes/ref.typ'),
      contains('#tylog.ref-note("a")'),
    );
    expect(await storage.exists('notes/other/b.typ'), isFalse);
    expect(await loadDecisions(storage), isNotEmpty);
    final compile = Process.runSync('typst', [
      'compile',
      '--root',
      root.path,
      '${root.path}/notes/a.typ',
      '${root.path}/out.pdf',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stderr}');
  });
  test('merges a plain body from another folder', () async {
    final root = await Directory.systemTemp.createTemp('merge-folders-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    await storage.createDirectory('notes/other');
    await storage.writeText(
      'notes/a.typ',
      replaceNoteHeader(
        'Original.\n',
        const NoteMetadataDraft(id: 'a', title: 'A'),
      ),
    );
    await storage.writeText(
      'notes/other/b.typ',
      replaceNoteHeader(
        'A useful plain paragraph.\n',
        const NoteMetadataDraft(id: 'b', title: 'B'),
      ),
    );
    workspace.index = await scanVaultStorage(storage);
    final preview = await workspace.previewDuplicateMerge(
      'notes/a.typ',
      'notes/other/b.typ',
    );
    await storage.writeText(
      'notes/other/b.typ',
      replaceNoteHeader(
        '#image("photo.png")\n',
        const NoteMetadataDraft(id: 'b', title: 'B'),
      ),
    );
    await expectLater(
      workspace.previewDuplicateMerge('notes/a.typ', 'notes/other/b.typ'),
      throwsStateError,
    );
    await storage.writeText(
      'notes/other/b.typ',
      replaceNoteHeader(
        'A useful plain paragraph.\n',
        const NoteMetadataDraft(id: 'b', title: 'B'),
      ),
    );
    await workspace.mergeDuplicate(preview);
    final text = await storage.readText('notes/a.typ');
    expect(text, contains('A useful plain paragraph.'));
    expect(await storage.exists('notes/other/b.typ'), isFalse);
    expect(await loadDecisions(storage), isNotEmpty);
    final compile = Process.runSync('typst', [
      'compile',
      '--root',
      root.path,
      '${root.path}/notes/a.typ',
      '${root.path}/out.pdf',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stderr}');
  });
  test(
    'preview and merge an empty duplicate, preserving metadata and links',
    () async {
      final root = await Directory.systemTemp.createTemp('merge-test-');
      final storage = LocalVaultStorage(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      final workspace =
          WorkspaceController(
              taskScheduler: TaskScheduler(),
              reconcileTasks: (_) async {},
            )
            ..vault = vault
            ..deviceId = 'test';
      addTearDown(() async {
        workspace.dispose();
        await deleteTempDir(root);
      });
      await storage.writeText(
        'notes/keep.typ',
        replaceNoteHeader(
          'Keep body\n',
          const NoteMetadataDraft(
            id: 'keep',
            title: 'Teo',
            aliases: ['A'],
            properties: {
              'part_of': ['parent-a'],
              'custom': 'keep',
            },
          ),
        ),
      );
      await storage.writeText(
        'notes/lose.typ',
        replaceNoteHeader(
          '',
          const NoteMetadataDraft(
            id: 'lose',
            title: 'André',
            aliases: ['B'],
            properties: {
              'part_of': ['parent-b'],
            },
          ),
        ),
      );
      await storage.writeText(
        'notes/ref.typ',
        '#import "/_system/tylog.typ" as tylog\n#tylog.ref-note("lose")[André] and #tylog.ref-note("B")[custom]\n',
      );
      workspace.index = await scanVaultStorage(storage);
      final preview = await workspace.previewDuplicateMerge(
        'notes/keep.typ',
        'notes/lose.typ',
      );
      expect(preview.files.toSet(), {
        'notes/keep.typ',
        'notes/lose.typ',
        'notes/ref.typ',
      });
      await workspace.mergeDuplicate(preview);
      final keep = scanNote(
        'notes/keep.typ',
        await storage.readText('notes/keep.typ'),
      );
      expect(keep.aliases.toSet(), containsAll(['A', 'B', 'André']));
      expect(keep.partOf.toSet(), {'parent-a', 'parent-b'});
      expect(keep.properties['custom'], 'keep');
      expect(await storage.readText('notes/keep.typ'), contains('Keep body'));
      expect(await storage.exists('notes/lose.typ'), isFalse);
      expect(
        await storage.readText('notes/ref.typ'),
        contains('#tylog.ref-note("keep")'),
      );
      expect(await loadDecisions(storage), isNotEmpty);
      for (final path in ['notes/keep.typ', 'notes/ref.typ']) {
        final compile = Process.runSync('typst', [
          'compile',
          '--root',
          root.path,
          '${root.path}/$path',
          '${root.path}/out.pdf',
        ]);
        expect(compile.exitCode, 0, reason: '${compile.stderr}');
      }
    },
  );

  test(
    'merges a canonical duplicate with body and repoints its links',
    () async {
      final root = await Directory.systemTemp.createTemp('merge-test-');
      final storage = LocalVaultStorage(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      final workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      )..vault = vault;
      addTearDown(() async {
        workspace.dispose();
        await deleteTempDir(root);
      });
      await storage.writeText(
        'notes/a.typ',
        replaceNoteHeader('', const NoteMetadataDraft(id: 'a', title: 'A')),
      );
      await storage.writeText(
        'notes/b.typ',
        replaceNoteHeader(
          'Important body with #tylog.ref-note("b")[B].\n',
          const NoteMetadataDraft(id: 'b', title: 'B'),
        ),
      );
      workspace.index = await scanVaultStorage(storage);
      final preview = await workspace.previewDuplicateMerge(
        'notes/a.typ',
        'notes/b.typ',
      );
      await workspace.mergeDuplicate(preview);
      final merged = await storage.readText('notes/a.typ');
      expect(merged, contains('== Merged from B'));
      // The link is repointed; the label the user wrote is kept.
      expect(
        merged,
        contains('Important body with #anthorum.ref-note("a")[B].'),
      );
      expect(await storage.exists('notes/b.typ'), isFalse);
      final compile = Process.runSync('typst', [
        'compile',
        '--root',
        root.path,
        '${root.path}/notes/a.typ',
        '${root.path}/out.pdf',
      ]);
      expect(compile.exitCode, 0, reason: '${compile.stderr}');
    },
  );
  test(
    'merges tagged canonical pages without losing either set of tags',
    () async {
      final root = await Directory.systemTemp.createTemp('merge-tags-');
      final storage = LocalVaultStorage(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      final workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      )..vault = vault;
      addTearDown(() async {
        workspace.dispose();
        await deleteTempDir(root);
      });
      await storage.writeText(
        'notes/a.typ',
        replaceNoteHeader(
          'Keep body\n',
          const NoteMetadataDraft(
            id: 'a',
            title: 'A',
            tags: ['keep', 'shared'],
          ),
        ),
      );
      await storage.writeText(
        'notes/b.typ',
        replaceNoteHeader(
          'Other body\n',
          const NoteMetadataDraft(
            id: 'b',
            title: 'B',
            tags: ['other', 'shared'],
          ),
        ),
      );
      workspace.index = await scanVaultStorage(storage);
      final preview = await workspace.previewDuplicateMerge(
        'notes/a.typ',
        'notes/b.typ',
      );
      expect(preview.files, containsAll(['notes/a.typ', 'notes/b.typ']));
      await workspace.mergeDuplicate(preview);
      final text = await storage.readText('notes/a.typ');
      expect(scanNote('notes/a.typ', text).tags.toSet(), {
        'keep',
        'shared',
        'other',
      });
      expect(text, contains('Keep body'));
      expect(text, contains('Other body'));
      expect(await storage.exists('notes/b.typ'), isFalse);
      expect(await loadDecisions(storage), isNotEmpty);
      final compile = Process.runSync('typst', [
        'compile',
        '--root',
        root.path,
        '${root.path}/notes/a.typ',
        '${root.path}/out.pdf',
      ]);
      expect(compile.exitCode, 0, reason: '${compile.stderr}');
    },
  );
  test('cross-folder merge accepts compiler-valid Typst syntax', () async {
    final root = await Directory.systemTemp.createTemp('merge-typst-valid-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      workspace.dispose();
      await deleteTempDir(root);
    });
    await storage.createDirectory('notes/other');
    await storage.writeText(
      'notes/a.typ',
      replaceNoteHeader('Keep.', const NoteMetadataDraft(id: 'a', title: 'A')),
    );
    await storage.writeText(
      'notes/other/b.typ',
      replaceNoteHeader(
        '#let ratio = 1 / 3\nComputed: #ratio, \$x^2\$.',
        const NoteMetadataDraft(id: 'b', title: 'B'),
      ),
    );
    workspace.index = await scanVaultStorage(storage);

    final preview = await workspace.previewDuplicateMerge(
      'notes/a.typ',
      'notes/other/b.typ',
    );
    expect(preview.after['notes/a.typ'], contains('#let ratio = 1 / 3'));
    await workspace.mergeDuplicate(preview);
    final merged = await storage.readText('notes/a.typ');
    expect(merged, contains('Computed: #ratio'));
    final compile = await Process.run('typst', [
      'compile',
      '--root',
      root.path,
      '${root.path}/notes/a.typ',
      '${root.path}/out.pdf',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stderr}');
  });

  test(
    'a page stays when the kept one changed before it was removed',
    () async {
      final root = await Directory.systemTemp.createTemp('merge-late-');
      final storage = _LateEdit(root);
      final vault = Vault.withStorage(storage);
      await vault.ensureCreated();
      final workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      )..vault = vault;
      addTearDown(() async {
        workspace.dispose();
        await deleteTempDir(root);
      });
      String page(String id, String title, String body) =>
          replaceNoteHeader(body, NoteMetadataDraft(id: id, title: title));
      await storage.writeText('notes/keep.typ', page('keep-1', 'Keep', 'K.\n'));
      await storage.writeText('notes/gone.typ', page('gone-1', 'Gone', 'G.\n'));
      workspace.index = await scanVaultStorage(storage);
      final preview = await workspace.previewDuplicateMerge(
        'notes/keep.typ',
        'notes/gone.typ',
      );
      storage.late = true;
      await expectLater(workspace.mergeDuplicate(preview), throwsStateError);
      expect(await storage.readText('notes/gone.typ'), contains('G.'));

      // A page is deleted only with the text the person saw.
      expect(
        await workspace.deleteNote('notes/gone.typ', over: 'old'),
        isFalse,
      );
      expect(await storage.exists('notes/gone.typ'), isTrue);
    },
  );
}
