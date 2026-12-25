import '../database/anthorum_database.dart';

typedef ChunkEmbedder = Future<List<int>> Function(String text);

class EmbeddingBatchResult {
  const EmbeddingBatchResult({
    required this.claimed,
    required this.completed,
    required this.failed,
    this.last,
    this.error,
  });

  final int claimed;
  final int completed;
  final int failed;

  /// Id of the last chunk tried; the next batch starts after it.
  final String? last;

  /// Why the last failed chunk failed.
  final Object? error;
}

/// Processes a bounded page of pending chunks. A failed item stays pending so
/// the next invocation (or a fresh process) can retry it safely.
Future<EmbeddingBatchResult> runEmbeddingBatch({
  required AnthorumDatabase database,
  required String model,
  required ChunkEmbedder embed,
  int limit = 32,
  String? after,
}) async {
  if (limit < 1 || limit > 1000) {
    throw ArgumentError.value(limit, 'limit', 'must be between 1 and 1000');
  }
  final pending = await database.pendingChunks(limit: limit, after: after);
  var completed = 0;
  var failed = 0;
  Object? lastError;
  for (final chunk in pending) {
    // Keep the UI/event queue responsive when an embedder completes inline.
    await Future<void>.delayed(Duration.zero);
    try {
      final embedding = await embed(chunk.content);
      if (embedding.isEmpty) {
        throw StateError('embedder returned an empty vector');
      }
      await database.completeChunk(
        chunk.id,
        model: model,
        embedding: embedding,
      );
      completed++;
    } catch (error) {
      failed++;
      lastError = error;
    }
  }
  return EmbeddingBatchResult(
    claimed: pending.length,
    completed: completed,
    failed: failed,
    last: pending.lastOrNull?.id,
    error: lastError,
  );
}
