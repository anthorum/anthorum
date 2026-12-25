import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show childrenByParent, partOfWritesLinks;

import '../support/temp_dir.dart';
import '../w48/typst_compile.dart';

class _Workspace extends WorkspaceController {
  _Workspace()
    : super(taskScheduler: TaskScheduler(), reconcileTasks: (_) async {});

  @override
  Future<void> refreshIndex({
    bool updateStatus = true,
    bool always = false,
  }) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final links in [false, true]) {
    group(links ? 'link writes' : 'bare writes', () {
      setUp(() {
        partOfWritesLinks = links;
        addTearDown(() => partOfWritesLinks = true);
      });

      testWidgets('rename follows each parent form', (tester) async {
        final rewritten = await tester.runAsync(() async {
          final root = await Directory.systemTemp.createTemp('w61-rename-');
          final storage = LocalVaultStorage(root);
          final vault = Vault.withStorage(storage);
          await vault.ensureCreated();
          final workspace = _Workspace()..vault = vault;
          addTearDown(() async {
            workspace.dispose();
            await deleteTempDir(root);
          });

          final old = replaceNoteHeader(
            'Old body\n',
            const NoteMetadataDraft(
              id: 'ren-1',
              title: 'Old Name',
              kind: 'organization',
              aliases: ['ON'],
            ),
          );
          final plain = replaceNoteHeader(
            'Plain child body\n',
            const NoteMetadataDraft(
              id: 'plain-child',
              title: 'Plain Child',
              kind: 'note',
              properties: {
                'part_of': ['Old Name'],
              },
            ),
          );
          final idLink = replaceNoteHeader(
            'ID link child body\n',
            const NoteMetadataDraft(
              id: 'id-link-child',
              title: 'ID Link Child',
              kind: 'note',
              properties: {
                'part_of': ['[[ren-1|Old Name]]'],
              },
            ),
          );
          final titleLink = replaceNoteHeader(
            'Title link child body\n',
            const NoteMetadataDraft(
              id: 'title-link-child',
              title: 'Title Link Child',
              kind: 'note',
              properties: {
                'part_of': ['[[Old Name]]'],
              },
            ),
          );
          final alias = replaceNoteHeader(
            'Alias child body\n',
            const NoteMetadataDraft(
              id: 'alias-child',
              title: 'Alias Child',
              kind: 'note',
              properties: {
                'part_of': ['ON'],
              },
            ),
          );
          const paths = {
            'plain-child': 'notes/plain-child.typ',
            'id-link-child': 'notes/id-link-child.typ',
            'title-link-child': 'notes/title-link-child.typ',
            'alias-child': 'notes/alias-child.typ',
          };
          await storage.writeText('notes/old.typ', old);
          await storage.writeText(paths['plain-child']!, plain);
          await storage.writeText(paths['id-link-child']!, idLink);
          await storage.writeText(paths['title-link-child']!, titleLink);
          await storage.writeText(paths['alias-child']!, alias);
          workspace.index = await scanVaultStorage(storage);

          final result = await workspace.renameNote(
            'notes/old.typ',
            'New Name',
          );
          expect(result.succeeded, isTrue, reason: result.message);

          final afterPlain = await storage.readText(paths['plain-child']!);
          final afterIdLink = await storage.readText(paths['id-link-child']!);
          final afterTitleLink = await storage.readText(
            paths['title-link-child']!,
          );
          final afterAlias = await storage.readText(paths['alias-child']!);
          expect(afterPlain, contains('"part_of": ("ren-1",)'));
          expect(afterIdLink, idLink);
          expect(afterIdLink, contains('[[ren-1|Old Name]]'));
          expect(afterTitleLink, contains('"part_of": ("[[New Name]]",)'));
          expect(afterAlias, alias);

          final index = await scanVaultStorage(storage, force: true);
          final children = childrenByParent(index.notes)['ren-1']!;
          expect(children.map((note) => note.id), containsAll(paths.keys));

          final changed = <String, String>{
            'notes/old.typ': await storage.readText(result.path!),
            paths['plain-child']!: afterPlain,
            paths['title-link-child']!: afterTitleLink,
          };
          return changed;
        });

        for (final source in rewritten!.values) {
          await expectTypstCompiles(tester, source);
        }
      });
    });
  }
}
