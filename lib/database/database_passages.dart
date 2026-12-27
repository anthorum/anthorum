part of 'anthorum_database.dart';

/// The passages that search by meaning reads, and their vectors.
mixin _Passages on _$AnthorumDatabase {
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

  /// Chunks without an embedding, in id order, starting [after] an id.
  Future<List<ChunkData>> pendingChunks({int limit = 100, String? after}) =>
      (select(chunks)
            ..where(
              (row) => after == null
                  ? row.status.equals('pending')
                  : row.status.equals('pending') &
                        row.id.isBiggerThanValue(after),
            )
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
}
