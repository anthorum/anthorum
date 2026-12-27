part of 'anthorum_database.dart';

/// The jobs of a big import, which goes on after a stop.
mixin _Imports on _$AnthorumDatabase, _Revisions {
  Future<List<ImportItemData>> pendingImportItems(
    String jobId, {
    int limit = 100,
  }) =>
      (select(importItems)
            ..where((t) => t.jobId.equals(jobId) & t.state.equals('pending'))
            ..orderBy([(t) => OrderingTerm.asc(t.sourcePath)])
            ..limit(limit))
          .get();

  Future<void> markImportItem({
    required ImportItemData item,
    required int completedCount,
    required String status,
  }) async {
    await transaction(() async {
      final job = await (select(
        importJobs,
      )..where((table) => table.id.equals(item.jobId))).getSingleOrNull();
      if (job == null) throw StateError('Import job does not exist');
      if (job.status == 'cancelled') {
        throw StateError('Import job is cancelled');
      }
      await into(importItems).insertOnConflictUpdate(item);
      await (update(importJobs)..where((t) => t.id.equals(item.jobId))).write(
        ImportJobsCompanion(
          completedCount: Value(completedCount),
          status: Value(status),
          updatedAtMs: Value(item.updatedAtMs),
        ),
      );
    });
  }

  Future<void> checkpointImportItem({required ImportItemData item}) async {
    await (update(importItems)..where(
          (t) =>
              t.jobId.equals(item.jobId) & t.sourcePath.equals(item.sourcePath),
        ))
        .write(
          ImportItemsCompanion(
            sourceSha256: Value(item.sourceSha256),
            targetPath: Value(item.targetPath),
            updatedAtMs: Value(item.updatedAtMs),
          ),
        );
  }

  Future<void> createOrResumeImportJob(
    ImportJobData job,
    List<ImportItemData> items,
  ) async {
    final paths = <String>{};
    for (final item in items) {
      if (item.jobId != job.id || !paths.add(item.sourcePath)) {
        throw ArgumentError(
          'Import items must belong to the job and be unique',
        );
      }
      if (item.state != 'pending') {
        throw ArgumentError('New import items must be pending');
      }
    }
    if (job.status != 'running' ||
        job.completedCount != 0 ||
        items.length != job.totalCount) {
      throw ArgumentError(
        'Import job must start running with all pending items',
      );
    }
    await transaction(() async {
      final existing = await (select(
        importJobs,
      )..where((table) => table.id.equals(job.id))).getSingleOrNull();
      if (existing != null) {
        if (existing.sourceKind != job.sourceKind ||
            existing.sourceFingerprint != job.sourceFingerprint ||
            existing.totalCount != job.totalCount) {
          throw ArgumentError('Import job identity cannot change');
        }
        await batch((batch) {
          batch.insertAll(importItems, items, mode: InsertMode.insertOrIgnore);
        });
        // What failed the last time is tried again.
        await (update(importItems)
              ..where((t) => t.jobId.equals(job.id) & t.state.equals('failed')))
            .write(
              ImportItemsCompanion(
                state: const Value('pending'),
                errorJson: const Value('{}'),
                updatedAtMs: Value(job.updatedAtMs),
              ),
            );
        return;
      }
      await into(importJobs).insert(job);
      await batch((batch) {
        batch.insertAll(importItems, items);
      });
    });
  }

  Future<void> commitImportedNode({
    required NodeData node,
    required RevisionData revision,
    required ImportItemData item,
    required int completedCount,
    required String status,
  }) async {
    if (revision.entityKind != 'node' || revision.entityId != node.id) {
      throw ArgumentError('Revision must describe the edited node');
    }
    if (item.jobId.isEmpty ||
        item.targetNodeId != node.id ||
        item.state != 'written') {
      throw ArgumentError('Import item must target the imported node');
    }
    await transaction(() async {
      final job = await (select(
        importJobs,
      )..where((table) => table.id.equals(item.jobId))).getSingleOrNull();
      if (job == null) throw ArgumentError('Import job does not exist');
      await _commitNodeRows(node: node, revision: revision);
      await into(importItems).insertOnConflictUpdate(item);
      await (update(
        importJobs,
      )..where((table) => table.id.equals(item.jobId))).write(
        ImportJobsCompanion(
          completedCount: Value(completedCount),
          status: Value(status),
          updatedAtMs: Value(item.updatedAtMs),
        ),
      );
    });
  }
}
