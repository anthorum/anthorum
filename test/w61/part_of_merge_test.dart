import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_storage.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart' show partOfWritesLinks;

import '../support/temp_dir.dart';
import '../w48/typst_compile.dart';

String _note(
  String id,
  String title, {
  Map<String, dynamic> properties = const {},
}) => replaceNoteHeader(
  '$title body.\n',
  NoteMetadataDraft(id: id, title: title, properties: properties),
);

Future<Map<String, List<int>>> _files(Directory root) async {
  final files = <String, List<int>>{};
  await for (final entity in root.list(recursive: true)) {
    if (entity is File) {
      files[entity.path.substring(root.path.length)] = await entity
          .readAsBytes();
    }
  }
  return files;
}

void main() {
  for (final links in [false, true]) {
    group(links ? 'link writes' : 'bare writes', () {
      setUp(() {
        partOfWritesLinks = links;
        addTearDown(() => partOfWritesLinks = true);
      });

      Future<void> checkMerge(
        WidgetTester tester, {
        List<String>? keepParents,
        List<String>? goneParents,
        Map<String, List<String>> children = const {},
        Map<String, List<String>?> expected = const {},
      }) async {
        final written = await tester.runAsync(() async {
          final root = await Directory.systemTemp.createTemp('w61-merge-');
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
          final keepProperties = <String, dynamic>{};
          final goneProperties = <String, dynamic>{};
          if (keepParents != null) keepProperties['part_of'] = keepParents;
          if (goneParents != null) goneProperties['part_of'] = goneParents;
          final notes = <String, String>{
            'notes/keep.typ': _note(
              'keep-1',
              'Keep',
              properties: keepProperties,
            ),
            'notes/gone.typ': _note(
              'gone-1',
              'Gone',
              properties: goneProperties,
            ),
            'notes/other.typ': _note('oth-1', 'Other'),
            for (final child in children.entries)
              'notes/${child.key}.typ': _note(
                child.key,
                child.key,
                properties: {'part_of': child.value, 'note': 'unchanged'},
              ),
          };
          for (final entry in notes.entries) {
            await storage.writeText(entry.key, entry.value);
          }
          workspace.index = await scanVaultStorage(storage);
          await workspace.mergeDuplicate(
            await workspace.previewDuplicateMerge(
              'notes/keep.typ',
              'notes/gone.typ',
            ),
          );
          expect(await storage.exists('notes/gone.typ'), isFalse);
          final result = <String, String>{};
          for (final entry in expected.entries) {
            final path = 'notes/${entry.key}.typ';
            final after = await storage.readText(path);
            result[path] = after;
            final properties = scanNote(path, after).properties;
            if (entry.value == null) {
              expect(properties.containsKey('part_of'), isFalse, reason: path);
            } else {
              expect(properties['part_of'], entry.value, reason: path);
            }
            if (children.containsKey(entry.key)) {
              expect(
                removeNoteProperty(after, 'part_of'),
                removeNoteProperty(notes[path]!, 'part_of'),
                reason: path,
              );
            }
          }
          // The survivor is written even when only a child is under test.
          result['notes/keep.typ'] = await storage.readText('notes/keep.typ');
          return result;
        });
        for (final source in written!.values) {
          await expectTypstCompiles(tester, source);
        }
      }

      final keep = [links ? '[[keep-1|Keep]]' : 'keep-1'];
      final other = [links ? '[[oth-1|Other]]' : 'oth-1'];

      testWidgets('retargets a link parent with the kept title', (
        tester,
      ) async {
        await checkMerge(
          tester,
          children: {
            'kid': ['[[gone-1|Gone]]'],
          },
          expected: {'kid': keep},
        );
      });

      testWidgets('deduplicates retargeted and existing parents', (
        tester,
      ) async {
        await checkMerge(
          tester,
          children: {
            'kid': ['[[gone-1|Gone]]', '[[keep-1|Keep]]'],
          },
          expected: {'kid': keep},
        );
      });

      testWidgets('removes a self-parent from the survivor', (tester) async {
        await checkMerge(
          tester,
          keepParents: ['[[gone-1|Gone]]'],
          expected: {'keep': null},
        );
      });

      testWidgets('inherits the removed page parent', (tester) async {
        await checkMerge(
          tester,
          goneParents: ['[[oth-1|Other]]'],
          expected: {'keep': other},
        );
      });

      testWidgets('retargets all supported parent forms', (tester) async {
        await checkMerge(
          tester,
          children: {
            'kid': ['gone-1'],
            'kid-title': ['Gone'],
            'kid-link': ['[[Gone]]'],
            'kid-id': ['[[gone-1|Gone]]'],
          },
          expected: {
            'kid': keep,
            'kid-title': keep,
            'kid-link': keep,
            'kid-id': keep,
          },
        );
      });

      testWidgets('unsupported header reference leaves all files unchanged', (
        tester,
      ) async {
        await tester.runAsync(() async {
          final root = await Directory.systemTemp.createTemp(
            'w61-merge-guard-',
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
          await storage.writeText('notes/keep.typ', _note('keep-1', 'Keep'));
          await storage.writeText('notes/gone.typ', _note('gone-1', 'Gone'));
          await storage.writeText(
            'notes/kid.typ',
            _note('kid', 'Kid', properties: {'note': 'gone-1'}),
          );
          workspace.index = await scanVaultStorage(storage);
          final before = await _files(root);
          await expectLater(
            workspace
                .previewDuplicateMerge('notes/keep.typ', 'notes/gone.typ')
                .then(workspace.mergeDuplicate),
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'message',
                contains('unsupported reference'),
              ),
            ),
          );
          expect(await _files(root), before);
        });
      });
    });
  }
}
