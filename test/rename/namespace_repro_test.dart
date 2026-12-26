// ignore_for_file: avoid_print
// W44.23: namespace migration on a vault copy; skipped unless ANTHORUM_W44_VAULT is set.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/namespace_migration.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';

void main() {
  final root = Platform.environment['ANTHORUM_W44_VAULT'];

  test(
    'namespace migration on a vault copy',
    () async {
      if (root!.contains('/Nextcloud/') &&
          Platform.environment['ANTHORUM_W44_REAL'] != '1') {
        fail('refusing to touch the real vault');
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
        VaultEntry(id: 'w44', name: 'w44', path: root),
      );
      final deadline = DateTime.now().add(const Duration(minutes: 20));
      while ((controller.index == null || controller.indexing) &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(controller.index, isNotNull);

      final notes = controller.index!.notes;
      var underscoreTitles = notes
          .where((note) => note.title.contains('___'))
          .length;
      final plan = namespacePlan(notes);
      final notesById = {for (final note in notes) note.id: note};
      var thesisSkipped = 0;
      final changes = plan.changes.where((change) {
        final existing = notesById[change.existingId];
        if (existing != null && existing.path.startsWith('projects/thesis/')) {
          thesisSkipped++;
          return false;
        }
        return true;
      }).toList();
      final filteredPlan = NamespacePlan(changes, plan.skipped);
      final updates = changes
          .where((change) => change.existingId != null)
          .length;
      final creates = changes
          .where((change) => change.existingId == null)
          .length;
      print(
        'W44NS before underscore=$underscoreTitles updates=$updates creates=$creates skipped=${plan.skipped.length} thesisSkipped=$thesisSkipped',
      );
      final show = int.parse(Platform.environment['ANTHORUM_W44_SHOW'] ?? '30');
      for (final change in changes.take(show)) {
        print(
          'W44NS change ${change.existingId == null ? 'Create' : 'Update'} ${change.fullPath} -> ${change.newTitle} parent=${change.parentPath}',
        );
      }

      if (Platform.environment['ANTHORUM_W44_APPLY'] == '1') {
        final affectedPaths = <String>{};
        for (final change in changes) {
          final existingId = change.existingId;
          final existing = existingId == null ? null : notesById[existingId];
          if (existing != null) affectedPaths.add(existing.path);
        }
        await controller.vault!.snapshotNotes(affectedPaths);
        await applyNamespacePlan(
          controller.vault!,
          notes,
          filteredPlan,
          mutate: controller.mutateNote,
        );
        await controller.waitForMutationRefresh();
        await controller.refreshIndex(updateStatus: false, always: true);
        underscoreTitles = controller.index!.notes
            .where((note) => note.title.contains('___'))
            .length;
        print('W44NS after underscore=$underscoreTitles');
      }
    },
    timeout: const Timeout(Duration(minutes: 30)),
    skip: root == null,
  );
}
