import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/namespace_migration.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/namespace_plan.dart';
import 'package:anthorum_core/safe_file_name.dart';

void main() {
  test(
    'single page plan uses existing ancestors without migrating siblings',
    () {
      const notes = [
        NoteRef(id: 'parent', path: 'a.typ', title: 'A', outgoingLinks: []),
        NoteRef(id: 'child', path: 'c.typ', title: 'A/B/C', outgoingLinks: []),
        NoteRef(id: 'other', path: 'd.typ', title: 'A/D', outgoingLinks: []),
      ];
      final plan = namespacePlan(notes, noteId: 'child');
      expect(plan.changes.map((c) => c.fullPath), ['A', 'A/B', 'A/B/C']);
      expect(plan.changes.first.existingId, 'parent');
    },
  );

  test('namespace migration ignores articles and sentence-like titles', () {
    const notes = [
      NoteRef(
        id: 'article',
        path: 'articles/a.typ',
        title:
            'Add DRIVE tensor encoder by amitport · Pull Request #905 · tensorflow',
        kind: 'article',
        outgoingLinks: [],
      ),
      NoteRef(
        id: 'screenshot',
        path: 'screenshots/s.typ',
        title: 'Screenshots/Imported',
        kind: 'screenshot',
        outgoingLinks: [],
      ),
      NoteRef(
        id: 'audio',
        path: 'audio/a.typ',
        title: 'Audio/Imported',
        kind: 'audio',
        outgoingLinks: [],
      ),
      NoteRef(
        id: 'daily',
        path: 'daily/d.typ',
        title: 'Daily/Imported',
        kind: 'daily',
        outgoingLinks: [],
      ),
      NoteRef(
        id: 'sentence',
        path: 'sentence.typ',
        title: 'A sentence that reads like prose/with a second sentence',
        outgoingLinks: [],
      ),
      NoteRef(
        id: 'url',
        path: 'url.typ',
        title: 'https://example.com/path',
        outgoingLinks: [],
      ),
      NoteRef(
        id: 'valid',
        path: 'valid.typ',
        title: 'A/B/C',
        outgoingLinks: [],
      ),
    ];

    expect(
      namespacePlan(
        notes,
      ).changes.map((change) => change.existingId).whereType<String>(),
      ['valid'],
    );
  });

  test('full namespace preview can be built off the UI isolate', () async {
    const notes = [
      NoteRef(
        id: 'child',
        path: 'child.typ',
        title: 'A/B/C',
        outgoingLinks: [],
      ),
    ];
    final plan = await Isolate.run(() => namespacePlan(notes));
    expect(plan.changes.map((change) => change.fullPath), [
      'A',
      'A/B',
      'A/B/C',
    ]);
  });

  test('namespace migration keeps the exact original title as an alias', () {
    const note = NoteRef(
      id: 'child',
      path: 'child.typ',
      title: 'A / B',
      outgoingLinks: [],
    );
    final change = namespacePlan([note], noteId: 'child').changes.last;
    final result = scanNote(
      'child.typ',
      namespaceHeader(
        '#show: tylog.note.with(id: "child", title: "A / B")',
        note,
        change,
        'parent',
      ),
    );
    expect(result.aliases, contains('A / B'));
  });

  test('namespace header retains explicit and legacy parents', () {
    const note = NoteRef(
      id: 'child',
      path: 'child.typ',
      title: 'A/B',
      project: 'legacy',
      partOf: ['existing', 'legacy'],
      outgoingLinks: [],
      properties: {
        'part_of': ['existing'],
      },
    );
    const source =
        '#show: tylog.note.with(id: "child", title: "A/B", project: "legacy", properties: ("part_of": ("existing",),))';
    final updated = namespaceHeader(
      source,
      note,
      const NamespaceChange(
        existingId: 'child',
        fullPath: 'A/B',
        newTitle: 'B',
        parentPath: 'A',
      ),
      'new-parent',
    );
    expect(scanNote('child.typ', updated).partOf.toSet(), {
      'existing',
      'legacy',
      'new-parent',
    });
  });

  test('namespace header accepts missing and multiline fields', () {
    const note = NoteRef(
      id: 'child',
      path: 'child.typ',
      title: 'A/B',
      aliases: ['old'],
      outgoingLinks: [],
    );
    const change = NamespaceChange(
      existingId: 'child',
      fullPath: 'A/B',
      newTitle: 'B',
      parentPath: 'A',
    );
    for (final source in [
      '#show: tylog.note.with(id: "child", title: "A/B")',
      '#show: tylog.note.with(id: "child", title: "A/B", aliases: (\n "old",\n))',
      '#show: tylog.note.with(id: "child")',
    ]) {
      final result = scanNote(
        'child.typ',
        namespaceHeader(source, note, change, 'parent'),
      );
      expect(result.title, 'B');
      expect(result.aliases, containsAll(['old', 'A/B']));
    }
  });

  testWidgets('migration rejects a cycle before writing', (tester) async {
    await tester.runAsync(() async {
      final directory = await Directory.systemTemp.createTemp(
        'namespace-cycle-',
      );
      try {
        final vault = Vault(directory);
        const parent = NoteRef(
          id: 'parent',
          path: 'parent.typ',
          title: 'A',
          partOf: ['child'],
          outgoingLinks: [],
        );
        const child = NoteRef(
          id: 'child',
          path: 'child.typ',
          title: 'A/B',
          outgoingLinks: [],
        );
        var writes = 0;
        await expectLater(
          applyNamespacePlan(
            vault,
            [parent, child],
            namespacePlan([parent, child]),
            mutate: (_, _) async {
              writes++;
              return true;
            },
          ),
          throwsStateError,
        );
        expect(writes, 0);
      } finally {
        await directory.delete(recursive: true);
      }
    });
    await tester.pump();
  });

  testWidgets('migration creates parents and preserves existing metadata', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final directory = await Directory.systemTemp.createTemp(
        'namespace-test-',
      );
      try {
        final vault = Vault(directory);
        await vault.page(
          'A/B/C',
          eventPath: 'notes/child.typ',
          metadata: const NoteMetadataDraft(
            id: 'child',
            title: 'A/B/C',
            properties: {'custom': 'kept'},
          ),
        );
        const note = NoteRef(
          id: 'child',
          path: 'notes/child.typ',
          title: 'A/B/C',
          outgoingLinks: [],
          properties: {'custom': 'kept'},
        );
        final plan = namespacePlan([note]);
        await applyNamespacePlan(
          vault,
          [note],
          plan,
          mutate: (path, transform) async {
            await vault.saveNote(
              path,
              transform(await vault.storage.readText(path)),
            );
            return true;
          },
        );
        final source = await vault.storage.readText('notes/child.typ');
        expect(source, contains('title: "C"'));
        expect(source, contains('"A/B/C"'));
        expect(source, contains('"custom": "kept"'));
        expect(source, contains('"part_of":'));
        expect(await vault.storage.exists('notes/A.typ'), isTrue);
        expect(await vault.storage.exists('notes/B.typ'), isTrue);
        final scanned = await scanVaultStorage(vault.storage);
        expect(namespacePlan(scanned.notes).changes, isEmpty);
      } finally {
        await directory.delete(recursive: true);
      }
    });
    await tester.pump();
  });

  test('a new page gets a file name every system can store', () async {
    final dir = await Directory.systemTemp.createTemp('namespace-names');
    addTearDown(() => dir.delete(recursive: true));
    final vault = Vault(dir);
    await vault.ensureCreated();
    final long = 'Long ${'word ' * 60}'.trim();
    await applyNamespacePlan(
      vault,
      const [],
      NamespacePlan([
        const NamespaceChange(
          existingId: null,
          fullPath: 'What? "Now": a|b',
          newTitle: 'What? "Now": a|b',
        ),
        NamespaceChange(existingId: null, fullPath: long, newTitle: long),
      ], const []),
      mutate: (_, _) async => true,
    );
    final names = [
      for (final f in Directory('${dir.path}/notes').listSync())
        f.uri.pathSegments.last,
    ];
    expect(names, hasLength(2));
    for (final name in names) {
      expect(windowsInvalidPath(name), isFalse, reason: name);
      expect(name.length, lessThan(160));
    }
  });
}
