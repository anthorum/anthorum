// ignore_for_file: avoid_print
// W44: measure duplicate merges on a vault copy; skipped without opt-in.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';

void main() {
  final root = Platform.environment['ANTHORUM_W44_VAULT'];
  final pairsFile = Platform.environment['ANTHORUM_W44_PAIRS'];

  test(
    'merge user-approved pairs on a vault copy',
    () async {
      if (root!.contains('/Nextcloud/') &&
          Platform.environment['ANTHORUM_W44_REAL'] != '1') {
        fail('refusing to touch the real vault');
      }
      if (pairsFile == null) {
        fail('ANTHORUM_W44_PAIRS must name the pair list file');
      }
      final pairs = await File(pairsFile).readAsLines().then(
        (lines) => lines
            .where((line) => line.isNotEmpty && !line.startsWith('#'))
            .map((line) => line.split('\t'))
            .toList(),
      );
      for (final pair in pairs) {
        if (pair.length != 2 || pair.any((path) => path.isEmpty)) {
          fail('invalid pair line; expected kept path<TAB>removed path');
        }
      }

      final controller = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      );
      addTearDown(() async {
        await controller.shutdown();
        controller.dispose();
      });
      await controller.openVault(
        VaultEntry(id: 'w44-merge', name: 'w44-merge', path: root),
      );
      final deadline = DateTime.now().add(const Duration(minutes: 20));
      while ((controller.index == null || controller.indexing) &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(controller.index, isNotNull);

      var ok = 0;
      var refused = 0;
      var skippedThesis = 0;
      var applied = 0;
      final apply = Platform.environment['ANTHORUM_W44_APPLY'] == '1';
      for (final pair in pairs) {
        final kept = pair[0];
        final removed = pair[1];
        try {
          final indexBefore = controller.index!;
          final removedNote = indexBefore.notes
              .where((note) => note.path == removed)
              .firstOrNull;
          final removedId = removedNote?.id;
          final preview = await controller.previewDuplicateMerge(kept, removed);
          final thesisPaths = preview.files
              .where((path) => path.startsWith('projects/thesis/'))
              .toList();
          if (thesisPaths.isNotEmpty) {
            skippedThesis++;
            print('W44MERGE skip-thesis $kept <- $removed: $thesisPaths');
            continue;
          }
          ok++;
          print('W44MERGE ok $kept <- $removed files=${preview.files.length}');
          if (apply) {
            await controller.mergeDuplicate(preview);
            await controller.refreshIndex(updateStatus: false, always: true);
            final refreshed = controller.index!;
            final leftRefs = removedId == null
                ? 0
                : refreshed.notes
                      .where((note) => note.outgoingLinks.contains(removedId))
                      .length;
            final removedExists = refreshed.notes.any(
              (note) => note.path == removed,
            );
            applied++;
            print(
              'W44MERGE applied $kept <- $removed leftRefs=$leftRefs removedExists=$removedExists',
            );
          }
        } catch (error) {
          refused++;
          print('W44MERGE refuse $kept <- $removed: $error');
        }
      }
      print(
        'W44MERGE summary ok=$ok refused=$refused skippedThesis=$skippedThesis applied=$applied',
      );
    },
    timeout: const Timeout(Duration(minutes: 30)),
    skip: root == null,
  );
}
