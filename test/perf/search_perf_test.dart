/// Search hot-path timings at real-vault scale. Run with
/// `ANTHORUM_PERF=1 flutter test test/perf/search_perf_test.dart`.
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/retrieval/vector_index.dart';
import 'package:anthorum/widgets/entity_tree.dart';
import 'package:anthorum_core/anthorum_core.dart';

int _ms(void Function() body, {int runs = 5}) {
  body();
  final sw = Stopwatch()..start();
  for (var i = 0; i < runs; i++) {
    body();
  }
  return sw.elapsedMicroseconds ~/ runs ~/ 1000;
}

final _skip = Platform.environment.containsKey('ANTHORUM_PERF')
    ? false
    : 'set ANTHORUM_PERF=1 to run';

void main() {
  final rnd = Random(1);
  final notes = [
    for (var i = 0; i < 13700; i++)
      NoteRef(
        id: 'n$i',
        path: 'notes/n$i.typ',
        title: 'Note $i ${rnd.nextInt(99999)}',
        outgoingLinks: const [],
        partOf: i > 50 && i % 3 == 0 ? ['n${rnd.nextInt(50)}'] : const [],
        tags: ['t${rnd.nextInt(300)}', 't${rnd.nextInt(300)}'],
      ),
  ];

  test('per-build UI work on 13700 notes (real vault size)', () {
    final matches = {for (var i = 0; i < 50; i++) 'notes/n${i * 97}.typ'};
    final tree = _ms(() => buildEntityTree(notes, matches, ranked: true));
    final tags = _ms(() {
      final counts = <String, int>{};
      for (final note in notes) {
        for (final tag in note.tags) {
          counts[tag] = (counts[tag] ?? 0) + 1;
        }
      }
    });
    // ignore: avoid_print
    print('buildEntityTree: ${tree}ms, tag counts: ${tags}ms');
  }, skip: _skip);

  test('vector top-200 scan on the UI isolate', () {
    for (final n in [127431]) {
      const dim = 384;
      final b = CompactVectorIndexBuilder(n, dim);
      final buildSw = Stopwatch()..start();
      for (var i = 0; i < n; i++) {
        final v = Float32List(dim);
        for (var j = 0; j < dim; j++) {
          v[j] = rnd.nextDouble() - .5;
        }
        b.addBytes('c$i', v.buffer.asUint8List());
      }
      final index = b.build();
      final build = buildSw.elapsedMilliseconds;
      final q = [for (var j = 0; j < dim; j++) rnd.nextDouble() - .5];
      final top = _ms(() => index.top(q, 200), runs: 3);
      // ignore: avoid_print
      print('vector index $n chunks: build ${build}ms, top-200 ${top}ms');
    }
  }, skip: _skip);
}
