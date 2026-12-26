import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'cosine_search.dart';
import 'vector_index.dart';

/// Holds the [CompactVectorIndex] in its own isolate, so building it (127k
/// vectors in a large vault: seconds on a phone) and scanning it on every
/// query (a corpus-sized loop) never run on the UI isolate.
///
/// Double-buffered: [top] keeps answering from the last finished index while
/// a rebuild streams in, and [finish] swaps the new one in atomically.
class VectorIndexWorker {
  VectorIndexWorker._(this._isolate, this._commands, this._replies);

  final Isolate _isolate;
  final SendPort _commands;
  final ReceivePort _replies;
  final _pending = <int, Completer<Object?>>{};
  var _nextId = 0;
  var _closed = false;

  /// The isolate is gone; a new worker is needed.
  bool failed = false;

  void _fail() {
    failed = true;
    for (final pending in _pending.values) {
      pending.completeError(StateError('The vector index stopped'));
    }
    _pending.clear();
    _replies.close();
  }

  static Future<VectorIndexWorker> spawn() async {
    final replies = ReceivePort();
    final handshake = Completer<SendPort>();
    late final VectorIndexWorker worker;
    replies.listen((message) {
      if (message is SendPort) {
        handshake.complete(message);
        return;
      }
      if (message is (int, _Failure)) {
        worker._pending
            .remove(message.$1)
            ?.completeError(StateError(message.$2.error));
      } else if (message is (int, Object?)) {
        worker._pending.remove(message.$1)?.complete(message.$2);
      } else {
        // The isolate ended: nobody answers the calls that still wait.
        worker._fail();
      }
    });
    final isolate = await Isolate.spawn(
      _main,
      replies.sendPort,
      onExit: replies.sendPort,
      debugName: 'vector-index',
    );
    worker = VectorIndexWorker._(isolate, await handshake.future, replies);
    return worker;
  }

  Future<Object?> _call(String op, [Object? a, Object? b]) {
    if (_closed) return Future.value();
    if (failed) return Future.error(StateError('The vector index stopped'));
    final id = _nextId++;
    final done = Completer<Object?>();
    _pending[id] = done;
    _commands.send((id, op, a, b));
    return done.future;
  }

  /// Starts a new index for up to [capacity] vectors of [dimension].
  Future<void> begin(int capacity, int dimension) =>
      _call('begin', capacity, dimension);

  /// Adds one page of Float32 vectors (raw bytes), invalid rows skipped.
  Future<void> addPage(List<({String id, Uint8List embedding})> rows) {
    final ids = <String>[];
    final bytes = BytesBuilder(copy: false);
    for (final row in rows) {
      ids.add(row.id);
      bytes.add(row.embedding);
    }
    return _call(
      'add',
      ids,
      TransferableTypedData.fromList([bytes.takeBytes()]),
    );
  }

  /// Swaps the index being built in for queries; returns its size.
  Future<int> finish() async => (await _call('finish')) as int? ?? 0;

  /// Whether the full-capacity builder has no room left.
  Future<bool> isFull() async => (await _call('full')) as bool? ?? true;

  /// Approximate top [limit] by cosine; empty until the first [finish].
  Future<List<VectorHit>> top(List<double> query, int limit) async {
    final raw = await _call('top', Float32List.fromList(query), limit);
    if (raw is! (List<String>, Float64List)) return const [];
    final (ids, scores) = raw;
    return [
      for (var i = 0; i < ids.length; i++)
        VectorHit(id: ids[i], score: scores[i]),
    ];
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _isolate.kill(priority: Isolate.immediate);
    _replies.close();
    for (final pending in _pending.values) {
      pending.complete(null);
    }
    _pending.clear();
  }
}

/// An error inside the isolate, as the answer to the call that met it.
class _Failure {
  const _Failure(this.error);
  final String error;
}

void _main(SendPort replies) {
  final commands = ReceivePort();
  replies.send(commands.sendPort);
  CompactVectorIndex? active;
  CompactVectorIndexBuilder? building;
  commands.listen((message) {
    final (id, op, a, b) = message as (int, String, Object?, Object?);
    Object? result;
    try {
      switch (op) {
        case 'begin':
          building = CompactVectorIndexBuilder(a! as int, b! as int);
        case 'add':
          final builder = building;
          if (builder != null) {
            final ids = a! as List<String>;
            final bytes = (b! as TransferableTypedData)
                .materialize()
                .asUint8List();
            final stride = builder.dimension * 4;
            for (var i = 0; i < ids.length && !builder.isFull; i++) {
              builder.addBytes(
                ids[i],
                Uint8List.sublistView(bytes, i * stride, (i + 1) * stride),
              );
            }
          }
        case 'full':
          result = building?.isFull ?? true;
        case 'finish':
          final builder = building;
          if (builder != null) active = builder.build();
          building = null;
          result = active?.length ?? 0;
        case 'top':
          final index = active;
          final query = a! as Float32List;
          if (index != null && index.dimension == query.length) {
            final hits = index.top(query, b! as int);
            result = (
              [for (final hit in hits) hit.id],
              Float64List.fromList([for (final hit in hits) hit.score]),
            );
          }
      }
      replies.send((id, result));
    } catch (error) {
      replies.send((id, _Failure('$error')));
    }
  });
}
