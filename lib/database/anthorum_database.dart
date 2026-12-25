import 'dart:math' as math;
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';

part 'anthorum_database.g.dart';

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

class NodeSummary {
  const NodeSummary({
    required this.id,
    required this.type,
    required this.title,
    required this.attributesJson,
    required this.updatedAtMs,
  });

  final String id;
  final String type;
  final String title;
  final String attributesJson;
  final int updatedAtMs;
}

class NodeSummaryPage {
  const NodeSummaryPage({
    required this.nodes,
    required this.nextCursor,
    required this.complete,
  });

  final List<NodeSummary> nodes;
  final String? nextCursor;
  final bool complete;
}

class GraphNodeDistance {
  const GraphNodeDistance({required this.id, required this.depth});

  final String id;
  final int depth;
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
class AnthorumDatabase extends _$AnthorumDatabase {
  static const nodeProjectionKey = 'node_projection_complete_revision';

  AnthorumDatabase(super.executor);

  @override
  int get schemaVersion => 9;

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

  Future<List<AnnotationData>> annotationsFor(String sourceVersionId) async =>
      (select(annotations)
            ..where((row) => row.sourceVersionId.equals(sourceVersionId))
            ..orderBy([(row) => OrderingTerm.asc(row.startOffset)]))
          .get();

  /// Resolves a bounded set of retrieved chunks in one query, preserving the
  /// caller's hit order for cited navigation.
  Future<
    List<
      ({
        String chunkId,
        String sourceId,
        String sourceVersionId,
        int startOffset,
        int endOffset,
      })
    >
  >
  navigationForChunks(Iterable<String> chunkIds) async {
    final ids = chunkIds.toList(growable: false);
    if (ids.isEmpty) return const [];
    if (ids.length > 100) {
      throw ArgumentError.value(
        ids.length,
        'chunkIds',
        'must contain at most 100 ids',
      );
    }
    final placeholders = List.filled(ids.length, '?').join(', ');
    final rows = await customSelect(
      '''
      SELECT c.id AS chunk_id, v.source_id, c.source_version_id,
             c.start_offset, c.end_offset
      FROM chunks c
      JOIN source_versions v ON v.id = c.source_version_id
      WHERE c.id IN ($placeholders)
      ''',
      variables: [for (final id in ids) Variable.withString(id)],
    ).get();
    final byId = {
      for (final row in rows)
        row.read<String>('chunk_id'): (
          chunkId: row.read<String>('chunk_id'),
          sourceId: row.read<String>('source_id'),
          sourceVersionId: row.read<String>('source_version_id'),
          startOffset: row.read<int>('start_offset'),
          endOffset: row.read<int>('end_offset'),
        ),
    };
    return [for (final id in ids) ?byId[id]];
  }

  Future<List<GraphNodeDistance>> boundedNeighborhood(
    String nodeId, {
    int maxDepth = 3,
    int maxNodes = 200,
    int maxEdges = 500,
  }) async {
    if (maxDepth < 0 || maxDepth > 10) {
      throw ArgumentError.value(
        maxDepth,
        'maxDepth',
        'must be between 0 and 10',
      );
    }
    if (maxNodes < 1 || maxNodes > 200) {
      throw ArgumentError.value(
        maxNodes,
        'maxNodes',
        'must be between 1 and 200',
      );
    }
    if (maxEdges < 0 || maxEdges > 500) {
      throw ArgumentError.value(
        maxEdges,
        'maxEdges',
        'must be between 0 and 500',
      );
    }

    final seed = await customSelect(
      'SELECT id FROM nodes WHERE id = ? LIMIT 1',
      variables: [Variable.withString(nodeId)],
      readsFrom: {nodes},
    ).get();
    if (seed.isEmpty) return const [];

    final distances = <String, int>{nodeId: 0};
    var frontier = <String>[nodeId];
    var examinedEdges = 0;
    for (
      var depth = 0;
      depth < maxDepth &&
          frontier.isNotEmpty &&
          distances.length < maxNodes &&
          examinedEdges < maxEdges;
      depth++
    ) {
      final placeholders = List.filled(frontier.length, '?').join(', ');
      final rows = await customSelect(
        'SELECT DISTINCT id, from_node_id, to_node_id FROM edges '
        'WHERE from_node_id IN ($placeholders) OR to_node_id IN ($placeholders) '
        'ORDER BY id LIMIT ?',
        variables: [
          ...frontier.map(Variable.withString),
          ...frontier.map(Variable.withString),
          Variable.withInt(maxEdges - examinedEdges),
        ],
        readsFrom: {edges},
      ).get();
      examinedEdges += rows.length;

      final next = <String>{};
      for (final row in rows) {
        final from = row.read<String>('from_node_id');
        final to = row.read<String>('to_node_id');
        if (frontier.contains(from)) {
          next.add(to);
        }
        if (frontier.contains(to)) {
          next.add(from);
        }
      }
      final candidates = next.where((id) => !distances.containsKey(id)).toList()
        ..sort();
      final room = maxNodes - distances.length;
      final accepted = candidates.take(room).toList(growable: false);
      for (final id in accepted) {
        distances[id] = depth + 1;
      }
      frontier = accepted;
    }

    return [
      for (final entry in distances.entries)
        GraphNodeDistance(id: entry.key, depth: entry.value),
    ]..sort((a, b) {
      final depth = a.depth.compareTo(b.depth);
      return depth == 0 ? a.id.compareTo(b.id) : depth;
    });
  }

  Future<void> deleteEdge(String edgeId) async {
    await (delete(edges)..where((row) => row.id.equals(edgeId))).go();
  }

  Future<List<ChunkData>> pendingChunks({int limit = 100}) =>
      (select(chunks)
            ..where((row) => row.status.equals('pending'))
            ..orderBy([(row) => OrderingTerm.asc(row.id)])
            ..limit(limit))
          .get();

  Future<void> completeChunk(
    String id, {
    required String model,
    required List<int> embedding,
  }) async {
    await (update(chunks)..where((row) => row.id.equals(id))).write(
      ChunksCompanion(
        status: const Value('complete'),
        embeddingModel: Value(model),
        embedding: Value(Uint8List.fromList(embedding)),
      ),
    );
  }

  Expression<bool> _embeddedWith(String model) =>
      chunks.status.equals('complete') &
      chunks.embeddingModel.equals(model) &
      chunks.embedding.isNotNull();

  Future<int> embeddedChunkCount({required String model}) {
    final count = chunks.id.count();
    return (selectOnly(chunks)
          ..addColumns([count])
          ..where(_embeddedWith(model)))
        .map((row) => row.read(count)!)
        .getSingle();
  }

  /// Keyset page of (id, Float32 bytes) without chunk text, for building the
  /// in-memory search index with bounded transient memory.
  Future<List<({String id, Uint8List embedding})>> embeddedChunkPage({
    required String model,
    String? afterId,
    int limit = 2000,
  }) async {
    final query = selectOnly(chunks)
      ..addColumns([chunks.id, chunks.embedding])
      ..where(
        afterId == null
            ? _embeddedWith(model)
            : _embeddedWith(model) & chunks.id.isBiggerThanValue(afterId),
      )
      ..orderBy([OrderingTerm.asc(chunks.id)])
      ..limit(limit);
    return [
      for (final row in await query.get())
        (id: row.read(chunks.id)!, embedding: row.read(chunks.embedding)!),
    ];
  }

  /// Exact Float32 vectors for a bounded set of chunk ids (rerank step).
  Future<List<({String id, List<int> embedding})>> embeddingsForChunks(
    Iterable<String> ids, {
    required String model,
  }) async {
    final wanted = ids.toList();
    if (wanted.isEmpty) return const [];
    final rows =
        await (selectOnly(chunks)
              ..addColumns([chunks.id, chunks.embedding])
              ..where(_embeddedWith(model) & chunks.id.isIn(wanted)))
            .get();
    return [
      for (final row in rows)
        (id: row.read(chunks.id)!, embedding: row.read(chunks.embedding)!),
    ];
  }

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

  Future<List<ImportItemData>> pendingImportItems(
    String jobId, {
    int limit = 100,
  }) =>
      (select(importItems)
            ..where((t) => t.jobId.equals(jobId) & t.state.equals('pending'))
            ..orderBy([(t) => OrderingTerm.asc(t.sourcePath)])
            ..limit(limit))
          .get();

  Future<NodeSummaryPage> pageNodeSummaries({
    String? afterId,
    String? type,
    int limit = 50,
  }) async {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'must be between 1 and 100');
    }
    final conditions = <String>[];
    final variables = <Variable<Object>>[];
    if (afterId != null) {
      conditions.add('id > ?');
      variables.add(Variable.withString(afterId));
    }
    if (type != null) {
      conditions.add('type = ?');
      variables.add(Variable.withString(type));
    }
    variables.add(Variable.withInt(limit));
    final where = conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')}';
    final rows = await customSelect('''
      SELECT id, type, title, attributes_json, updated_at_ms
      FROM nodes
      $where
      ORDER BY id ASC
      LIMIT ?
      ''', variables: variables).get();
    final nodes = [
      for (final row in rows)
        NodeSummary(
          id: row.read<String>('id'),
          type: row.read<String>('type'),
          title: row.read<String>('title'),
          attributesJson: row.read<String>('attributes_json'),
          updatedAtMs: row.read<int>('updated_at_ms'),
        ),
    ];
    return NodeSummaryPage(
      nodes: nodes,
      nextCursor: nodes.length == limit ? nodes.last.id : null,
      complete: await nodeProjectionComplete(),
    );
  }

  Future<bool> nodeProjectionComplete() async {
    final row = await (select(
      databaseMetadata,
    )..where((table) => table.key.equals(nodeProjectionKey))).getSingleOrNull();
    final revision = row == null ? null : int.tryParse(row.value);
    return revision != null && revision >= 0;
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

  Future<void> markNodeProjectionComplete(int revision) async {
    if (revision < 0) throw ArgumentError.value(revision, 'revision');
    await into(databaseMetadata).insertOnConflictUpdate(
      DatabaseMetadataData(
        key: nodeProjectionKey,
        value: '$revision',
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  /// Deletes projection-only rows (no revisions) for [ids]: duplicates an
  /// earlier projection wrote under an imported note's header id.
  Future<void> dropProjectedNodes(Iterable<String> ids) async {
    final list = ids.toSet().toList();
    // Batched: node_id is UNINDEXED in the FTS table, so each DELETE scans
    // it once; per-id deletes would be quadratic on a large vault.
    for (var i = 0; i < list.length; i += 500) {
      final chunk = list.sublist(i, math.min(i + 500, list.length));
      final marks = List.filled(chunk.length, '?').join(', ');
      final vars = [for (final id in chunk) Variable.withString(id)];
      await transaction(() async {
        await _ensureNodeSearch();
        final drop = [
          for (final row in await customSelect(
            // Only rows nothing refers to: no revisions, edges or import
            // mappings (edges would dangle, mappings point at the node).
            'SELECT id FROM nodes WHERE id IN ($marks) AND NOT EXISTS ('
            "SELECT 1 FROM revisions WHERE entity_kind = 'node' "
            'AND entity_id = nodes.id) AND NOT EXISTS ('
            'SELECT 1 FROM edges WHERE from_node_id = nodes.id '
            'OR to_node_id = nodes.id) AND NOT EXISTS ('
            'SELECT 1 FROM import_items WHERE target_node_id = nodes.id)',
            variables: vars,
          ).get())
            row.read<String>('id'),
        ];
        if (drop.isEmpty) return;
        final dropMarks = List.filled(drop.length, '?').join(', ');
        await customStatement(
          'DELETE FROM nodes WHERE id IN ($dropMarks)',
          drop,
        );
        await customStatement(
          'DELETE FROM node_search_fts WHERE node_id IN ($dropMarks)',
          drop,
        );
      });
    }
  }

  /// Inserts nodes that are not in the table yet (search rows included).
  /// An existing node is left alone unless it is projection-only (no
  /// revisions) and its content changed on disk: then its row and search row
  /// are rewritten, so text added to a note later (a screenshot's OCR section)
  /// becomes searchable. App-authored nodes always win.
  Future<void> projectNodes(Iterable<NodeData> projected) async {
    await transaction(() async {
      await _ensureNodeSearch();
      for (final node in projected) {
        final existing = await (select(
          nodes,
        )..where((t) => t.id.equals(node.id))).getSingleOrNull();
        if (existing != null) {
          if (existing.content == node.content) continue;
          final revised = await customSelect(
            "SELECT 1 FROM revisions WHERE entity_kind = 'node' "
            'AND entity_id = ? LIMIT 1',
            variables: [Variable.withString(node.id)],
          ).getSingleOrNull();
          if (revised != null) continue;
          await (update(nodes)..where((t) => t.id.equals(node.id))).write(
            NodesCompanion(
              type: Value(node.type),
              title: Value(node.title),
              content: Value(node.content),
              attributesJson: Value(node.attributesJson),
              updatedAtMs: Value(node.updatedAtMs),
            ),
          );
          await _upsertNodeSearch(node);
          continue;
        }
        await into(nodes).insert(node);
        // New node: no FTS row to delete. The delete in _upsertNodeSearch
        // scans the whole FTS table (node_id is UNINDEXED), which made a
        // 9,800-note projection quadratic and held the DB for minutes.
        await customStatement(
          'INSERT INTO node_search_fts(node_id, title, content, attributes) '
          'VALUES (?, ?, ?, ?)',
          [node.id, node.title, node.content, node.attributesJson],
        );
      }
    });
  }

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

  /// Reopens a resumable job and returns its next pending batch.
  Future<List<ImportItemData>> resumeImportJob(
    String jobId, {
    int limit = 100,
  }) async {
    if (limit < 1 || limit > 1000) {
      throw ArgumentError.value(limit, 'limit', 'must be between 1 and 1000');
    }
    await transaction(() async {
      final job = await (select(
        importJobs,
      )..where((table) => table.id.equals(jobId))).getSingleOrNull();
      if (job == null) throw StateError('Import job does not exist');
      if (job.status == 'completed') return;
      await (update(
        importJobs,
      )..where((table) => table.id.equals(jobId))).write(
        ImportJobsCompanion(
          status: const Value('running'),
          updatedAtMs: Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );
    });
    return pendingImportItems(jobId, limit: limit);
  }

  Future<void> cancelImportJob(String jobId, {int? nowMs}) async {
    final changed =
        await (update(importJobs)..where(
              (table) =>
                  table.id.equals(jobId) & table.status.isNotIn(['completed']),
            ))
            .write(
              ImportJobsCompanion(
                status: const Value('cancelled'),
                updatedAtMs: Value(
                  nowMs ?? DateTime.now().millisecondsSinceEpoch,
                ),
              ),
            );
    if (changed == 0) {
      final exists = await (select(
        importJobs,
      )..where((table) => table.id.equals(jobId))).getSingleOrNull();
      if (exists == null) throw StateError('Import job does not exist');
    }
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
          !isAnnotationRemoval(revision)) {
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
    final removes = isAnnotationRemoval(revision);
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
        return;
      }
      await into(importJobs).insert(job);
      await batch((batch) {
        batch.insertAll(importItems, items);
      });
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
    await _ensureNodeSearch();
    await into(nodes).insertOnConflictUpdate(node);
    await _upsertNodeSearch(node);
    await into(revisions).insert(revision);
    if (queuePublication) {
      await into(outboxEntries).insert(
        OutboxEntry(revisionId: revision.id, createdAtMs: revision.createdAtMs),
      );
    }
    await into(derivedInvalidations).insert(
      DerivedInvalidation(
        revisionId: revision.id,
        createdAtMs: revision.createdAtMs,
      ),
    );
  }

  Future<void> _ensureNodeSearch() => customStatement('''
    CREATE VIRTUAL TABLE IF NOT EXISTS node_search_fts USING fts5(
      node_id UNINDEXED,
      title,
      content,
      attributes,
      tokenize = 'unicode61 remove_diacritics 2'
    )
  ''');

  Future<void> rebuildNodeSearch() async {
    await transaction(() async {
      await _ensureNodeSearch();
      await customStatement('DELETE FROM node_search_fts');
      await customStatement('''
        INSERT INTO node_search_fts(node_id, title, content, attributes)
        SELECT id, title, content, attributes_json FROM nodes
      ''');
    });
  }

  Future<void> _upsertNodeSearch(NodeData node) async {
    await customStatement('DELETE FROM node_search_fts WHERE node_id = ?', [
      node.id,
    ]);
    await customStatement(
      'INSERT INTO node_search_fts(node_id, title, content, attributes) '
      'VALUES (?, ?, ?, ?)',
      [node.id, node.title, node.content, node.attributesJson],
    );
  }

  /// Reindexes only the supplied IDs and returns the number inspected.
  Future<int> refreshNodeSearch(Iterable<String> nodeIds) async {
    final ids = nodeIds.toSet();
    if (ids.isEmpty) return 0;
    await transaction(() async {
      await _ensureNodeSearch();
      for (final id in ids) {
        final node = await (select(
          nodes,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        await customStatement('DELETE FROM node_search_fts WHERE node_id = ?', [
          id,
        ]);
        if (node != null) await _upsertNodeSearch(node);
      }
    });
    return ids.length;
  }

  Future<List<String>> searchNodeIds(String query, {int limit = 50}) async {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'must be between 1 and 100');
    }
    final terms = query
        .trim()
        .split(RegExp(r'\s+'))
        .where((term) => term.isNotEmpty)
        .map((term) => '"${term.replaceAll('"', '""')}"*')
        .join(' AND ');
    if (terms.isEmpty) return const [];
    await _ensureNodeSearch();
    final rows = await customSelect(
      '''
      SELECT node_id FROM node_search_fts
      JOIN nodes ON nodes.id = node_search_fts.node_id
      WHERE node_search_fts MATCH ?
        AND json_extract(nodes.attributes_json, '\$.deletedAtMs') IS NULL
      ORDER BY bm25(node_search_fts, 0.0, 10.0, 1.0, 1.0)
      LIMIT ?
      ''',
      variables: [Variable.withString(terms), Variable.withInt(limit)],
    ).get();
    return [for (final row in rows) row.read<String>('node_id')];
  }

  /// Resolves durable graph IDs back to vault paths for imported notes.
  Future<Map<String, String>> nodePathsForIds(Iterable<String> nodeIds) async {
    final ids = nodeIds.toSet().toList();
    if (ids.isEmpty) return const {};
    final placeholders = List.filled(ids.length, '?').join(', ');
    final rows = await customSelect(
      "SELECT id, json_extract(attributes_json, '\$.path') AS path "
      'FROM nodes WHERE id IN ($placeholders)',
      variables: [for (final id in ids) Variable.withString(id)],
    ).get();
    final paths = <String, String>{};
    for (final row in rows) {
      final path = row.readNullable<String>('path');
      if (path != null) paths[row.read<String>('id')] = path;
    }
    return paths;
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

  Future<bool> claimVault(String stableVaultId) async {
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

const _vaultOwnerMetadataKey = 'database_owner_vault_id';

Future<AnthorumDatabase> openDatabase() async {
  final dir = await getApplicationSupportDirectory();
  final file = File('${dir.path}/tylog.db');
  return openDatabaseWithFile(file);
}

Future<AnthorumDatabase> openDatabaseForVault(String stableVaultId) async {
  if (stableVaultId.isEmpty) {
    throw ArgumentError.value(stableVaultId, 'stableVaultId');
  }
  final dir = await getApplicationSupportDirectory();
  final legacy = await openDatabaseWithFile(File('${dir.path}/tylog.db'));
  try {
    if (await legacy.claimVault(stableVaultId)) return legacy;
  } catch (_) {
    // No caller owns this connection when claiming fails. Let Drift finalize
    // its statements and close its background isolate before propagating.
    await legacy.close();
    rethrow;
  }
  await legacy.close();
  return openDatabaseWithFile(
    File('${dir.path}/${_vaultDatabaseName(stableVaultId)}'),
  );
}

/// Deletes the separate index database of [stableVaultId], if it has one
/// (the first vault lives in the shared `tylog.db`; see
/// [AnthorumDatabase.eraseForNewOwner]). The connection must be closed first.
Future<void> deleteVaultDatabaseFile(String stableVaultId) async {
  if (stableVaultId.isEmpty) return;
  final dir = await getApplicationSupportDirectory();
  final base = '${dir.path}/${_vaultDatabaseName(stableVaultId)}';
  for (final suffix in const ['', '-wal', '-shm', '-journal']) {
    final file = File('$base$suffix');
    if (await file.exists()) await file.delete();
  }
}

String _vaultDatabaseName(String stableVaultId) =>
    'tylog-${sha256.convert(utf8.encode(stableVaultId))}.db';

Future<AnthorumDatabase> openDatabaseWithFile(File file) async {
  // Drift owns the statements and the worker isolate. Always await db.close()
  // when releasing ownership; don't dispose raw handles or kill the isolate.
  final db = AnthorumDatabase(
    NativeDatabase.createInBackground(
      file,
      setup: (database) {
        database.execute('PRAGMA journal_mode = WAL');
        database.execute('PRAGMA foreign_keys = ON');
        database.execute('PRAGMA busy_timeout = 5000');
      },
    ),
  );
  try {
    await db.customSelect('SELECT 1').getSingle();
    return db;
  } catch (_) {
    await db.close();
    rethrow;
  }
}
