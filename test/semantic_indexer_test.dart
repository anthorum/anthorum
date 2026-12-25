import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/retrieval/note_chunk_sync.dart';
import 'package:anthorum/retrieval/semantic_indexer.dart';

void main() {
  test(
    'final progress reconciles chunks added during a cancelled batch',
    () async {
      final db = AnthorumDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await syncNoteChunks(db, {'a.md': (title: 'A', text: 'first note')});
      var cancel = false;
      final indexer = SemanticIndexer(
        db: db,
        batch: 1,
        embed: (_) async {
          await syncNoteChunks(
            db,
            {'b.md': (title: 'B', text: 'new note')},
            allPaths: {'a.md', 'b.md'},
          );
          cancel = true;
          return [1, 2];
        },
      );
      addTearDown(indexer.progress.dispose);
      final updates = <int>[];
      indexer.progress.addListener(
        () => updates.add(indexer.progress.value.done),
      );
      await indexer.runUntilIdle(cancelled: () => cancel);
      expect(indexer.progress.value, (done: 1, pending: 1, running: false));
      expect(updates, contains(1));
      expect((await db.pendingChunks()).length, 1);
    },
  );

  test(
    'embeds pending chunks, cancels between batches, and is single-flight',
    () async {
      final db = AnthorumDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await syncNoteChunks(db, {
        'a.md': (title: 'A', text: List.filled(1600, 'a').join()),
      });
      var calls = 0;
      var cancel = false;
      final indexer = SemanticIndexer(
        db: db,
        batch: 1,
        embed: (_) async {
          calls++;
          cancel = true;
          return [1, 2];
        },
      );
      final first = indexer.runUntilIdle(cancelled: () => cancel);
      expect(identical(first, indexer.runUntilIdle()), isTrue);
      await first;
      expect(calls, 1);
      expect((await db.pendingChunks()).length, greaterThan(0));
      cancel = false;
      await indexer.runUntilIdle();
      expect(await db.pendingChunks(), isEmpty);
      expect(indexer.progress.value.running, isFalse);
    },
  );

  test('a chunk that always fails ends the run instead of spinning', () async {
    final db = AnthorumDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await syncNoteChunks(db, {'a.md': (title: 'A', text: 'short note')});
    var calls = 0;
    final indexer = SemanticIndexer(
      db: db,
      embed: (_) async {
        calls++;
        throw StateError('model unavailable');
      },
    );
    await expectLater(
      indexer.runUntilIdle().timeout(const Duration(seconds: 5)),
      throwsStateError,
    );
    // The chunk, then one try to see that it is the model and not the text.
    expect(calls, 2);
    expect(indexer.progress.value, (done: 0, pending: 1, running: false));
  });

  test('text that cannot be embedded does not hold up the rest', () async {
    final db = AnthorumDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await syncNoteChunks(db, {
      for (var i = 0; i < 20; i++) 'n$i.md': (title: 'N$i', text: 'note $i'),
    });
    final all = await db.pendingChunks();
    // The first in line, a whole batch and more.
    final bad = {for (final chunk in all.take(5)) chunk.content};
    final indexer = SemanticIndexer(
      db: db,
      batch: 2,
      embed: (text) async =>
          bad.contains(text) ? throw StateError('too long') : [1, 2],
    );
    addTearDown(indexer.progress.dispose);
    await indexer.runUntilIdle().timeout(const Duration(seconds: 5));
    expect((await db.pendingChunks()).map((c) => c.content).toSet(), bad);
    expect(indexer.failed, 5);
  });
}
