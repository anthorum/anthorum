import '../database/anthorum_database.dart';
import 'chunking.dart';

/// Stores the pieces of a text that search reads.
extension ChunkRows on AnthorumDatabase {
  Future<void> saveChunks(Iterable<TextChunk> values) async {
    await batch((batch) {
      batch.insertAllOnConflictUpdate(
        chunks,
        values
            .map(
              (chunk) => ChunksCompanion.insert(
                id: chunk.id,
                sourceVersionId: chunk.sourceVersionId,
                startOffset: chunk.start,
                endOffset: chunk.end,
                content: chunk.text,
                sha256: chunk.sha256,
              ),
            )
            .toList(),
      );
    });
  }
}
