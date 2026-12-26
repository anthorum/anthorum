import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/retrieval/vector_index.dart';
import 'package:anthorum/retrieval/vector_index_worker.dart';

void main() {
  test(
    'worker isolate ranks like the in-process index and swaps on finish',
    () async {
      const dimension = 384;
      final random = Random(11);
      Float32List vector() => Float32List.fromList([
        for (var j = 0; j < dimension; j++) random.nextDouble() * 2 - 1,
      ]);
      final rows = [
        for (var i = 0; i < 3000; i++)
          (id: 'c${i.toString().padLeft(4, '0')}', embedding: vector()),
      ];
      final local = CompactVectorIndexBuilder(rows.length, dimension);
      for (final row in rows) {
        local.add(row.id, row.embedding);
      }
      final index = local.build();

      final worker = await VectorIndexWorker.spawn();
      addTearDown(worker.close);
      final query = vector().toList();
      expect(await worker.top(query, 5), isEmpty, reason: 'nothing built yet');

      await worker.begin(rows.length, dimension);
      for (var i = 0; i < rows.length; i += 1000) {
        await worker.addPage([
          for (final row in rows.sublist(i, i + 1000))
            (id: row.id, embedding: row.embedding.buffer.asUint8List()),
        ]);
      }
      expect(await worker.isFull(), isTrue);
      expect(await worker.finish(), rows.length);
      final expected = index.top(query, 20);
      final actual = await worker.top(query, 20);
      expect([for (final h in actual) h.id], [for (final h in expected) h.id]);
      for (var i = 0; i < 20; i++) {
        expect(actual[i].score, closeTo(expected[i].score, 1e-6));
      }

      // A rebuild in progress keeps answering from the finished index.
      await worker.begin(10, dimension);
      expect(await worker.top(query, 3), hasLength(3));
      expect(await worker.finish(), 0);
      expect(await worker.top(query, 3), isEmpty);
    },
  );
}
