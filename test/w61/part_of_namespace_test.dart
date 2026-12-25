import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/namespace_migration.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_storage.dart';
import 'package:anthorum_core/namespace_plan.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show NoteRef, partOfWritesLinks;

import '../support/temp_dir.dart';
import '../w48/typst_compile.dart';

const _source =
    '#show: tylog.note.with(id: "child-1", title: "A/B", aliases: ("old",), properties: ("part_of": ("existing",),))\n\nBody with #emph[markup].\n';

const _change = NamespaceChange(
  existingId: 'child-1',
  fullPath: 'A/B',
  newTitle: 'B',
  parentPath: 'A',
);

NoteRef _child(List<String> partOf, {String? project}) => NoteRef(
  id: 'child-1',
  path: 'notes/child.typ',
  title: 'A/B',
  aliases: const ['old'],
  project: project,
  partOf: partOf,
  outgoingLinks: const [],
  properties: {'part_of': partOf.where((value) => value != 'legacy').toList()},
);

Future<(Directory, Vault)> _vault() async {
  final directory = await Directory.systemTemp.createTemp('w61-namespace-');
  final vault = Vault.withStorage(LocalVaultStorage(directory));
  await vault.ensureCreated();
  return (directory, vault);
}

String _withoutMutableFields(String source) => source
    .replaceFirst(RegExp(r'title: "[^"]*"'), 'title: <title>')
    .replaceFirst(RegExp(r'aliases: \([^)]*\)'), 'aliases: <aliases>')
    .replaceFirst(RegExp(r'"part_of": \([^)]*\)'), '"part_of": <part_of>');

void main() {
  setUp(() => partOfWritesLinks = false);

  testWidgets('namespace migration writes bare ids while link writes are off', (
    tester,
  ) async {
    const note = NoteRef(
      id: 'child-1',
      path: 'notes/child.typ',
      title: 'A/B',
      partOf: ['existing'],
      outgoingLinks: [],
      properties: {
        'part_of': ['existing'],
      },
    );
    final updated = namespaceHeader(_source, note, _change, 'a-1');
    expect(updated, contains('"part_of": ("existing", "a-1",)'));
    expect(_withoutMutableFields(updated), _withoutMutableFields(_source));
    await expectTypstCompiles(tester, updated);
  });

  testWidgets(
    'link writes preserve existing labels and resolve new parent title',
    (tester) async {
      partOfWritesLinks = true;
      addTearDown(() => partOfWritesLinks = true);
      const note = NoteRef(
        id: 'child-1',
        path: 'notes/child.typ',
        title: 'A/B',
        partOf: ['[[ex-1|Existing]]'],
        outgoingLinks: [],
        properties: {
          'part_of': ['[[ex-1|Existing]]'],
        },
      );
      const source =
          '#show: tylog.note.with(id: "child-1", title: "A/B", aliases: ("old",), properties: ("part_of": ("[[ex-1|Existing]]",),))\n\nBody with #emph[markup].\n';
      final updated = namespaceHeader(source, note, _change, 'a-1');
      expect(
        updated,
        contains('"part_of": ("[[ex-1|Existing]]", "[[a-1|A]]",)'),
      );
      expect(_withoutMutableFields(updated), _withoutMutableFields(source));
      await expectTypstCompiles(tester, updated);
    },
  );

  testWidgets('legacy project parent remains derived and is not serialized', (
    tester,
  ) async {
    partOfWritesLinks = true;
    addTearDown(() => partOfWritesLinks = true);
    final note = _child(['legacy'], project: 'legacy');
    const source =
        '#show: tylog.note.with(id: "child-1", title: "A/B", project: "legacy", properties: ())\nBody.\n';
    final updated = namespaceHeader(source, note, _change, 'a-1');
    expect(updated, contains('project: "legacy"'));
    expect(updated, contains('"part_of": ("[[a-1|A]]",)'));
    expect(updated, isNot(contains('"part_of": ("legacy"')));
    expect(scanNote('child.typ', updated).partOf, contains('legacy'));
    await expectTypstCompiles(tester, updated);
  });

  for (final links in [false, true]) {
    testWidgets(
      'new namespace parent stores the selected form (links: $links)',
      (tester) async {
        if (links) {
          partOfWritesLinks = true;
          addTearDown(() => partOfWritesLinks = true);
        }
        const child = NoteRef(
          id: 'child-1',
          path: 'notes/child.typ',
          title: 'A/B',
          outgoingLinks: [],
        );
        final result = await tester.runAsync(() async {
          final (directory, vault) = await _vault();
          addTearDown(() => deleteTempDir(directory));
          await vault.storage.writeText(child.path, _source);
          await applyNamespacePlan(
            vault,
            [child],
            const NamespacePlan([
              NamespaceChange(fullPath: 'A', newTitle: 'A', parentPath: null),
              _change,
            ], []),
            mutate: (path, transform) async {
              await vault.storage.writeText(
                path,
                transform(await vault.storage.readText(path)),
              );
              return true;
            },
          );
          return (
            await vault.storage.readText('notes/A.typ'),
            await vault.storage.readText(child.path),
          );
        });
        final (created, updatedChild) = result!;
        final id = scanNote('notes/A.typ', created).id;
        final expected = links ? '"[[$id|A]]"' : '"$id"';
        expect(updatedChild, contains(expected));
        await expectTypstCompiles(tester, created);
        await expectTypstCompiles(tester, updatedChild);
      },
    );
  }
}
