import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../database/anthorum_database.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'embedding_jobs.dart';
import 'semantic_model.dart';

class SemanticIndexer {
  SemanticIndexer({
    required this.db,
    required this.embed,
    this.model = kSemanticModelId,
    this.batch = 16,
  });

  final AnthorumDatabase db;
  final ChunkEmbedder embed;
  final String model;
  final int batch;
  final progress = ValueNotifier<({int done, int pending, bool running})>((
    done: 0,
    pending: 0,
    running: false,
  ));
  Future<void>? _inFlight;

  /// Chunks the last run could not embed. They stay pending for the next run.
  int failed = 0;

  Future<void> runUntilIdle({bool Function()? cancelled}) {
    final active = _inFlight;
    if (active != null) return active;
    late Future<void> flight;
    flight = _run(cancelled).whenComplete(() {
      if (identical(_inFlight, flight)) _inFlight = null;
    });
    _inFlight = flight;
    return flight;
  }

  Future<void> _run(bool Function()? cancelled) async {
    var done = 0;
    var batches = 0;
    String? after;
    failed = 0;
    var pending = await _pendingCount();
    progress.value = (done: done, pending: pending, running: true);
    try {
      while (!(cancelled?.call() ?? false)) {
        final result = await runEmbeddingBatch(
          database: db,
          model: model,
          embed: embed,
          limit: batch,
          after: after,
        );
        done += result.completed;
        pending -= result.completed;
        if (pending < 0) pending = 0;
        // COUNT scans the chunk table. Reconcile concurrent additions/deletions
        // periodically, while reporting this worker's completions each batch.
        if (++batches % 16 == 0) pending = await _pendingCount();
        progress.value = (done: done, pending: pending, running: true);
        // Go past a chunk that fails: it must not hold up all the later ones.
        failed += result.failed;
        after = result.last;
        if (result.claimed == 0) {
          // Text added meanwhile can stand before the place we came to.
          if (await _pendingCount() <= failed) break;
          failed = 0;
          continue;
        }
        // Nothing worked in a whole batch: is it these chunks, or the model?
        if (result.completed == 0) {
          try {
            await embed('test');
          } catch (error, stack) {
            AppLog.instance?.record('semantic index', error, stack);
            throw result.error!;
          }
        }
        await Future<void>.delayed(Duration.zero);
      }
    } finally {
      try {
        pending = await _pendingCount();
      } finally {
        progress.value = (done: done, pending: pending, running: false);
      }
    }
  }

  Future<int> _pendingCount() async {
    final count = db.chunks.id.count();
    return (await (db.selectOnly(db.chunks)
          ..addColumns([count])
          ..where(db.chunks.status.equals('pending')))
        .map((row) => row.read(count)!)
        .getSingle());
  }
}
