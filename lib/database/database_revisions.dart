part of 'anthorum_database.dart';

/// What devices tell each other: revisions that go out and come in.
mixin _Revisions on _$AnthorumDatabase {
  Future<RevisionData?> _annotationHead(String id) =>
      (select(revisions)
            ..where(
              (table) =>
                  table.entityKind.equals('annotation') &
                  table.entityId.equals(id),
            )
            ..orderBy([
              (table) => OrderingTerm.desc(table.createdAtMs),
              (table) => OrderingTerm.desc(table.id),
            ])
            ..limit(1))
          .getSingleOrNull();

  Future<List<PendingRevisionUpload>> pendingRevisionUploads({
    int limit = 100,
  }) async {
    if (limit < 1 || limit > 1000) {
      throw ArgumentError.value(limit, 'limit', 'must be between 1 and 1000');
    }
    final entries =
        await (select(outboxEntries)
              ..orderBy([(table) => OrderingTerm.asc(table.createdAtMs)])
              ..limit(limit))
            .get();
    final uploads = <PendingRevisionUpload>[];
    for (final entry in entries) {
      final revision = await (select(
        revisions,
      )..where((table) => table.id.equals(entry.revisionId))).getSingleOrNull();
      if (revision == null) continue;
      final node =
          await (select(nodes)
                ..where((table) => table.id.equals(revision.entityId)))
              .getSingleOrNull();
      AnnotationData? annotation;
      if (revision.entityKind == 'annotation' &&
          !AnthorumDatabase.isAnnotationRemoval(revision)) {
        annotation =
            await (select(annotations)
                  ..where((table) => table.id.equals(revision.entityId)))
                .getSingleOrNull();
        // Removed before this revision left the device: a receiver needs it
        // as the parent of the removal.
        if (annotation == null) {
          final payload = jsonDecode(revision.payloadJson);
          if (payload is Map<String, dynamic> &&
              payload['id'] == revision.entityId) {
            annotation = AnnotationData.fromJson(payload);
          }
        }
      }
      uploads.add((revision: revision, node: node, annotation: annotation));
    }
    return uploads;
  }

  Future<void> acknowledgeRevisionUpload(String revisionId) async {
    final removed = await (delete(
      outboxEntries,
    )..where((table) => table.revisionId.equals(revisionId))).go();
    if (removed == 0) return;
  }

  Future<RevisionReceiveResult> receiveRevision({
    required NodeData node,
    required RevisionData revision,
  }) async {
    if (revision.entityKind != 'node' || revision.entityId != node.id) {
      throw ArgumentError('Revision must describe the edited node');
    }
    return transaction(() async {
      // A peer has observed this revision/base, even if its branch conflicts.
      await (delete(databaseMetadata)..where(
            (t) => t.key.isIn([
              'note-draft:${revision.id}',
              'note-draft:${revision.parentRevisionId}',
            ]),
          ))
          .go();
      final duplicate = await (select(
        revisions,
      )..where((table) => table.id.equals(revision.id))).getSingleOrNull();
      if (duplicate != null) return RevisionReceiveResult.duplicate;
      final head =
          await (select(revisions)
                ..where(
                  (table) =>
                      table.entityKind.equals('node') &
                      table.entityId.equals(node.id),
                )
                ..orderBy([
                  (table) => OrderingTerm.desc(table.createdAtMs),
                  (table) => OrderingTerm.desc(table.id),
                ])
                ..limit(1))
              .getSingleOrNull();
      final early = await _arrivedEarly(revision, head?.id);
      if (early != null) return early;
      if (head?.id != revision.parentRevisionId) {
        if (head != null) {
          await (delete(
            databaseMetadata,
          )..where((t) => t.key.equals('note-draft:${head.id}'))).go();
        }
        await _recordFork(revision.id);
        return RevisionReceiveResult.conflict;
      }
      await _commitNodeRows(
        node: node,
        revision: revision,
        queuePublication: false,
      );
      return RevisionReceiveResult.applied;
    });
  }

  /// Why [revision] cannot be judged against the head [headId], or null when
  /// it can: a fork seen before, or a parent that is not here yet.
  Future<RevisionReceiveResult?> _arrivedEarly(
    RevisionData revision,
    String? headId,
  ) async {
    final parentId = revision.parentRevisionId;
    if (await _isKnownFork(revision.id)) {
      if (headId != parentId) return RevisionReceiveResult.knownConflict;
      // Marked as a fork only because it arrived before its parent
      // (envelopes were read in file-name order); it extends the head now.
      await (delete(
        databaseMetadata,
      )..where((t) => t.key.equals('revision-fork:${revision.id}'))).go();
    }
    if (headId == parentId || parentId == null) return null;
    final parent = await (select(
      revisions,
    )..where((t) => t.id.equals(parentId))).getSingleOrNull();
    return parent == null ? RevisionReceiveResult.missingParent : null;
  }

  Future<bool> _isKnownFork(String revisionId) async =>
      await (select(databaseMetadata)
            ..where((t) => t.key.equals('revision-fork:$revisionId')))
          .getSingleOrNull() !=
      null;

  Future<void> _recordFork(String revisionId) =>
      into(databaseMetadata).insertOnConflictUpdate(
        DatabaseMetadataData(
          key: 'revision-fork:$revisionId',
          value: '1',
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );

  /// [annotation] is null when [revision] removes it ([isAnnotationRemoval]).
  Future<RevisionReceiveResult> receiveAnnotationRevision({
    required AnnotationData? annotation,
    required RevisionData revision,
  }) async {
    final removes = AnthorumDatabase.isAnnotationRemoval(revision);
    if (revision.entityKind != 'annotation' ||
        !removes && revision.entityId != annotation?.id) {
      throw ArgumentError('Revision must describe the edited annotation');
    }
    return transaction(() async {
      final duplicate = await (select(
        revisions,
      )..where((table) => table.id.equals(revision.id))).getSingleOrNull();
      if (duplicate != null) return RevisionReceiveResult.duplicate;
      final head = await _annotationHead(revision.entityId);
      final early = await _arrivedEarly(revision, head?.id);
      if (early != null) return early;
      if (head?.id != revision.parentRevisionId) {
        await _recordFork(revision.id);
        return RevisionReceiveResult.conflict;
      }
      if (removes) {
        await (delete(
          annotations,
        )..where((row) => row.id.equals(revision.entityId))).go();
      } else {
        await into(annotations).insertOnConflictUpdate(annotation!);
      }
      await into(revisions).insert(revision);
      return RevisionReceiveResult.applied;
    });
  }

  Future<void> commitNodeEdit({
    required NodeData node,
    required RevisionData revision,
  }) async {
    if (revision.entityKind != 'node' || revision.entityId != node.id) {
      throw ArgumentError('Revision must describe the edited node');
    }
    await transaction(() async {
      await _commitNodeRows(node: node, revision: revision);
    });
  }

  Future<void> commitAnnotationEdit({
    required AnnotationData annotation,
    required RevisionData revision,
  }) async {
    if (revision.entityKind != 'annotation' ||
        revision.entityId != annotation.id) {
      throw ArgumentError('Revision must describe the edited annotation');
    }
    await transaction(() async {
      await into(annotations).insertOnConflictUpdate(annotation);
      await into(revisions).insert(revision);
      await into(outboxEntries).insert(
        OutboxEntry(revisionId: revision.id, createdAtMs: revision.createdAtMs),
      );
    });
  }

  Future<void> _commitNodeRows({
    required NodeData node,
    required RevisionData revision,
    bool queuePublication = true,
  }) async {
    await into(nodes).insertOnConflictUpdate(node);
    await into(revisions).insert(revision);
    if (queuePublication) {
      await into(outboxEntries).insert(
        OutboxEntry(revisionId: revision.id, createdAtMs: revision.createdAtMs),
      );
    }
  }
}
