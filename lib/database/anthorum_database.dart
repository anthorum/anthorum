import 'dart:math' as math;
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show corruptCopyOf, writeFileAtomic;
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
// Opening runs in another isolate: this is the type its errors arrive as.
// ignore: experimental_member_use
import 'package:drift/remote.dart';
import 'package:path_provider/path_provider.dart';

part 'anthorum_database.g.dart';
part 'database_imports.dart';
part 'database_open.dart';
part 'database_passages.dart';
part 'database_revisions.dart';

@DataClassName('DatabaseMetadataData')
class DatabaseMetadata extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  IntColumn get updatedAtMs => integer().withDefault(Constant(0))();

  @override
  Set<Column> get primaryKey => {key};
}

@DataClassName('NodeData')
class Nodes extends Table {
  TextColumn get id => text()();
  TextColumn get type => text()();
  TextColumn get title => text()();
  TextColumn get content => text()();
  TextColumn get attributesJson => text().withDefault(Constant('{}'))();
  IntColumn get eventStartMs => integer().nullable()();
  IntColumn get eventEndMs => integer().nullable()();
  IntColumn get createdAtMs => integer()();
  IntColumn get updatedAtMs => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
    'CHECK (json_valid(attributes_json))',
    'CHECK (event_start_ms IS NULL OR event_end_ms IS NULL OR event_end_ms >= event_start_ms)',
  ];
}

@DataClassName('EdgeData')
class Edges extends Table {
  TextColumn get id => text()();
  @ReferenceName('edgeOutgoing')
  TextColumn get fromNodeId =>
      text().references(Nodes, #id, onDelete: KeyAction.restrict)();
  @ReferenceName('edgeIncoming')
  TextColumn get toNodeId =>
      text().references(Nodes, #id, onDelete: KeyAction.restrict)();
  TextColumn get type => text()();
  TextColumn get attributesJson => text().withDefault(Constant('{}'))();
  IntColumn get validFromMs => integer().nullable()();
  IntColumn get validToMs => integer().nullable()();
  IntColumn get createdAtMs => integer()();
  IntColumn get updatedAtMs => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
    'CHECK (json_valid(attributes_json))',
    'CHECK (valid_from_ms IS NULL OR valid_to_ms IS NULL OR valid_to_ms >= valid_from_ms)',
  ];
}

@DataClassName('SourceData')
class Sources extends Table {
  TextColumn get id => text()();
  TextColumn get kind => text()();
  TextColumn get title => text().nullable()();
  TextColumn get locator => text().nullable()();
  TextColumn get attributesJson => text().withDefault(Constant('{}'))();
  IntColumn get createdAtMs => integer()();
  IntColumn get updatedAtMs => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => ['CHECK (json_valid(attributes_json))'];
}

@DataClassName('SourceVersionData')
class SourceVersions extends Table {
  TextColumn get id => text()();
  TextColumn get sourceId =>
      text().references(Sources, #id, onDelete: KeyAction.cascade)();
  TextColumn get sha256 => text()();
  TextColumn get status => text()();
  TextColumn get pagesJson => text()();
  IntColumn get createdAtMs => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
    'CHECK (json_valid(pages_json))',
    "CHECK (status IN ('extracted', 'unsupported', 'invalid'))",
  ];
}

@DataClassName('AnnotationData')
class Annotations extends Table {
  TextColumn get id => text()();
  TextColumn get sourceVersionId =>
      text().references(SourceVersions, #id, onDelete: KeyAction.cascade)();
  IntColumn get page => integer()();
  IntColumn get startOffset => integer()();
  IntColumn get endOffset => integer()();
  TextColumn get quote => text()();
  TextColumn get context => text()();
  IntColumn get createdAtMs => integer()();
  IntColumn get updatedAtMs => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
    'CHECK (page >= 0)',
    'CHECK (start_offset >= 0 AND end_offset >= start_offset)',
  ];
}

@DataClassName('ChunkData')
class Chunks extends Table {
  TextColumn get id => text()();
  TextColumn get sourceVersionId =>
      text().references(SourceVersions, #id, onDelete: KeyAction.cascade)();
  IntColumn get startOffset => integer()();
  IntColumn get endOffset => integer()();
  TextColumn get content => text()();
  TextColumn get sha256 => text()();
  TextColumn get status => text().withDefault(const Constant('pending'))();
  TextColumn get embeddingModel => text().nullable()();
  BlobColumn get embedding => blob().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
    'CHECK (start_offset >= 0 AND end_offset >= start_offset)',
    "CHECK (status IN ('pending', 'complete', 'failed'))",
  ];
}

@DataClassName('RevisionData')
class Revisions extends Table {
  TextColumn get id => text()();
  TextColumn get entityKind => text()();
  TextColumn get entityId => text()();
  TextColumn get parentRevisionId => text().nullable().references(
    Revisions,
    #id,
    onDelete: KeyAction.restrict,
  )();
  TextColumn get payloadJson => text()();
  IntColumn get createdAtMs => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => ['CHECK (json_valid(payload_json))'];
}

class OutboxEntries extends Table {
  TextColumn get revisionId =>
      text().references(Revisions, #id, onDelete: KeyAction.restrict)();
  IntColumn get createdAtMs => integer()();

  @override
  Set<Column> get primaryKey => {revisionId};
}

class DerivedInvalidations extends Table {
  TextColumn get revisionId =>
      text().references(Revisions, #id, onDelete: KeyAction.restrict)();
  IntColumn get createdAtMs => integer()();

  @override
  Set<Column> get primaryKey => {revisionId};
}

@DataClassName('ImportJobData')
class ImportJobs extends Table {
  TextColumn get id => text()();
  TextColumn get sourceKind => text()();
  TextColumn get sourceLocator => text().nullable()();
  TextColumn get sourceFingerprint => text()();
  TextColumn get status => text()();
  IntColumn get totalCount => integer()();
  IntColumn get completedCount => integer().withDefault(Constant(0))();
  IntColumn get createdAtMs => integer()();
  IntColumn get updatedAtMs => integer()();
  TextColumn get errorJson => text().withDefault(Constant('{}'))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
    'CHECK (json_valid(error_json))',
    'CHECK (total_count >= 0)',
    'CHECK (completed_count >= 0 AND completed_count <= total_count)',
    "CHECK (status IN ('running', 'completed', 'failed', 'cancelled'))",
  ];
}

@DataClassName('ImportItemData')
class ImportItems extends Table {
  TextColumn get jobId =>
      text().references(ImportJobs, #id, onDelete: KeyAction.cascade)();
  TextColumn get sourcePath => text()();
  TextColumn get sourceSha256 => text().nullable()();
  TextColumn get state => text()();
  TextColumn get targetNodeId => text().nullable()();
  TextColumn get targetPath => text().nullable()();
  TextColumn get errorJson => text().withDefault(Constant('{}'))();
  IntColumn get updatedAtMs => integer()();

  @override
  Set<Column> get primaryKey => {jobId, sourcePath};

  @override
  List<String> get customConstraints => [
    'CHECK (json_valid(error_json))',
    "CHECK (state IN ('pending', 'written', 'skipped', 'failed'))",
  ];
}

typedef PendingRevisionUpload = ({
  RevisionData revision,
  NodeData? node,
  AnnotationData? annotation,
});

/// [knownConflict]: a rejected (forked) revision seen before. It is reported
/// once as [conflict]; later syncs re-read the same envelope and must stay quiet.
/// [missingParent]: the revision's parent is not in this database yet (its
/// envelope comes in another file, or a later sync). Nothing is recorded; the
/// caller retries once more envelopes are in (AU.9).
enum RevisionReceiveResult {
  applied,
  duplicate,
  conflict,
  knownConflict,
  missingParent,
}

const _schemaVersion = 9;

@DriftDatabase(
  tables: [
    DatabaseMetadata,
    Nodes,
    Edges,
    Sources,
    SourceVersions,
    Annotations,
    Chunks,
    Revisions,
    OutboxEntries,
    DerivedInvalidations,
    ImportJobs,
    ImportItems,
  ],
)
class AnthorumDatabase extends _$AnthorumDatabase
    with _Passages, _Revisions, _Imports {
  AnthorumDatabase(super.executor, {this.file});

  /// Where it is kept; null in memory.
  final File? file;

  @override
  int get schemaVersion => _schemaVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    beforeOpen: (_) async {
      final guard = await customSelect(
        "SELECT sql FROM sqlite_master WHERE name = 'revisions_no_delete'",
      ).getSingleOrNull();
      if (!(guard?.read<String>('sql').contains('note-draft:') ?? false)) {
        await transaction(() => _createRevisionGuards(Migrator(this)));
      }
    },
    onCreate: (Migrator m) async {
      await m.createAll();
      await _createIndexes(m);
      await _createQueueIndexes(m);
      await _createRevisionGuards(m);
      await _createImportIndexes(m);
      await _createSourceVersionIndexes(m);
      await _createNodePathIndex(m);
    },
    onUpgrade: (Migrator m, int from, int to) async {
      if (to != 9 || from < 1 || from > 8) {
        throw UnsupportedError(
          'Unsupported schema migration from $from to $to',
        );
      }
      if (from == 1) {
        await m.addColumn(databaseMetadata, databaseMetadata.updatedAtMs);
      }
      if (from < 3) {
        await _createGraphSchema(m);
      }
      if (from < 4) {
        await m.create(outboxEntries);
        await m.create(derivedInvalidations);
        await _createQueueIndexes(m);
        await _createRevisionGuards(m);
      }
      if (from < 5) {
        await m.create(importJobs);
        await m.create(importItems);
        await _createImportIndexes(m);
      }
      if (from < 6) {
        await m.create(sourceVersions);
        await _createSourceVersionIndexes(m);
      }
      if (from < 7) await m.create(annotations);
      if (from < 8) await m.create(chunks);
      if (from < 9) await _createNodePathIndex(m);
    },
  );

  Future<void> _createNodePathIndex(Migrator m) async {
    await m.database.customStatement(
      "CREATE INDEX IF NOT EXISTS idx_nodes_path "
      "ON nodes(json_extract(attributes_json, '\$.path'))",
    );
  }

  Future<void> _createGraphSchema(Migrator m) async {
    await m.create(nodes);
    await m.create(edges);
    await m.create(sources);
    await m.create(revisions);
    await _createIndexes(m);
  }

  Future<void> _createIndexes(Migrator m) async {
    await m.database.customStatement(
      'CREATE INDEX IF NOT EXISTS idx_nodes_type ON nodes(type)',
    );
    await m.database.customStatement(
      'CREATE INDEX IF NOT EXISTS idx_nodes_updated_at_ms ON nodes(updated_at_ms)',
    );
    await m.database.customStatement(
      'CREATE INDEX IF NOT EXISTS idx_edges_from_node_type ON edges(from_node_id, type)',
    );
    await m.database.customStatement(
      'CREATE INDEX IF NOT EXISTS idx_edges_to_node_type ON edges(to_node_id, type)',
    );
    await m.database.customStatement(
      'CREATE INDEX IF NOT EXISTS idx_edges_updated_at_ms ON edges(updated_at_ms)',
    );
    await m.database.customStatement(
      'CREATE INDEX IF NOT EXISTS idx_sources_kind ON sources(kind)',
    );
    await m.database.customStatement(
      'CREATE INDEX IF NOT EXISTS idx_revisions_entity_time ON revisions(entity_kind, entity_id, created_at_ms)',
    );
    await m.database.customStatement(
      'CREATE INDEX IF NOT EXISTS idx_revisions_parent ON revisions(parent_revision_id)',
    );
  }

  Future<void> _createSourceVersionIndexes(Migrator m) async {
    await m.database.customStatement(
      'CREATE INDEX IF NOT EXISTS idx_source_versions_source_created '
      'ON source_versions(source_id, created_at_ms DESC)',
    );
  }

  Future<List<SourceVersionData>> sourceVersionsFor(String sourceId) async =>
      (select(sourceVersions)
            ..where((row) => row.sourceId.equals(sourceId))
            ..orderBy([(row) => OrderingTerm.desc(row.createdAtMs)]))
          .get();

  Future<void> saveAnnotation({
    required String id,
    required String sourceVersionId,
    required int page,
    required int startOffset,
    required int endOffset,
    required String quote,
    required String context,
    required int createdAtMs,
    required int updatedAtMs,
  }) async {
    await into(annotations).insertOnConflictUpdate(
      AnnotationsCompanion.insert(
        id: id,
        sourceVersionId: sourceVersionId,
        page: page,
        startOffset: startOffset,
        endOffset: endOffset,
        quote: quote,
        context: context,
        createdAtMs: createdAtMs,
        updatedAtMs: updatedAtMs,
      ),
    );
  }

  /// Removes the annotation here and, by a revision without content, on the
  /// devices that have it. The id says which state was removed: two devices
  /// that remove the same one agree.
  Future<void> deleteAnnotation(String id) => transaction(() async {
    final head = await _annotationHead(id);
    await (delete(annotations)..where((row) => row.id.equals(id))).go();
    if (head == null || isAnnotationRemoval(head)) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final revision = RevisionData(
      id: 'annotation-removed-${head.id}',
      entityKind: 'annotation',
      entityId: id,
      parentRevisionId: head.id,
      payloadJson: _annotationRemoved,
      createdAtMs: math.max(now, head.createdAtMs + 1),
    );
    await into(revisions).insert(revision);
    await into(outboxEntries).insert(
      OutboxEntry(revisionId: revision.id, createdAtMs: revision.createdAtMs),
    );
  });

  static const _annotationRemoved = '{"removed":true}';

  static bool isAnnotationRemoval(RevisionData revision) =>
      revision.entityKind == 'annotation' &&
      revision.payloadJson == _annotationRemoved;

  Future<List<AnnotationData>> annotationsFor(String sourceVersionId) async =>
      (select(annotations)
            ..where((row) => row.sourceVersionId.equals(sourceVersionId))
            ..orderBy([(row) => OrderingTerm.asc(row.startOffset)]))
          .get();

  Future<void> _createQueueIndexes(Migrator m) async {
    await m.database.customStatement(
      'CREATE INDEX IF NOT EXISTS idx_outbox_created_at_ms ON outbox_entries(created_at_ms)',
    );
    await m.database.customStatement(
      'CREATE INDEX IF NOT EXISTS idx_invalidations_created_at_ms ON derived_invalidations(created_at_ms)',
    );
  }

  Future<void> _createRevisionGuards(Migrator m) async {
    await m.database.customStatement('''
      CREATE TRIGGER IF NOT EXISTS revisions_no_update
      BEFORE UPDATE ON revisions
      BEGIN SELECT RAISE(ABORT, 'revisions are immutable'); END
    ''');
    await m.database.customStatement(
      'DROP TRIGGER IF EXISTS revisions_no_delete',
    );
    await m.database.customStatement('''
      CREATE TRIGGER revisions_no_delete
      BEFORE DELETE ON revisions
      WHEN NOT EXISTS (
        SELECT 1 FROM database_metadata WHERE key = 'note-draft:' || OLD.id
      ) OR EXISTS (
        SELECT 1 FROM revisions WHERE parent_revision_id = OLD.id
      )
      BEGIN SELECT RAISE(ABORT, 'revisions are immutable'); END
    ''');
  }

  Future<void> _createImportIndexes(Migrator m) async {
    await m.database.customStatement(
      'CREATE INDEX IF NOT EXISTS idx_import_items_job_state ON import_items(job_id, state)',
    );
  }

  Future<String?> readMetadata(String key) async => (await (select(
    databaseMetadata,
  )..where((t) => t.key.equals(key))).getSingleOrNull())?.value;

  Future<void> writeMetadata(String key, String value) =>
      into(databaseMetadata).insertOnConflictUpdate(
        DatabaseMetadataData(
          key: key,
          value: value,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );

  /// Removes the second copy of the pages that older versions kept only for
  /// search: the full-text table and the node rows that nothing refers to.
  /// The schema stays, so an older version still opens the file; if it makes
  /// the copy again, the next call removes it again. True when a clean-up ran
  /// to its end, false when there was none to do or it was stopped.
  Future<bool> removePageCopy({bool Function()? isCancelled}) async {
    bool stopped() => isCancelled?.call() ?? false;
    final found = await customSelect(
      'SELECT EXISTS (SELECT 1 FROM sqlite_master '
      "WHERE name = 'node_search_fts') AS copy, "
      'EXISTS (SELECT 1 FROM database_metadata WHERE key = ?) AS space',
      variables: [Variable.withString(_pageCopySpaceKey)],
    ).getSingle();
    final copy = found.read<bool>('copy');
    if (!copy && !found.read<bool>('space')) return false;
    if (copy) {
      String? after;
      while (true) {
        if (stopped()) return false;
        final last = await transaction(() => _removePageRows(after));
        if (last == null) break;
        after = last;
      }
      // The table goes last: while it is there, a stopped clean-up goes on.
      await transaction(() async {
        await delete(derivedInvalidations).go();
        await (delete(databaseMetadata)
              ..where((t) => t.key.equals('node_projection_complete_revision')))
            .go();
        await writeMetadata(_pageCopySpaceKey, '1');
        await customStatement('DROP TABLE node_search_fts');
      });
    }
    if (stopped()) return false;
    try {
      await customStatement('VACUUM');
      await customStatement('PRAGMA wal_checkpoint(TRUNCATE)');
    } catch (error) {
      // A full disk, for one: the file keeps its size, nothing is lost.
      if (_isDamage(error)) rethrow;
    }
    await (delete(
      databaseMetadata,
    )..where((t) => t.key.equals(_pageCopySpaceKey))).go();
    return true;
  }

  /// One batch of [removePageCopy]: looks at the next 500 nodes [after] an id
  /// and deletes those without a history, an edge or an import record. Returns
  /// the last id it looked at, or null when none is left.
  Future<String?> _removePageRows(String? after) async {
    final ids = [
      for (final row in await customSelect(
        'SELECT id FROM nodes ${after == null ? '' : 'WHERE id > ? '}'
        'ORDER BY id LIMIT 500',
        variables: [if (after != null) Variable.withString(after)],
      ).get())
        row.read<String>('id'),
    ];
    if (ids.isEmpty) return null;
    final marks = List.filled(ids.length, '?').join(', ');
    await customUpdate(
      'DELETE FROM nodes WHERE id IN ($marks) '
      'AND NOT EXISTS (SELECT 1 FROM revisions '
      "WHERE entity_kind = 'node' AND entity_id = nodes.id) "
      'AND NOT EXISTS (SELECT 1 FROM edges WHERE from_node_id = nodes.id) '
      'AND NOT EXISTS (SELECT 1 FROM edges WHERE to_node_id = nodes.id) '
      // Not correlated: import_items has no index on the node id.
      'AND id NOT IN (SELECT target_node_id FROM import_items '
      'WHERE target_node_id IS NOT NULL)',
      variables: [for (final id in ids) Variable.withString(id)],
      updates: {nodes},
    );
    return ids.last;
  }

  Future<Map<String, String>> sourceLocatorsForIds(
    Iterable<String> sourceIds,
  ) async {
    final ids = sourceIds.toSet().toList();
    if (ids.isEmpty) return const {};
    final placeholders = List.filled(ids.length, '?').join(', ');
    final rows = await customSelect(
      'SELECT id, locator FROM sources WHERE id IN ($placeholders)',
      variables: [for (final id in ids) Variable.withString(id)],
    ).get();
    final locators = <String, String>{};
    for (final row in rows) {
      final locator = row.readNullable<String>('locator');
      if (locator != null) locators[row.read<String>('id')] = locator;
    }
    return locators;
  }

  /// Whether [stableVaultId] has claimed this database.
  Future<bool> ownedBy(String stableVaultId) async {
    final owner =
        await (select(databaseMetadata)
              ..where((table) => table.key.equals(_vaultOwnerMetadataKey)))
            .getSingleOrNull();
    return owner?.value == stableVaultId;
  }

  /// Erases everything this database holds, owner claim included, and
  /// compacts the file so deleted pages don't keep old rows. Used when the
  /// owning vault is disconnected but the connection stays open (the shared
  /// `tylog.db`); the next vault to claim it starts empty.
  Future<void> eraseForNewOwner() async {
    await customStatement('PRAGMA foreign_keys = OFF');
    try {
      await transaction(() async {
        final objects = await customSelect(
          "SELECT type, name FROM sqlite_master "
          "WHERE type IN ('trigger', 'view', 'table') "
          "AND name NOT LIKE 'sqlite_%' "
          "ORDER BY CASE type WHEN 'trigger' THEN 0 WHEN 'view' THEN 1 "
          "ELSE 2 END",
        ).get();
        for (final row in objects) {
          final type = row.read<String>('type');
          final name = row.read<String>('name');
          // An FTS table drops its shadow tables with it.
          final exists = await customSelect(
            'SELECT 1 FROM sqlite_master WHERE name = ?',
            variables: [Variable.withString(name)],
          ).getSingleOrNull();
          if (exists == null) continue;
          await customStatement(
            'DROP ${type.toUpperCase()} IF EXISTS "${name.replaceAll('"', '""')}"',
          );
        }
        await migration.onCreate(createMigrator());
      });
    } finally {
      await customStatement('PRAGMA foreign_keys = ON');
    }
    await customStatement('VACUUM');
    await customStatement('PRAGMA wal_checkpoint(TRUNCATE)');
  }

  ///
  /// A vault with a file of its own does not take the shared one: that one is
  /// free again after damage, and the vault would leave its own rows behind.
  Future<bool> claimVault(String stableVaultId) async {
    if (file case final file?) {
      final own = File(
        '${file.parent.path}/${_vaultDatabaseName(stableVaultId)}',
      );
      if (own.path != file.path &&
          await own.exists() &&
          !await ownedBy(stableVaultId)) {
        return false;
      }
    }
    if (stableVaultId.isEmpty) {
      throw ArgumentError.value(stableVaultId, 'stableVaultId');
    }
    return transaction(() async {
      await into(databaseMetadata).insert(
        DatabaseMetadataCompanion.insert(
          key: _vaultOwnerMetadataKey,
          value: stableVaultId,
          updatedAtMs: Value(DateTime.now().millisecondsSinceEpoch),
        ),
        mode: InsertMode.insertOrIgnore,
      );
      final owner =
          await (select(databaseMetadata)
                ..where((table) => table.key.equals(_vaultOwnerMetadataKey)))
              .getSingleOrNull();
      return owner?.value == stableVaultId;
    });
  }
}
